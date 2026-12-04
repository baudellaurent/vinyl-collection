const express = require('express');
const router = express.Router();
const jwt = require('jsonwebtoken');
const rateLimit = require('express-rate-limit');
const appleAuth = require('../services/appleAuth');
const { legacyEnabled } = require('../middleware/auth');

const JWT_SECRET = process.env.JWT_SECRET || process.env.API_KEY;
const JWT_EXPIRES = '365d';
const TEST_EXPIRES = '2h';
const APPLE_EXPIRES = '365d';

// Brute-force protection on every credential-checking route
const loginLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 20,
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many login attempts, please try again later.' },
});

function issueAppleSession(res, userId, provider) {
  const token = jwt.sign(
    { sub: userId, username: userId, mode: 'apple', provider },
    JWT_SECRET,
    { expiresIn: APPLE_EXPIRES }
  );
  res.json({ token, mode: 'apple', provider, expiresIn: APPLE_EXPIRES });
}

function sendAuthError(res, err) {
  const status = err.expose ? err.status : 502;
  if (!err.expose) console.error('Apple auth error:', err.message);
  res.status(status).json({ error: err.expose ? err.message : 'Apple verification failed' });
}

/**
 * GET /api/auth/config
 * Public: tells clients which sign-in methods this server offers.
 */
router.get('/config', (req, res) => {
  res.json({
    apple: appleAuth.isAppleConfigured(),
    cloudkit: appleAuth.isCloudKitConfigured()
      ? {
          container: process.env.CLOUDKIT_CONTAINER,
          environment: process.env.CLOUDKIT_ENVIRONMENT || 'development',
          // CloudKit JS API tokens are public by design: Apple only accepts
          // them from the domains allowed in CloudKit Console.
          apiToken: process.env.CLOUDKIT_API_TOKEN,
        }
      : null,
    legacyPassword: legacyEnabled(),
    test: true,
  });
});

/**
 * POST /api/auth/apple
 * Native app: Body { identityToken } from Sign in with Apple.
 * Returns: { token, mode: 'apple' }
 */
router.post('/apple', loginLimiter, async (req, res) => {
  try {
    const { userId } = await appleAuth.verifyAppleIdentityToken(req.body?.identityToken);
    issueAppleSession(res, userId, 'apple');
  } catch (err) {
    sendAuthError(res, err);
  }
});

/**
 * POST /api/auth/cloudkit
 * Web (CloudKit JS): Body { ckWebAuthToken } obtained after the iCloud sign-in.
 * Returns: { token, mode: 'apple' }
 */
router.post('/cloudkit', loginLimiter, async (req, res) => {
  try {
    const { userId } = await appleAuth.verifyCloudKitWebToken(req.body?.ckWebAuthToken, req.get('origin'));
    issueAppleSession(res, userId, 'cloudkit');
  } catch (err) {
    sendAuthError(res, err);
  }
});

// Credentials from env
const ADMIN_USER = process.env.ADMIN_USER || 'Laurent';
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || process.env.DB_PASSWORD;

/**
 * POST /api/auth/login  (legacy, kept during the iCloud migration)
 * Body: { username, password }
 * Returns: { token, mode: 'personal' }
 */
router.post('/login', loginLimiter, (req, res) => {
  if (!legacyEnabled()) {
    return res.status(410).json({ error: 'The password access has been retired. Sign in with Apple.' });
  }
  const { username, password } = req.body || {};

  if (!username || !password) {
    return res.status(400).json({ error: 'Username and password required' });
  }

  // Case-insensitive username check
  if (username.toLowerCase() !== ADMIN_USER.toLowerCase() || password !== ADMIN_PASSWORD) {
    return res.status(401).json({ error: 'Invalid credentials' });
  }

  const token = jwt.sign(
    { username: ADMIN_USER, mode: 'personal' },
    JWT_SECRET,
    { expiresIn: JWT_EXPIRES }
  );

  res.json({ token, mode: 'personal', expiresIn: JWT_EXPIRES });
});

/**
 * POST /api/auth/test
 * Returns a test token (no credentials needed)
 */
router.post('/test', (req, res) => {
  const token = jwt.sign(
    { username: 'test', mode: 'test' },
    JWT_SECRET,
    { expiresIn: TEST_EXPIRES }
  );

  res.json({ token, mode: 'test', expiresIn: TEST_EXPIRES });
});

/**
 * GET /api/auth/verify
 * Verify token validity
 */
router.get('/verify', (req, res) => {
  const authHeader = req.headers.authorization;
  if (!authHeader?.startsWith('Bearer ')) {
    return res.status(401).json({ valid: false });
  }
  const token = authHeader.slice(7);
  try {
    const decoded = jwt.verify(token, JWT_SECRET);
    res.json({ valid: true, mode: decoded.mode, username: decoded.username, provider: decoded.provider || null });
  } catch {
    res.status(401).json({ valid: false });
  }
});

module.exports = router;
module.exports.JWT_SECRET = JWT_SECRET;
