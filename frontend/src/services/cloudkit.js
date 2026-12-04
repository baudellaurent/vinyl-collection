/**
 * CloudKit JS bootstrap for the web client.
 *
 * The collection of an Apple account lives in its iCloud private database.
 * The web and the native app read and write the same records, so both stay
 * in sync without any server in between.
 */
import axios from 'axios';

const SCRIPT_URL = 'https://cdn.apple-cloudkit.com/ck/2/cloudkit.js';
const TOKEN_KEY = 'vinyl_ck_web_token';

export const SIGN_IN_BUTTON_ID = 'apple-sign-in-button';
export const SIGN_OUT_BUTTON_ID = 'apple-sign-out-button';

let scriptPromise = null;
let configPromise = null;
let containerPromise = null;

/** Public server config: which sign-in methods exist, and the CloudKit container. */
export function getAuthConfig() {
  if (!configPromise) {
    configPromise = axios
      .get(`${process.env.REACT_APP_API_URL || '/api'}/auth/config`, { timeout: 10000 })
      .then((r) => r.data)
      .catch((err) => {
        configPromise = null;
        throw err;
      });
  }
  return configPromise;
}

function loadScript() {
  if (window.CloudKit) return Promise.resolve(window.CloudKit);
  if (!scriptPromise) {
    scriptPromise = new Promise((resolve, reject) => {
      const s = document.createElement('script');
      s.src = SCRIPT_URL;
      s.async = true;
      s.onload = () => (window.CloudKit ? resolve(window.CloudKit) : reject(new Error('CloudKit JS failed to load')));
      s.onerror = () => {
        scriptPromise = null;
        reject(new Error('Impossible de charger CloudKit (connexion ?)'));
      };
      document.head.appendChild(s);
    });
  }
  return scriptPromise;
}

// We keep the iCloud web token ourselves so it can be sent once to our
// server for identity verification, and cleared on logout.
const authTokenStore = {
  getToken() {
    try {
      return localStorage.getItem(TOKEN_KEY);
    } catch {
      return null;
    }
  },
  putToken(_containerIdentifier, token) {
    try {
      if (token) localStorage.setItem(TOKEN_KEY, token);
      else localStorage.removeItem(TOKEN_KEY);
    } catch {}
  },
};

/**
 * Configure CloudKit JS once and return the default container.
 * Throws if the server has no CloudKit configuration.
 */
export function getContainer() {
  if (!containerPromise) {
    containerPromise = (async () => {
      const config = await getAuthConfig();
      if (!config?.cloudkit?.apiToken) {
        throw new Error('La connexion iCloud n’est pas encore configurée sur le serveur.');
      }
      const CloudKit = await loadScript();
      CloudKit.configure({
        locale: 'fr-fr',
        services: { authTokenStore },
        containers: [{
          containerIdentifier: config.cloudkit.container,
          environment: config.cloudkit.environment,
          apiTokenAuth: {
            apiToken: config.cloudkit.apiToken,
            persist: true,
            signInButton: { id: SIGN_IN_BUTTON_ID, theme: 'white' },
            signOutButton: { id: SIGN_OUT_BUTTON_ID, theme: 'white' },
          },
        }],
      });
      return CloudKit.getDefaultContainer();
    })().catch((err) => {
      containerPromise = null;
      throw err;
    });
  }
  return containerPromise;
}

/**
 * Restore the iCloud session. Renders Apple's sign-in button into
 * #apple-sign-in-button when the user is signed out.
 * @returns {Promise<object|null>} the user identity, or null if signed out
 */
export async function setUpAuth() {
  const container = await getContainer();
  return container.setUpAuth();
}

/** Resolves once the user completes Apple's sign-in popup. */
export async function whenUserSignsIn() {
  const container = await getContainer();
  return container.whenUserSignsIn();
}

/** The current iCloud web auth token, sent to our server to open a session. */
export function getWebAuthToken() {
  return authTokenStore.getToken();
}

/** Forget the iCloud session on this browser. */
export function clearCloudSession() {
  authTokenStore.putToken(null, null);
}
