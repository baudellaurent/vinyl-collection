import React, { useState } from 'react';
import { getDiscogsList, invalidateRecommendationsCache } from '../services/api';
import { importVinyls } from '../services/cloudStore';
import { vinylsFromCSV, vinylFromImportItem } from '../services/discogsImport';

const USERNAME_KEY = 'vinyl_discogs_username';

function plural(n, word) {
  return `${n} ${word}${n > 1 ? 's' : ''}`;
}

/**
 * Copy a Discogs collection into the user's iCloud: from a public profile,
 * or from the CSV file Discogs exports (works for private collections too).
 * The wantlist is imported by the iPhone app (the website has no wishlist).
 */
function DiscogsImport() {
  const [open, setOpen] = useState(false);
  const [username, setUsername] = useState(() => localStorage.getItem(USERNAME_KEY) || '');
  const [vinylOnly, setVinylOnly] = useState(true);
  const [status, setStatus] = useState('idle'); // idle | running | done | error
  const [message, setMessage] = useState(null);

  const finish = (result, notVinyl) => {
    const parts = [`${plural(result.imported, 'vinyle')} ajouté${result.imported > 1 ? 's' : ''}`];
    if (result.skipped) parts.push(`${result.skipped} déjà présent${result.skipped > 1 ? 's' : ''}`);
    if (notVinyl) parts.push(`${notVinyl} hors vinyle ignoré${notVinyl > 1 ? 's' : ''}`);
    setStatus('done');
    setMessage(`${parts.join(' · ')}. Les années d’origine et les pochettes manquantes arrivent petit à petit.`);
    invalidateRecommendationsCache();
  };

  const run = async (task) => {
    setStatus('running');
    setMessage('Import en cours…');
    try {
      await task();
    } catch (err) {
      setStatus('error');
      setMessage(err.message || 'Import impossible.');
    }
  };

  const importProfile = (e) => {
    e.preventDefault();
    const name = username.trim();
    if (!name) return;
    localStorage.setItem(USERNAME_KEY, name);
    run(async () => {
      const vinyls = [];
      let notVinyl = 0;
      let page = 1;
      let pages = 1;
      do {
        setMessage(`Lecture de la collection… page ${page}/${pages}`);
        // eslint-disable-next-line no-await-in-loop
        const data = await getDiscogsList(name, 'collection', page);
        pages = Math.max(data.pages || 1, 1);
        for (const item of data.items || []) {
          if (vinylOnly && item.vinyl === false) notVinyl++;
          else vinyls.push(vinylFromImportItem(item));
        }
        page++;
      } while (page <= pages);
      setMessage(`${plural(vinyls.length, 'disque')} trouvé${vinyls.length > 1 ? 's' : ''}, copie vers iCloud…`);
      finish(await importVinyls(vinyls), notVinyl);
    });
  };

  const importFile = (e) => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    run(async () => {
      const { vinyls, notVinyl } = vinylsFromCSV(await file.text(), { vinylOnly });
      setMessage(`${plural(vinyls.length, 'disque')} trouvé${vinyls.length > 1 ? 's' : ''}, copie vers iCloud…`);
      finish(await importVinyls(vinyls), notVinyl);
    });
  };

  if (!open) {
    return (
      <button className="btn btn-secondary btn-full" onClick={() => setOpen(true)}>
        Importer depuis Discogs
      </button>
    );
  }

  const running = status === 'running';
  return (
    <div>
      <form onSubmit={importProfile} noValidate>
        <div className="form-group">
          <label className="form-label" htmlFor="discogs-username">Nom d’utilisateur Discogs</label>
          <input
            id="discogs-username"
            className="form-input"
            value={username}
            onChange={(e) => setUsername(e.target.value)}
            autoCapitalize="none"
            autoComplete="username"
            spellCheck={false}
          />
        </div>
        <button type="submit" className="btn btn-primary btn-full" disabled={running || !username.trim()}>
          Importer ma collection publique
        </button>
      </form>
      <p style={{ fontSize: '0.8rem', color: 'var(--text-muted)', margin: '8px 0 12px' }}>
        Ta collection doit être publique sur Discogs. Sinon, sur discogs.com :
        Collection → Exporter, puis choisis le fichier ici.
      </p>
      <label className="btn btn-secondary btn-full" style={{ textAlign: 'center', opacity: running ? 0.5 : 1 }}>
        Choisir le fichier CSV…
        <input type="file" accept=".csv,text/csv" onChange={importFile} disabled={running} hidden />
      </label>
      <label style={{ display: 'flex', gap: 8, alignItems: 'center', marginTop: 12, fontSize: '0.85rem' }}>
        <input type="checkbox" checked={vinylOnly} onChange={(e) => setVinylOnly(e.target.checked)} />
        Vinyles uniquement (ignore CD, cassettes…)
      </label>
      {message && (
        <div
          className={status === 'error' ? 'error-message' : status === 'done' ? 'success-message' : 'login-hint'}
          role={status === 'error' ? 'alert' : 'status'}
          style={{ marginTop: 12 }}
        >
          {message}
        </div>
      )}
      <p style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginTop: 8 }}>
        Les disques déjà présents sont ignorés : tu peux relancer sans doublons.
        La liste d’envies Discogs s’importe depuis l’app iPhone.
      </p>
    </div>
  );
}

export default DiscogsImport;
