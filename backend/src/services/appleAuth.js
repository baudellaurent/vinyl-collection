/**
 * Apple identity verification.
 *
 * Two entry points, one per client:
 *  - Native app  → "Sign in with Apple" identity token (a JWT signed by Apple),
 *                  verified locally against Apple's public keys (JWKS).
 *  - Web (CloudKit JS) → ckWebAuthToken, verified by asking CloudKit Web
 *                  Services who the current user is.
 *
 * Both return a stable, provider-prefixed user id. No user data is stored on
 * the server: the collection itself lives in each user's iCloud private DB.
 */
const crypto = require('crypto');
const axios = require('axios');
const jwt = require('jsonwebtoken');

const APPLE_ISSUER = 'https://appleid.apple.com';
const APPLE_JWKS_URL = 'https://appleid.apple.com/auth/keys';
const JWKS_TTL_MS = 6 * 60 * 60 * 1000; // 6h; refreshed early on unknown kid

let jwksCache = { keys: null, fetchedAt: 0 };

function config() {
  return {
    // Comma-separated: app bundle id (native) and, if used, the Services ID (web)
    clientIds: (process.env.APPLE_CLIENT_IDS || '')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean),
    ckContainer: process.env.CLOUDKIT_CONTAINER || '',
    ckEnvironment: process.env.CLOUDKIT_ENVIRONMENT || 'development',
    ckApiToken: process.env.CLOUDKIT_API_TOKEN || '',
    // The site's address, e.g. https://example.com. Apple only accepts an API
    // token restricted to some domains from those origins, server calls included.
    ckOrigin: (process.env.CLOUDKIT_ORIGIN || '').replace(/\/+$/, ''),
  };
}

function isAppleConfigured() {
  return config().clientIds.length > 0;
}

function isCloudKitConfigured() {
  const c = config();
  return Boolean(c.ckContainer && c.ckApiToken);
}

function authError(message, status = 401) {
  const err = new Error(message);
  err.status = status;
  err.expose = true;
  return err;
}

async function fetchJwks(force = false) {
  const fresh = Date.now() - jwksCache.fetchedAt < JWKS_TTL_MS;
  if (jwksCache.keys && fresh && !force) return jwksCache.keys;
  const { data } = await axios.get(APPLE_JWKS_URL, { timeout: 8000 });
  if (!Array.isArray(data?.keys)) throw new Error('Invalid JWKS response from Apple');
  jwksCache = { keys: data.keys, fetchedAt: Date.now() };
  return data.keys;
}

async function getAppleKey(kid) {
  let keys = await fetchJwks();
  let jwk = keys.find((k) => k.kid === kid);
  if (!jwk) {
    // Apple rotates keys: refetch once before giving up
    keys = await fetchJwks(true);
    jwk = keys.find((k) => k.kid === kid);
  }
  if (!jwk) throw authError('Unknown Apple signing key');
  return crypto.createPublicKey({ key: jwk, format: 'jwk' });
}

/**
 * Verify a Sign in with Apple identity token.
 * @returns {Promise<{ userId: string, email: string|null }>}
 */
async function verifyAppleIdentityToken(identityToken) {
  const { clientIds } = config();
  if (!clientIds.length) throw authError('Sign in with Apple is not configured on this server', 503);
  if (typeof identityToken !== 'string' || identityToken.split('.').length !== 3) {
    throw authError('Malformed identity token', 400);
  }

  const decoded = jwt.decode(identityToken, { complete: true });
  if (!decoded?.header?.kid || decoded.header.alg !== 'RS256') {
    throw authError('Malformed identity token', 400);
  }

  const key = await getAppleKey(decoded.header.kid);
  let payload;
  try {
    payload = jwt.verify(identityToken, key, {
      algorithms: ['RS256'],
      issuer: APPLE_ISSUER,
      audience: clientIds,
    });
  } catch (e) {
    throw authError(`Invalid Apple identity token: ${e.message}`);
  }

  if (!payload.sub) throw authError('Apple identity token has no subject');
  return { userId: `apple:${payload.sub}`, email: payload.email || null };
}

/**
 * Verify a CloudKit JS web auth token by fetching the current user.
 * @param {string} ckWebAuthToken the browser's iCloud session
 * @param {string} [requestOrigin] the Origin header the browser sent us; used
 *   when CLOUDKIT_ORIGIN is not set
 * @returns {Promise<{ userId: string }>}
 */
async function verifyCloudKitWebToken(ckWebAuthToken, requestOrigin) {
  const { ckContainer, ckEnvironment, ckApiToken, ckOrigin } = config();
  if (!ckContainer || !ckApiToken) throw authError('CloudKit is not configured on this server', 503);
  if (typeof ckWebAuthToken !== 'string' || ckWebAuthToken.length < 10) {
    throw authError('Malformed CloudKit token', 400);
  }

  const url = `https://api.apple-cloudkit.com/database/1/${encodeURIComponent(ckContainer)}`
    + `/${encodeURIComponent(ckEnvironment)}/public/users/current`;

  const origin = ckOrigin || (/^https:\/\/[^/\s]+$/.test(requestOrigin || '') ? requestOrigin : '');

  let data;
  try {
    ({ data } = await axios.get(url, {
      params: { ckAPIToken: ckApiToken, ckWebAuthToken },
      headers: origin ? { Origin: origin } : {},
      timeout: 8000,
    }));
  } catch (e) {
    const status = e.response?.status;
    console.warn('CloudKit session check refused:', status, e.response?.data?.serverErrorCode || e.code);
    if (status === 401 || status === 421) throw authError('CloudKit session is not valid');
    throw authError('CloudKit verification failed', 502);
  }

  if (!data?.userRecordName) throw authError('CloudKit session is not valid');
  return { userId: `ck:${data.userRecordName}` };
}

module.exports = {
  verifyAppleIdentityToken,
  verifyCloudKitWebToken,
  isAppleConfigured,
  isCloudKitConfigured,
  // exposed for tests
  _setJwksForTests(keys) {
    jwksCache = { keys, fetchedAt: Date.now() };
  },
};
