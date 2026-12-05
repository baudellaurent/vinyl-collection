import React, { useState, useEffect } from 'react';
import { useParams, useLocation, useNavigate } from 'react-router-dom';
import { listenURL, listenService } from '../services/listen';
import { useSettings } from '../context/SettingsContext';
import { addToCollection, removeFromCollection, removeFromCollectionByDiscogsId, getCollection, getAlbumDetails, saveDetails, getAlbumPrice, priceSummary } from '../services/api';

/** Discogs market price, under the cover; links to the copies for sale. */
function PriceLine({ album }) {
  const [price, setPrice] = useState(undefined); // undefined: loading, null: unavailable
  const id = String(album?.discogs_id || album?.id || '');
  const type = album?.type;
  const title = album?.title;

  useEffect(() => {
    if (!/^\d+$/.test(id)) {
      setPrice(null);
      return undefined;
    }
    let cancelled = false;
    setPrice(undefined);
    getAlbumPrice(id, { type, title })
      .then((p) => { if (!cancelled) setPrice(p); })
      .catch(() => { if (!cancelled) setPrice(null); });
    return () => { cancelled = true; };
  }, [id, type, title]);

  if (price === undefined) return <p className="album-price album-price-muted">Prix Discogs…</p>;
  if (price === null) return null;
  const summary = priceSummary(price);
  if (!summary) return <p className="album-price album-price-muted">Aucun exemplaire en vente sur Discogs</p>;
  return (
    <p className="album-price">
      <a href={price.url} target="_blank" rel="noopener noreferrer">💶 {summary}</a>
      <span className="album-price-scope">
        {price.scope === 'main_release' ? 'Prix Discogs de l’édition principale' : 'Prix Discogs de ce pressage'}
      </span>
    </p>
  );
}

