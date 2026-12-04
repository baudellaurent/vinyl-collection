const crypto = require('crypto');
const express = require('express');
const router = express.Router();
const auth = require('../middleware/auth');
const { query } = require('../db');
const { getRecommendations } = require('../services/recommendations');

router.use(auth);

// Per-user cache, so one user never sees another user's recommendations.
// Key = user id + hash of the collection used to compute them.
const CACHE_TTL = 10 * 60 * 1000; // 10 minutes
const CACHE_MAX_ENTRIES = 500;
const MAX_VINYLS = 5000;
const cache = new Map(); // key -> { userId, value, at }

const EMPTY_TEST = {
  profile: null,
  byArtist: [],
  byGenre: [],
  byDiscovery: [],
  testMode: true,
};

function cacheGet(key) {
  const hit = cache.get(key);
  if (!hit) return null;
  if (Date.now() - hit.at > CACHE_TTL) {
    cache.delete(key);
    return null;
  }
  return hit.value;
}

function cacheSet(key, userId, value) {
  if (cache.size >= CACHE_MAX_ENTRIES) {
    // Map keeps insertion order: drop the oldest entry
    cache.delete(cache.keys().next().value);
  }
  cache.set(key, { userId, value, at: Date.now() });
}

function clearUser(userId) {
  for (const [key, entry] of cache.entries()) {
    if (entry.userId === userId) cache.delete(key);
  }
}

// Keep only the fields the recommendation engine reads
function sanitizeVinyl(v) {
  const str = (x, max = 500) => (typeof x === 'string' ? x.slice(0, max) : x == null ? null : String(x).slice(0, max));
  const num = (x) => (x === null || x === undefined || x === '' || Number.isNaN(Number(x)) ? null : Number(x));
  return {
    artist: str(v.artist),
    title: str(v.title),
    genre: str(v.genre, 200),
    year: num(v.year),
    discogs_id: str(v.discogs_id, 50),
    master_id: str(v.master_id, 50),
    discogs_rating_count: num(v.discogs_rating_count),
    added_at: str(v.added_at, 40),
  };
}

function collectionHash(vinyls) {
  const ids = vinyls
    .map((v) => `${v.discogs_id || ''}|${v.master_id || ''}|${v.artist || ''}|${v.title || ''}|${v.added_at || ''}`)
    .sort();
  return crypto.createHash('sha256').update(ids.join('\n')).digest('hex').slice(0, 32);
}

async function respond(req, res, next, vinyls) {
  try {
    const key = `${req.authUser}:${collectionHash(vinyls)}`;
    const cached = cacheGet(key);
    if (cached) return res.json(cached);

    const recommendations = await getRecommendations(vinyls);
    cacheSet(key, req.authUser, recommendations);
    res.json(recommendations);
  } catch (err) {
    next(err);
  }
}

/**
 * GET /api/recommendations
 * Legacy personal account: computed from the Postgres collection.
 */
router.get('/', async (req, res, next) => {
  if (req.authMode === 'test') return res.json(EMPTY_TEST);
  if (req.authMode === 'apple') {
    return res.status(409).json({
      error: 'This account stores its collection in iCloud: use POST /api/recommendations with the collection.',
      storage: 'icloud',
    });
  }
  try {
    const result = await query('SELECT * FROM vinyls ORDER BY added_at DESC');
    return respond(req, res, next, result.rows);
  } catch (err) {
    next(err);
  }
});

/**
 * POST /api/recommendations
 * Body: { vinyls: [{ artist, title, genre, year, discogs_id, master_id, discogs_rating_count, added_at }] }
 * For iCloud accounts: the client sends its collection, the server keeps nothing but a short cache.
 */
router.post('/', async (req, res, next) => {
  if (req.authMode === 'test') return res.json(EMPTY_TEST);
  const { vinyls } = req.body || {};
  if (!Array.isArray(vinyls)) {
    return res.status(400).json({ error: 'Body must contain a "vinyls" array' });
  }
  if (vinyls.length > MAX_VINYLS) {
    return res.status(413).json({ error: `Collection too large (max ${MAX_VINYLS} vinyls)` });
  }
  const clean = vinyls
    .filter((v) => v && typeof v === 'object')
    .map(sanitizeVinyl)
    .filter((v) => v.artist || v.title);
  return respond(req, res, next, clean);
});

// Invalidate this user's cache (called after adding/removing a vinyl)
router.delete('/cache', (req, res) => {
  clearUser(req.authUser);
  res.json({ ok: true });
});

module.exports = router;
