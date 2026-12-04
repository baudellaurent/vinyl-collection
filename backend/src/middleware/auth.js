const jwt = require('jsonwebtoken');
const testStore = require('../services/testStore');

const JWT_SECRET = process.env.JWT_SECRET || process.env.API_KEY;
const API_KEY = process.env.API_KEY;

/**
 * The legacy password account (Postgres collection, ?autologin= kiosk link)
 * can be switched off once its collection has been imported into iCloud:
 * LEGACY_LOGIN_ENABLED=false. Its existing sessions then stop working too.
 */
function legacyEnabled() {
  return process.env.LEGACY_LOGIN_ENABLED !== 'false';
}

function auth(req, res, next) {
  // 1. Check JWT Bearer token
  const authHeader = req.headers.authorization;
  if (authHeader?.startsWith('Bearer ')) {
    const token = authHeader.slice(7);
    try {
      const decoded = jwt.verify(token, JWT_SECRET);
      if (decoded.mode === 'personal' && !legacyEnabled()) {
        return res.status(401).json({ error: 'The password access has been retired. Sign in with Apple.' });
      }
      req.authMode = decoded.mode;
      req.authUser = decoded.sub || decoded.username;
      req.authToken = token;
      // Init test session if needed
      if (decoded.mode === 'test') {
        testStore.initSession(token, decoded.exp * 1000);
      }
      return next();
    } catch {
      return res.status(401).json({ error: 'Invalid or expired token. Please log in again.' });
    }
  }

  // 2. Check x-api-key (legacy)
  const apiKey = req.headers['x-api-key'];
  if (apiKey && apiKey === API_KEY && legacyEnabled()) {
    req.authMode = 'personal';
    req.authUser = process.env.ADMIN_USER || 'Laurent';
    return next();
  }

  return res.status(401).json({ error: 'Authentication required' });
}

/**
 * Apple accounts keep their collection in iCloud (CloudKit private DB), not in
 * Postgres. Routes that read or write the legacy Postgres collection are only
 * for the legacy personal account and the in-memory test mode.
 */
function rejectAppleAccounts(req, res, next) {
  if (req.authMode === 'apple') {
    return res.status(409).json({
      error: 'This account stores its collection in iCloud, not on the server.',
      storage: 'icloud',
    });
  }
  return next();
}

function requirePersonal(req, res, next) {
  if (req.authMode !== 'personal') {
    return res.status(403).json({ error: 'Only available to the legacy personal account.' });
  }
  return next();
}

module.exports = auth;
module.exports.legacyEnabled = legacyEnabled;
module.exports.rejectAppleAccounts = rejectAppleAccounts;
module.exports.requirePersonal = requirePersonal;
