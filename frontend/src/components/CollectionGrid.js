import React, { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import AlbumCard from './AlbumCard';

function ListItem({ album }) {
  const navigate = useNavigate();
  return (
    <div
      className="search-result-item"
      style={{ cursor: 'pointer' }}
      onClick={() => navigate(`/album/${album.discogs_id || album.id}`, { state: { album } })}
      role="button"
      tabIndex={0}
      onKeyDown={(e) => e.key === 'Enter' && navigate(`/album/${album.discogs_id || album.id}`, { state: { album } })}
      aria-label={`${album.title} par ${album.artist}`}
    >
      {album.cover_url ? (
        <img className="search-result-cover" src={album.cover_url} alt={`${album.title} cover`} loading="lazy" onError={(e) => { e.target.style.display = 'none'; }} />
      ) : (
        <div className="search-result-cover flex-center" style={{ background: 'var(--bg-secondary)', borderRadius: 6 }} aria-hidden="true">🎵</div>
      )}
      <div className="search-result-info">
        <div className="search-result-title">{album.title}</div>
        <div className="search-result-artist">{album.artist}</div>
        <div className="search-result-meta">
          {album.year && <span>{album.year}</span>}
          {album.genre && <span> · {album.genre}</span>}
        </div>
      </div>
    </div>
  );
}

// Group vinyls by first letter of artist
function groupByLetter(vinyls) {
  const groups = {};
  vinyls.forEach((v) => {
    const artist = v.artist || '?';
    // Remove "The ", "Les ", "A " prefixes for sorting
    const sortName = artist.replace(/^(the |les |a |an |de |le |la )/i, '').trim();
    const letter = sortName[0]?.toUpperCase() || '#';
    const key = /[A-Z]/.test(letter) ? letter : '#';
    if (!groups[key]) groups[key] = [];
    groups[key].push(v);
  });
  return Object.keys(groups).sort().map((key) => ({ key, label: key, items: groups[key] }));
}

const UNKNOWN_YEAR = '?';

/** Decades, oldest first; within one, by year then artist. */
function groupByDecade(vinyls, yearOf) {
  const groups = {};
  vinyls.forEach((v) => {
    const year = yearOf(v);
    const key = year ? String(Math.floor(year / 10) * 10) : UNKNOWN_YEAR;
    if (!groups[key]) groups[key] = [];
    groups[key].push(v);
  });
  return Object.keys(groups)
    .sort((a, b) => (a === UNKNOWN_YEAR ? 1 : b === UNKNOWN_YEAR ? -1 : Number(a) - Number(b)))
    .map((key) => ({
      key,
      label: key === UNKNOWN_YEAR ? '?' : `'${key.slice(2)}`,
      title: key === UNKNOWN_YEAR ? 'Année inconnue' : `Années ${key}`,
      items: groups[key].sort((a, b) => ((yearOf(a) || 0) - (yearOf(b) || 0))
        || (a.artist || '').localeCompare(b.artist || '', 'fr', { sensitivity: 'base' })),
    }));
}

/** Newest first, one group per month. */
function groupByMonth(vinyls) {
  const sorted = [...vinyls].sort((a, b) => String(b.added_at || '').localeCompare(String(a.added_at || '')));
  const groups = [];
  sorted.forEach((v) => {
    const date = v.added_at ? new Date(v.added_at) : null;
    const title = date && !Number.isNaN(date.getTime())
      ? date.toLocaleDateString('fr-FR', { month: 'long', year: 'numeric' })
      : 'Date inconnue';
    const last = groups[groups.length - 1];
    if (last?.title === title) last.items.push(v);
    else groups.push({ key: title, label: title, title, items: [v] });
  });
  return groups;
}

export const COLLECTION_SORTS = [
  { value: 'artist', label: 'Artiste' },
  { value: 'original_year', label: 'Année de l’album original' },
  { value: 'year', label: 'Année du pressage' },
  { value: 'recent', label: 'Ajout récent' },
];

function buildGroups(vinyls, sortMode) {
  switch (sortMode) {
    case 'year': return groupByDecade(vinyls, (v) => v.year);
    case 'original_year': return groupByDecade(vinyls, (v) => v.original_year || v.year);
    case 'recent': return groupByMonth(vinyls);
    default: return groupByLetter(vinyls);
  }
}

function AlphaIndex({ groups, activeLetter, onSelect }) {
  return (
    <div style={{
      display: 'flex',
      flexWrap: 'wrap',
      gap: 4,
      marginBottom: 16,
      justifyContent: 'center',
    }}>
      {groups.map(({ key: letter, label, title }) => (
        <button
          key={letter}
          onClick={() => onSelect(letter)}
          style={{
            padding: '4px 8px',
            borderRadius: 6,
            border: 'none',
            background: activeLetter === letter ? 'var(--accent)' : 'var(--bg-card)',
            color: activeLetter === letter ? 'white' : 'var(--text-secondary)',
            fontSize: '0.8rem',
            fontWeight: activeLetter === letter ? 700 : 400,
            cursor: 'pointer',
            minWidth: 28,
          }}
          aria-label={title || `Artistes commençant par ${letter}`}
        >
          {label}
        </button>
      ))}
      {activeLetter && (
        <button
          onClick={() => onSelect(null)}
          style={{
            padding: '4px 8px',
            borderRadius: 6,
            border: '1px solid var(--border)',
            background: 'transparent',
            color: 'var(--text-muted)',
            fontSize: '0.75rem',
            cursor: 'pointer',
          }}
        >
          ✕ Tout
        </button>
      )}
    </div>
  );
}

function CollectionGrid({ vinyls, onAlbumClick, emptyMessage, viewMode = 'grid', sortMode = 'artist' }) {
  const [activeLetter, setActiveLetter] = useState(null);
  useEffect(() => setActiveLetter(null), [sortMode]);

  if (!vinyls || vinyls.length === 0) {
    return (
      <div className="empty-state" role="status">
        <div className="empty-icon" aria-hidden="true">🎵</div>
        <h3>Collection vide</h3>
        <p>{emptyMessage || 'Ajoutez des vinyles en scannant un code-barres ou en faisant une recherche.'}</p>
      </div>
    );
  }

  const groups = buildGroups(vinyls, sortMode);
  // The month list is too long for an index
  const showIndex = sortMode !== 'recent';
  const active = groups.find((g) => g.key === activeLetter);
  const filtered = active ? active.items : vinyls;

  if (viewMode === 'list') {
    return (
      <>
        {showIndex && <AlphaIndex groups={groups} activeLetter={activeLetter} onSelect={setActiveLetter} />}
        {!active ? (
          groups.map(({ key, title, label, items }) => (
            <div key={key}>
              <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--accent)', padding: '8px 0 4px', letterSpacing: 1 }}>{title || label}</div>
              <section className="search-results" style={{ marginBottom: 8 }}>
                {items.map((vinyl) => (
                  <ListItem key={vinyl.id} album={vinyl} />
                ))}
              </section>
            </div>
          ))
        ) : (
          <section className="search-results">
            {filtered.map((vinyl) => <ListItem key={vinyl.id} album={vinyl} />)}
          </section>
        )}
      </>
    );
  }

  return (
    <>
      {showIndex && <AlphaIndex groups={groups} activeLetter={activeLetter} onSelect={setActiveLetter} />}
      {!active ? (
        groups.map(({ key, title, label, items }) => (
          <div key={key}>
            <div style={{ fontSize: '0.75rem', fontWeight: 700, color: 'var(--accent)', padding: '8px 0 4px', letterSpacing: 1 }}>{title || label}</div>
            <section className="collection-grid" style={{ marginBottom: 16 }}>
              {items.map((vinyl) => (
                <AlbumCard key={vinyl.id} album={vinyl} onClick={onAlbumClick} />
              ))}
            </section>
          </div>
        ))
      ) : (
        <section className="collection-grid">
          {filtered.map((vinyl) => <AlbumCard key={vinyl.id} album={vinyl} onClick={onAlbumClick} />)}
        </section>
      )}
    </>
  );
}

export default CollectionGrid;
