const express = require('express');
const router = express.Router();
const auth = require('../middleware/auth');
const discogs = require('../services/discogs');

router.use(auth);

/**
 * GET /api/import/discogs/:username?list=collection|wants&page=
 * One page (100 items) of a public Discogs collection or wantlist, so the
 * client can copy it into its own iCloud. Nothing is stored on the server.
 */
router.get('/discogs/:username', async (req, res, next) => {
  try {
    const username = String(req.params.username || '').trim();
    if (!/^[\w.\-]{1,64}$/.test(username)) {
      return res.status(400).json({ error: 'Nom d’utilisateur Discogs invalide.' });
    }
    const list = req.query.list === 'wants' ? 'wants' : 'collection';
    const page = Math.min(Math.max(1, parseInt(req.query.page, 10) || 1), 500);
    res.json(await discogs.getUserList(username, list, page));
  } catch (err) {
    if (err.status === 404 || err.status === 403) {
      return res.status(err.status).json({ error: err.message });
    }
    if (err.response?.status === 429) {
      return res.status(429).json({ error: 'Discogs est très sollicité, réessaie dans une minute.' });
    }
    next(err);
  }
});

module.exports = router;
