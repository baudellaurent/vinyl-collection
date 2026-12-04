import React, { useState } from 'react';
import { fetchLegacyExport } from '../services/api';
import { importVinyls } from '../services/cloudStore';

/**
 * Copy the collection of the old password account into the user's iCloud.
 * Safe to run twice: vinyls already in iCloud are skipped.
 */
function LegacyImport() {
  const [open, setOpen] = useState(false);
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [progress, setProgress] = useState(null); // { imported, skipped, total }
  const [status, setStatus] = useState('idle'); // idle | running | done | error
  const [message, setMessage] = useState(null);

  const handleImport = async (e) => {
    e.preventDefault();
    if (!username || !password) {
      setMessage('Entre l’identifiant et le mot de passe de l’ancien accès.');
      return;
    }
    setStatus('running');
    setMessage('Lecture de l’ancienne collection…');
    setProgress(null);
    try {
      const data = await fetchLegacyExport(username, password);
      setPassword('');
      setMessage(`${data.total} vinyle${data.total > 1 ? 's' : ''} trouvé${data.total > 1 ? 's' : ''}, copie vers iCloud…`);
      const result = await importVinyls(data.vinyls || [], setProgress);
      setStatus('done');
      setMessage(
        `${result.imported} vinyle${result.imported > 1 ? 's' : ''} importé${result.imported > 1 ? 's' : ''}`
        + (result.skipped ? `, ${result.skipped} déjà présent${result.skipped > 1 ? 's' : ''}.` : '.')
      );
    } catch (err) {
      setStatus('error');
      setMessage(err.status === 401 ? 'Identifiants incorrects.' : `Import interrompu : ${err.message}`);
    }
  };

  if (!open) {
    return (
      <button className="btn btn-secondary btn-full" onClick={() => setOpen(true)}>
        Importer ma collection existante
      </button>
    );
  }

  const pct = progress?.total ? Math.round(((progress.imported + progress.skipped) / progress.total) * 100) : 0;

  return (
    <form onSubmit={handleImport} noValidate>
      <p style={{ fontSize: '0.8rem', color: 'var(--text-muted)', marginBottom: 12 }}>
        Copie les vinyles de l’ancien accès par mot de passe dans ton iCloud.
        Les vinyles déjà présents sont ignorés : tu peux relancer sans risque.
      </p>
      <div className="form-group">
        <label className="form-label" htmlFor="legacy-username">Identifiant</label>
        <input
          id="legacy-username"
          className="form-input"
          value={username}
          onChange={(e) => setUsername(e.target.value)}
          autoComplete="username"
          autoCapitalize="none"
          disabled={status === 'running'}
        />
      </div>
      <div className="form-group">
        <label className="form-label" htmlFor="legacy-password">Mot de passe</label>
        <input
          id="legacy-password"
          type="password"
          className="form-input"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
          autoComplete="current-password"
          disabled={status === 'running'}
        />
      </div>
      <button type="submit" className="btn btn-primary btn-full" disabled={status === 'running'}>
        {status === 'running' ? 'Import en cours…' : 'Importer dans iCloud'}
      </button>
      {progress && (
        <div className="import-progress" aria-label={`Progression ${pct} %`}>
          <div style={{ width: `${pct}%` }} />
        </div>
      )}
      {message && (
        <p
          role={status === 'error' ? 'alert' : 'status'}
          style={{
            marginTop: 10,
            fontSize: '0.85rem',
            color: status === 'error' ? 'var(--accent)' : status === 'done' ? 'var(--success)' : 'var(--text-secondary)',
          }}
        >
          {message}
        </p>
      )}
    </form>
  );
}

export default LegacyImport;