function AlbumDetail() {
  const { id } = useParams();
  const location = useLocation();
  const navigate = useNavigate();
  const { settings } = useSettings();

  const [album, setAlbum] = useState(location.state?.album || null);
  const [inCollection, setInCollection] = useState(location.state?.album?.inCollection || false);
  const [collectionId, setCollectionId] = useState(null);
  const [isLoading, setIsLoading] = useState(!location.state?.album);
  const [isActing, setIsActing] = useState(false);
  const [error, setError] = useState(null);
  const [success, setSuccess] = useState(null);
  const [owned, setOwned] = useState(null);
  const [showTracks, setShowTracks] = useState(false);
  const [details, setDetails] = useState(null);
  const [tracksState, setTracksState] = useState('idle'); // idle | loading | error
  const [tracksError, setTracksError] = useState(null);

  // Check if this album is in the collection
  useEffect(() => {
    async function checkCollection() {
      try {
        const data = await getCollection();
        const albumDiscogsId = String(id || album?.id || album?.discogs_id || '');
        const found = data.vinyls?.find(
          (v) => String(v.discogs_id) === albumDiscogsId
        );
        if (found) {
          setInCollection(true);
          setCollectionId(found.id);
          setOwned(found);
          // Only merge non-conflicting fields (don't overwrite title/artist from state)
          if (!album?.title) {
            setAlbum(found);
          }
        } else {
          setInCollection(false);
        }
      } catch (err) {
        console.error('Collection check failed:', err);
      } finally {
        setIsLoading(false);
      }
    }
    checkCollection();
  }, [id]);

  const handleAdd = async () => {
    if (!album) return;
    setIsActing(true);
    setError(null);
    setSuccess(null);
    try {
      const result = await addToCollection({
        discogs_id: album.id || album.discogs_id,
        type: album.type || undefined,
        title: album.title,
        artist: album.artist,
        year: album.year,
        genre: album.genre,
        cover_url: album.cover_url,
        discogs_rating: album.rating || album.discogs_rating,
        discogs_rating_count: album.rating_count || album.discogs_rating_count,
      });
      setInCollection(true);
      setCollectionId(result.vinyl?.id);
      setSuccess('Vinyle ajouté à votre collection !');
    } catch (err) {
      setError(err.message);
    } finally {
      setIsActing(false);
    }
  };

  const handleRemove = async () => {
    if (!window.confirm('Retirer ce vinyle de votre collection ?')) return;
    setIsActing(true);
    setError(null);
    setSuccess(null);
    try {
      if (collectionId) {
        await removeFromCollection(collectionId);
      } else {
        // Fallback: remove by discogs_id
        await removeFromCollectionByDiscogsId(album.id || album.discogs_id);
      }
      setInCollection(false);
      setCollectionId(null);
      setSuccess('Vinyle retiré de votre collection.');
    } catch (err) {
      setError(err.message);
    } finally {
      setIsActing(false);
    }
  };

  if (isLoading) {
    return (
      <main className="page">
        <div className="loading" role="status" aria-live="polite">
          <div className="spinner" aria-hidden="true" />
          <span>Chargement...</span>
        </div>
      </main>
    );
  }

  if (!album) {
    return (
      <main className="page">
        <div className="empty-state">
          <div className="empty-icon" aria-hidden="true">❓</div>
          <h3>Album introuvable</h3>
          <button className="btn btn-secondary mt-16" onClick={() => navigate(-1)}>
            ← Retour
          </button>
        </div>
      </main>
    );
  }

  const toggleTracks = async () => {
    const next = !showTracks;
    setShowTracks(next);
    if (!next || details || tracksState === 'loading') return;
    const discogsId = String(owned?.discogs_id || album.discogs_id || album.id || '');
    if (!/^\d+$/.test(discogsId)) {
      setTracksState('error');
      setTracksError('Cet album n’a pas de fiche Discogs.');
      return;
    }
    setTracksState('loading');
    try {
      const found = await getAlbumDetails(discogsId, {
        type: owned ? undefined : album.type,
        title: album.title,
      });
      setDetails(found);
      setTracksState('idle');
      if (owned && !owned.original_year) {
        const updated = await saveDetails(owned, found).catch(() => null);
        if (updated) setOwned(updated);
      }
    } catch (err) {
      setTracksState('error');
      setTracksError(err.message);
    }
  };

  const artistName = album.artist || '';
  const originalYear = details?.original_year || owned?.original_year || album.original_year || null;
  const rating = album.rating || album.discogs_rating;
  const ratingCount = album.rating_count || album.discogs_rating_count;

  return (
    <main className="page">
      <button
        className="btn btn-secondary"
        onClick={() => navigate(-1)}
        style={{ marginBottom: 20 }}
        aria-label="Retour"
      >
        ← Retour
      </button>

      <div className="album-detail">
        <div className="album-detail-cover">
          {album.cover_url ? (
            <img src={album.cover_url} alt={`${album.title} cover`} />
          ) : (
            <div
              style={{
                width: '100%',
                aspectRatio: '1',
                background: 'var(--bg-card)',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                fontSize: '5rem',
              }}
              aria-hidden="true"
            >
              🎵
            </div>
          )}
          <PriceLine album={album} />
        </div>

        <div className="album-detail-info">
          <h1 className="album-detail-title">
            <button
              type="button"
              className="album-title-button"
              onClick={toggleTracks}
              aria-expanded={showTracks}
              title={showTracks ? 'Masquer les titres' : 'Afficher les titres'}
            >
              {album.title} <span className="album-title-hint" aria-hidden="true">{showTracks ? '▲' : '♫'}</span>
            </button>
          </h1>
          <div className="album-detail-artist">{artistName}</div>
          <div className="album-detail-meta">
            {album.year && <span>📅 {album.year}</span>}
            {originalYear && originalYear !== album.year && <span>💿 Original {originalYear}</span>}
            {album.genre && <span>🎸 {album.genre}</span>}
            {rating && (
              <span>★ {Number(rating).toFixed(2)}{ratingCount ? ` (${ratingCount} votes)` : ''}</span>
            )}
          </div>
          {inCollection && (
            <div className="success-message mt-16">✓ Dans votre collection</div>
          )}
        </div>

        {showTracks && (
          <section className="tracklist" aria-label="Titres">
            <h2 className="tracklist-title">Titres</h2>
            {tracksState === 'loading' && <div className="spinner" aria-label="Chargement" />}
            {tracksState === 'error' && <p className="tracklist-empty">{tracksError}</p>}
            {tracksState === 'idle' && details && (
              details.tracklist?.length ? (
                <ol className="tracklist-items">
                  {details.tracklist.map((t, i) => (t.heading ? (
                    <li key={i} className="tracklist-heading">{t.title}</li>
                  ) : (
                    <li key={i} className="tracklist-track">
                      <span className="tracklist-pos">{t.position}</span>
                      <span className="tracklist-name">{t.title}</span>
                      <span className="tracklist-duration">{t.duration}</span>
                    </li>
                  )))}
                </ol>
              ) : (
                <p className="tracklist-empty">Discogs ne donne pas la liste des titres de cet album.</p>
              )
            )}
          </section>
        )}

        {error && <div className="error-message" role="alert">{error}</div>}
        {success && <div className="success-message" role="status">{success}</div>}

        <div className="album-detail-actions">
          {inCollection ? (
            <button
              className="btn btn-danger btn-full"
              onClick={handleRemove}
              disabled={isActing}
            >
              {isActing ? 'Suppression...' : '🗑 Retirer de la collection'}
            </button>
          ) : (
            <button
              className="btn btn-primary btn-full"
              onClick={handleAdd}
              disabled={isActing}
            >
              {isActing ? 'Ajout...' : '+ Ajouter à la collection'}
            </button>
          )}

          <a
            className="btn btn-secondary btn-full"
            href={listenURL(settings.listenService, artistName, album.title)}
            target="_blank"
            rel="noopener noreferrer"
            style={{ textAlign: 'center', textDecoration: 'none' }}
          >
            ▶ Écouter sur {listenService(settings.listenService).label}
          </a>

          {artistName && (
            <button
              className="btn btn-secondary btn-full"
              onClick={() => navigate(`/discography/${encodeURIComponent(artistName)}`)}
            >
              🎶 Voir la discographie de {artistName}
            </button>
          )}
        </div>
      </div>
    </main>
  );
}

export default AlbumDetail;
