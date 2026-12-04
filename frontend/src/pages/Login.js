import React, { useEffect, useRef, useState } from 'react';
import { useAuth } from '../context/AuthContext';
import api from '../services/api';
import {
  getAuthConfig,
  setUpAuth,
  whenUserSignsIn,
  getWebAuthToken,
  SIGN_IN_BUTTON_ID,
  clearCloudSession,
} from '../services/cloudkit';
import { VERSION, BUILD_DATE } from '../components/Footer';

function Login() {
  const { login } = useAuth();
  const [config, setConfig] = useState(null);
  const [appleState, setAppleState] = useState('idle'); // idle | loading | ready | verifying | error
  const [showLegacy, setShowLegacy] = useState(false);
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState(null);
  const [isLoading, setIsLoading] = useState(false);
  const cancelled = useRef(false);

  useEffect(() => {
    cancelled.current = false;

    async function finishApple() {
      setAppleState('verifying');
      const { data } = await api.post('/auth/cloudkit', { ckWebAuthToken: getWebAuthToken() });
      if (!cancelled.current) login(data.token, data.mode, data.expiresIn);
    }

    async function startApple() {
      setAppleState('loading');
      try {
        // Renders Apple's button into #apple-sign-in-button when signed out
        let identity;
        try {
          identity = await setUpAuth();
        } catch (err) {
          // A saved iCloud session Apple no longer accepts: forget it and
          // show the sign-in button again.
          clearCloudSession();
          identity = await setUpAuth();
        }
        if (cancelled.current) return;
        if (identity) return finishApple();
        setAppleState('ready');
        await whenUserSignsIn();
        if (!cancelled.current) await finishApple();
      } catch (err) {
        if (cancelled.current) return;
        setAppleState('error');
        clearCloudSession();
        // CloudKit errors carry a code and Apple's reason: show both
        const detail = [err.ckErrorCode, err.reason].filter(Boolean).join(' – ');
        setError(detail || err.message || 'Connexion Apple impossible.');
      }
    }

    getAuthConfig()
      .then((cfg) => {
        if (cancelled.current) return;
        setConfig(cfg);
        if (cfg.cloudkit) startApple();
        else if (cfg.legacyPassword) setShowLegacy(true); // iCloud not configured yet: keep the old access
      })
      .catch(() => {
        if (!cancelled.current) setShowLegacy(true);
      });

    return () => {
      cancelled.current = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const handleLegacy = async (e) => {
    e.preventDefault();
    if (!username || !password) {
      setError('Entre ton identifiant et ton mot de passe.');
      return;
    }
    setIsLoading(true);
    setError(null);
    try {
      const { data } = await api.post('/auth/login', { username, password });
      login(data.token, data.mode, data.expiresIn);
    } catch (err) {
      setError(err.status === 401 ? 'Identifiants incorrects.' : err.message);
    } finally {
      setIsLoading(false);
    }
  };

  const handleTest = async () => {
    setIsLoading(true);
    setError(null);
    try {
      const { data } = await api.post('/auth/test');
      login(data.token, data.mode, data.expiresIn);
    } catch {
      setError('Le mode découverte est indisponible pour le moment.');
    } finally {
      setIsLoading(false);
    }
  };

  const cloudAvailable = Boolean(config?.cloudkit);

  return (
    <div className="login-screen">
      <div className="login-card">
        <div className="login-hero" aria-hidden="true">
          <div className="login-record" />
        </div>
        <h1 className="login-title">Ma Collection Vinyl</h1>
        <p className="login-tagline">
          Scanne, range et redécouvre tes vinyles.
        </p>

        {cloudAvailable && (
          <section className="login-apple" aria-live="polite">
            {/* CloudKit JS draws Apple's official button in this element */}
            <div id={SIGN_IN_BUTTON_ID} className="login-apple-button" />
            {appleState === 'loading' && <p className="login-hint">Connexion à iCloud…</p>}
            {appleState === 'verifying' && <p className="login-hint">Ouverture de ta collection…</p>}
            {appleState === 'ready' && (
              <p className="login-hint">
                Ta collection est rangée dans ton iCloud et suit ton compte Apple,
                sur le web comme sur iPhone.
              </p>
            )}
          </section>
        )}

        {error && (
          <div className="error-message" role="alert" style={{ marginBottom: 16 }}>
            {error}
          </div>
        )}

        <button
          className="btn btn-secondary btn-full"
          onClick={handleTest}
          disabled={isLoading}
        >
          Essayer sans compte
        </button>
        <p className="login-hint" style={{ marginTop: 6 }}>
          Mode découverte : 2 h, rien n’est enregistré.
        </p>

        {cloudAvailable && !showLegacy && config?.legacyPassword && (
          <button type="button" className="login-link" onClick={() => setShowLegacy(true)}>
            Ancien accès par mot de passe
          </button>
        )}

        {showLegacy && (
          <form onSubmit={handleLegacy} noValidate className="login-legacy">
            {cloudAvailable && (
              <p className="login-hint" style={{ marginBottom: 12 }}>
                Accès historique, conservé le temps de la migration vers iCloud.
              </p>
            )}
            <div className="form-group">
              <label className="form-label" htmlFor="username">Identifiant</label>
              <input
                id="username"
                type="text"
                className="form-input"
                value={username}
                onChange={(e) => setUsername(e.target.value)}
                autoComplete="username"
                autoCapitalize="none"
              />
            </div>
            <div className="form-group">
              <label className="form-label" htmlFor="password">Mot de passe</label>
              <input
                id="password"
                type="password"
                className="form-input"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                autoComplete="current-password"
              />
            </div>
            <button type="submit" className="btn btn-primary btn-full" disabled={isLoading}>
              {isLoading ? 'Connexion…' : 'Entrer'}
            </button>
          </form>
        )}

        <p className="login-footer">
          CLHV-Solutions · {BUILD_DATE} · v{VERSION}
        </p>
      </div>
    </div>
  );
}

export default Login;
