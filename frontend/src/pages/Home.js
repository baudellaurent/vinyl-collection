import React, { useState, useEffect, useCallback } from 'react';
import CollectionGrid, { COLLECTION_SORTS } from '../components/CollectionGrid';
import SearchBar from '../components/SearchBar';
import { getCollection, backfillDetails } from '../services/api';
import { useSettings } from '../context/SettingsContext';

function Home() {
  const { settings, updateSetting } = useSettings();
  const [vinyls, setVinyls] = useState([]);
  const [total, setTotal] = useState(0);
  const [search, setSearch] = useState('');
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState(null);
  const [storage, setStorage] = useState({ cloud: false, offline: false });

  const fetchCollection = useCallback(async (searchTerm, { silent = false } = {}) => {
    if (!silent) setIsLoading(true);
    setError(null);
    try {
      const data = await getCollection(searchTerm);
      setVinyls(data.vinyls || []);
      setTotal(data.total || 0);
      setStorage({ cloud: data.storage === 'icloud', offline: Boolean(data.offline) });
    } catch (err) {
      setError(err.message);
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    fetchCollection(search);
  }, [search, fetchCollection]);

  // Original years (and covers of imported records) arrive in the background
  useEffect(() => {
    let cancelled = false;
    backfillDetails(() => cancelled, (updated) => {
      setVinyls((prev) => prev.map((v) => (v.id === updated.id ? { ...v, ...updated } : v)));
    });
    return () => {
      cancelled = true;
    };
  }, []);

  // Pick up changes made on another device (iPhone app, other browser)
  // when the user comes back to this tab.
  useEffect(() => {
    const onVisible = () => {
      if (document.visibilityState === 'visible') fetchCollection(search, { silent: true });
    };
    document.addEventListener('visibilitychange', onVisible);
    return () => document.removeEventListener('visibilitychange', onVisible);
  }, [search, fetchCollection]);

  return (
    <main className="page">
      <header className="page-header">
        <h1 className="page-title">Ma Collection</h1>
        {!isLoading && (
          <p className="page-subtitle">
            <span className="stat-badge">
              <strong>{total}</strong> vinyle{total !== 1 ? 's' : ''}
            </span>
            {storage.cloud && (
              <span className="cloud-status">
                {storage.offline ? '☁️ Hors ligne, copie locale' : '☁️ Synchronisé avec iCloud'}
              </span>
            )}
          </p>
        )}
      </header>

      <SearchBar
        value={search}
        onChange={setSearch}
        placeholder="Rechercher par artiste ou titre..."
      />

      {error && (
        <div className="error-message" role="alert">
          Erreur de chargement : {error}
        </div>
      )}

      {!isLoading && vinyls.length > 1 && (
        <div className="collection-toolbar">
          <label htmlFor="collection-sort">Trier par</label>
          <select
            id="collection-sort"
            className="form-input"
            value={settings.collectionSort || 'artist'}
            onChange={(e) => updateSetting('collectionSort', e.target.value)}
          >
            {COLLECTION_SORTS.map((s) => <option key={s.value} value={s.value}>{s.label}</option>)}
          </select>
        </div>
      )}

      {isLoading ? (
        <div className="loading" role="status" aria-live="polite">
          <div className="spinner" aria-hidden="true" />
          <span>Chargement de la collection...</span>
        </div>
      ) : (
        <CollectionGrid
          vinyls={vinyls}
          viewMode={settings.viewMode || 'grid'}
          sortMode={settings.collectionSort || 'artist'}
          emptyMessage={
            search
              ? `Aucun résultat pour "${search}"`
              : 'Votre collection est vide. Scannez un vinyle ou faites une recherche !'
          }
        />
      )}
    </main>
  );
}

export default Home;
