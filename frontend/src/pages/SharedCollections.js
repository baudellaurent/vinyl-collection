import React, { useCallback, useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import CollectionGrid from '../components/CollectionGrid';
import { useSettings } from '../context/SettingsContext';
import { getSharedCollections } from '../services/sharedCollections';

const plural = (n, word) => `${n} ${word}${n > 1 ? 's' : ''}`;

/** Loads the collections shared with the user; `force` skips the 1 min cache. */
function useSharedCollections() {
  const [collections, setCollections] = useState(null);
  const [error, setError] = useState(null);
  const [loading, setLoading] = useState(true);

  const load = useCallback(async (force = false) => {
    setLoading(true);
    setError(null);
    try {
      setCollections(await getSharedCollections({ force }));
    } catch (err) {
      setError(err.message || 'iCloud est injoignable.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  return { collections, error, loading, reload: () => load(true) };
}

function Status({ loading, error, onRetry }) {
  if (loading) {
    return (
      <div className="loading" role="status" aria-live="polite">
        <div className="spinner" aria-hidden="true" />
        <span>Lecture d’iCloud…</span>
      </div>
    );
  }
  if (error) {
    return (
      <div className="error-message" role="alert">
        {error}{' '}
        <button className="btn btn-secondary" onClick={onRetry} style={{ marginLeft: 8 }}>Réessayer</button>
      </div>
    );
  }
  return null;
}

/** Settings → Collections partagées avec moi. */
export function SharedCollections() {
  const navigate = useNavigate();
  const { collections, error, loading, reload } = useSharedCollections();

  return (
    <main className="page">
      <button className="btn btn-secondary" onClick={() => navigate(-1)} style={{ marginBottom: 20 }}>
        ← Retour
      </button>
      <header className="page-header">
        <h1 className="page-title">👥 Partagées avec moi</h1>
        <p className="page-subtitle">Les collections de tes proches, en lecture seule</p>
      </header>

      {!collections && <Status loading={loading} error={error} onRetry={reload} />}
      {collections && error && <Status error={error} onRetry={reload} />}

      {collections && collections.length === 0 && (
        <div className="empty-state">
          <div className="empty-icon" aria-hidden="true">👥</div>
          <h3>Aucune collection partagée</h3>
          <p>
            Quand un proche partage sa collection depuis l’app Vinyl sur iPhone, ouvre le lien de
            l’invitation sur ton iPhone : elle apparaîtra ici aussi.
          </p>
        </div>
      )}

      {collections && collections.length > 0 && (
        <div className="search-results">
          {collections.map((c) => (
            <Link
              key={c.id}
              to={`/shared/${encodeURIComponent(c.id)}`}
              className="search-result-item"
              style={{ textDecoration: 'none', color: 'inherit' }}
            >
              {c.vinyls[0]?.cover_url ? (
                <img className="search-result-cover" src={c.vinyls[0].cover_url} alt="" loading="lazy" />
              ) : (
                <div className="search-result-cover flex-center" style={{ background: 'var(--bg-secondary)', borderRadius: 6 }} aria-hidden="true">👥</div>
              )}
              <div className="search-result-info">
                <div className="search-result-title">{c.ownerName}</div>
                <div className="search-result-meta">
                  {plural(c.vinyls.length, 'vinyle')}
                  {c.wishes.length > 0 && ` · ${plural(c.wishes.length, 'envie')}`}
                </div>
              </div>
            </Link>
          ))}
        </div>
      )}

      {collections && (
        <button className="btn btn-secondary btn-full mt-16" onClick={reload} disabled={loading}>
          {loading ? 'Actualisation…' : 'Actualiser'}
        </button>
      )}
    </main>
  );
}

/** One shared collection: its vinyls, and its wishlist for gift ideas. */
export function SharedCollection() {
  const navigate = useNavigate();
  const { owner } = useParams();
  const { settings } = useSettings();
  const { collections, error, loading, reload } = useSharedCollections();
  const [showWishes, setShowWishes] = useState(false);
  const collection = collections?.find((c) => c.id === owner);

  return (
    <main className="page">
      <button className="btn btn-secondary" onClick={() => navigate('/shared')} style={{ marginBottom: 20 }}>
        ← Collections partagées
      </button>

      {!collection && (
        <>
          <Status loading={loading} error={error} onRetry={reload} />
          {collections && !loading && !error && (
            <div className="empty-state">
              <div className="empty-icon" aria-hidden="true">🔒</div>
              <h3>Collection introuvable</h3>
              <p>Elle n’est peut-être plus partagée avec toi.</p>
            </div>
          )}
        </>
      )}

      {collection && (
        <>
          <header className="page-header">
            <h1 className="page-title">{collection.ownerName}</h1>
            <p className="page-subtitle">Lecture seule</p>
          </header>

          <div style={{ display: 'flex', gap: 8, marginBottom: 16 }} role="tablist">
            {[
              { value: false, label: `Collection (${collection.vinyls.length})` },
              { value: true, label: `Envies (${collection.wishes.length})` },
            ].map((tab) => (
              <button
                key={String(tab.value)}
                role="tab"
                aria-selected={showWishes === tab.value}
                className={`btn ${showWishes === tab.value ? 'btn-primary' : 'btn-secondary'}`}
                style={{ flex: 1 }}
                onClick={() => setShowWishes(tab.value)}
              >
                {tab.label}
              </button>
            ))}
          </div>

          <CollectionGrid
            vinyls={showWishes ? collection.wishes : collection.vinyls}
            viewMode={settings.viewMode || 'grid'}
            sortMode={showWishes ? 'recent' : settings.collectionSort || 'artist'}
            emptyMessage={showWishes ? 'Aucune envie pour l’instant.' : 'Cette collection est vide.'}
          />
        </>
      )}
    </main>
  );
}
