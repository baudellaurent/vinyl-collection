const axios = require('axios');

const BASE_URL = 'https://api.discogs.com';
const TOKEN = process.env.DISCOGS_TOKEN;

const client = axios.create({
  baseURL: BASE_URL,
  headers: {
    'User-Agent': 'VinylCollection/1.0',
    ...(TOKEN ? { Authorization: `Discogs token=${TOKEN}` } : {}),
  },
  timeout: 10000,
});

/**
 * Normalize a Discogs release/search result into a consistent shape.
 */
function normalizeRelease(item) {
  return {
    id: String(item.id || ''),
    type: item.type === 'master' || item.type === 'release' ? item.type : null,
    master_id: item.master_id ? String(item.master_id) : null,
    title: item.title || '',
    artist: Array.isArray(item.artists)
      ? item.artists.map((a) => a.name).join(', ')
      : (item.artist || extractArtistFromTitle(item.title) || ''),
    year: item.year || null,
    genre: Array.isArray(item.genres)
      ? item.genres[0]
      : (Array.isArray(item.genre) ? item.genre[0] : null),
    cover_url: item.cover_image || item.thumb || null,
    rating: item.community?.rating?.average || null,
    rating_count: item.community?.rating?.count || null,
    discogs_artist_id: Array.isArray(item.artists) && item.artists[0]
      ? String(item.artists[0].id)
      : null,
    formats: Array.isArray(item.formats)
      ? item.formats.map((f) => f.name).join(', ')
      : null,
  };
}

/**
 * Some search results encode "Artist - Title" in the title field.
 */
function extractArtistFromTitle(title) {
  if (!title) return '';
  const parts = title.split(' - ');
  return parts.length > 1 ? parts[0].trim() : '';
}

/**
 * Search Discogs by barcode.
 * @param {string} barcode
 * @returns {Promise<Array>} Normalized release objects
 */
async function searchByBarcode(barcode) {
  const response = await client.get('/database/search', {
    params: { barcode, token: TOKEN },
  });
  const results = response.data.results || [];
  return results.map(normalizeRelease);
}

/**
 * Check if a title contains non-Latin characters (Japanese, Korean, Hebrew, etc.)
 */
function hasNonLatinChars(str) {
  if (!str) return false;
  return /[\u0400-\u04FF\u0590-\u05FF\u0600-\u06FF\u3000-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF]/.test(str);
}

/**
 * Search Discogs vinyl releases (and, on page 1 without a country filter,
 * masters) by artist and/or album title.
 *
 * Sorting is done by Discogs over the whole result set, not on one page:
 * 'weighted' = most wanted first (the popularity measure the discography also
 * uses), 'date' = oldest first, 'relevance' = Discogs order.
 *
 * @param {string} artist
 * @param {string} album
 * @param {string} country - e.g. 'US', 'UK', 'France' (empty = all)
 * @param {number} page
 * @param {string} sortOrder - 'relevance' | 'date' | 'weighted'
 * @returns {Promise<{results: Object[], hasMore: boolean}>}
 */
async function searchByArtistAlbum(artist, album, country = '', page = 1, sortOrder = 'relevance') {
  const baseParams = {
    artist,
    release_title: album,
    format: 'Vinyl',
    per_page: 25,
    page,
    token: TOKEN,
  };
  if (country) baseParams.country = country;
  if (sortOrder === 'weighted') {
    baseParams.sort = 'want';
    baseParams.sort_order = 'desc';
  } else if (sortOrder === 'date') {
    baseParams.sort = 'year';
    baseParams.sort_order = 'asc';
  }

  const releaseResponse = await client.get('/database/search', {
    params: { ...baseParams, type: 'release' },
  });
  const releases = (releaseResponse.data.results || [])
    .filter((r) => !hasNonLatinChars(r.title));
  const pagination = releaseResponse.data.pagination || {};

  // Masters first on page 1: one entry per album instead of every pressing
  let masters = [];
  if (!country && page === 1) {
    const masterResponse = await client.get('/database/search', {
      params: { ...baseParams, type: 'master', per_page: 10 },
    });
    masters = (masterResponse.data.results || [])
      .filter((r) => !hasNonLatinChars(r.title));
  }

  // Deduplicate by normalized title+year (a master and its pressings)
  const seen = new Set();
  let results = [...masters, ...releases].filter((r) => {
    const normalizedTitle = (r.title || '')
      .replace(/^[^-]+ - /i, '')
      .toLowerCase()
      .trim();
    const key = `${normalizedTitle}|${r.year || ''}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });

  // Keep the merged masters + releases in the requested order
  if (sortOrder === 'weighted') {
    results.sort((a, b) => (b.community?.want || 0) - (a.community?.want || 0));
  } else if (sortOrder === 'date') {
    const year = (r) => parseInt(r.year, 10) || 9999;
    results.sort((a, b) => year(a) - year(b));
  }

  return {
    results: results.map((item) => ({
      ...normalizeRelease(item),
      country: item.country || null,
      want: item.community?.want ?? null,
      have: item.community?.have ?? null,
    })),
    hasMore: (pagination.page || page) < (pagination.pages || 0),
  };
}

/**
 * Get full release details by Discogs release ID.
 * @param {string|number} releaseId
 * @returns {Promise<Object>} Normalized release object
 */
async function getRelease(releaseId) {
  const response = await client.get(`/releases/${releaseId}`, {
    params: { token: TOKEN },
  });
  return normalizeRelease(response.data);
}

/**
 * Get all master releases for an artist, using search API with sort options.
 * @param {string} artistName
 * @param {number} page
 * @param {string} sortOrder - 'weighted'|'date'|'relevance'
 * @returns {Promise<{releases: Array, total: number, hasMore: boolean}>}
 */
async function getArtistMasters(artistName, page = 1, sortOrder = 'weighted') {
  const PAGE_SIZE = 8;

  // Map sortOrder to Discogs sort param
  let discogsSort = 'want'; // default: most wanted = popularity proxy
  let discogsSortOrder = 'desc';
  if (sortOrder === 'date') {
    discogsSort = 'year';
    discogsSortOrder = 'asc';
  } else if (sortOrder === 'relevance') {
    discogsSort = undefined;
    discogsSortOrder = undefined;
  }

  const params = {
    artist: artistName,
    type: 'master',
    per_page: PAGE_SIZE,
    page,
    token: TOKEN,
  };
  if (discogsSort) {
    params.sort = discogsSort;
    params.sort_order = discogsSortOrder;
  }

  const response = await client.get('/database/search', { params });
  const data = response.data;
  const results = (data.results || []).filter((r) => !hasNonLatinChars(r.title));
  const total = data.pagination?.items || results.length;
  const hasMore = page < (data.pagination?.pages || 1);

  const releases = results.map((item) => ({
    id: String(item.id || ''),
    type: 'master',
    master_id: String(item.id || ''),
    title: item.title || '',
    artist: artistName,
    year: item.year || null,
    cover_url: item.cover_image || item.thumb || null,
    rating: item.community?.rating?.average || null,
    rating_count: item.community?.rating?.count || null,
    want: item.community?.want || null,
    have: item.community?.have || null,
    genre: Array.isArray(item.genre) ? item.genre[0] : null,
  }));

  return { releases, total, hasMore };
}

/**
 * Search for an artist by name and return their Discogs artist ID.
 * @param {string} artistName
 * @returns {Promise<string|null>} Discogs artist ID
 */
async function searchArtistId(artistName) {
  const response = await client.get('/database/search', {
    params: {
      q: artistName,
      type: 'artist',
      per_page: 5,
      token: TOKEN,
    },
  });
  const results = response.data.results || [];
  if (results.length === 0) return null;
  // Return the first result's ID
  return String(results[0].id);
}

/**
 * Search Discogs masters by genre and optional decade, sorted by popularity tier.
 * @param {string} genre - Discogs genre name (e.g. 'Rock', 'Jazz')
 * @param {number|null} decade - e.g. 1970
 * @param {'mainstream'|'culte'} popularityTier
 */
async function searchByGenreAndEra(genre, decade = null, popularityTier = 'mainstream', perPage = 25) {
  const params = {
    type: 'master',
    per_page: perPage,
    page: 1,
    token: TOKEN,
    sort: popularityTier === 'mainstream' ? 'want' : 'rating',
    sort_order: 'desc',
  };

  if (genre) params.genre = genre;
  if (decade) params.year = `${decade}-${decade + 9}`;

  const response = await client.get('/database/search', { params });
  const results = (response.data.results || []).filter((r) => !hasNonLatinChars(r.title));

  const releases = results.map((item) => {
    const rawTitle = item.title || '';
    const cleanTitle = rawTitle.replace(/^[^-]+ - /i, '').trim() || rawTitle;
    return {
      id: String(item.id || ''),
      type: 'master',
      master_id: String(item.id || ''),
      title: cleanTitle,
      artist: extractArtistFromTitle(item.title) || '',
      year: item.year || null,
      cover_url: item.cover_image || item.thumb || null,
      genre: Array.isArray(item.genre) ? item.genre[0] : null,
      want: item.community?.want || null,
      rating: item.community?.rating?.average || null,
      rating_count: item.community?.rating?.count || null,
    };
  });

  return { releases };
}

// ── Album details: tracklist and original year ──────────────────────────────

const DETAILS_TTL_MS = 24 * 60 * 60 * 1000;
const DETAILS_MAX = 3000;
const detailsCache = new Map();

function cached(key) {
  const hit = detailsCache.get(key);
  if (!hit) return undefined;
  if (Date.now() - hit.at > DETAILS_TTL_MS) {
    detailsCache.delete(key);
    return undefined;
  }
  return hit.value;
}

function remember(key, value) {
  if (detailsCache.size >= DETAILS_MAX) detailsCache.delete(detailsCache.keys().next().value);
  detailsCache.set(key, { at: Date.now(), value });
  return value;
}

/** Discogs disambiguates homonyms with a number: "Nirvana (2)". */
function cleanArtistName(name) {
  return String(name || '').replace(/\s*\(\d+\)$/, '').replace(/\*$/, '').trim();
}

function artistsOf(data) {
  return Array.isArray(data.artists) ? data.artists.map((a) => cleanArtistName(a.name)).join(', ') : '';
}

function coverOf(data) {
  const images = Array.isArray(data.images) ? data.images : [];
  const image = images.find((i) => i.type === 'primary') || images[0];
  return image?.uri || image?.uri150 || null;
}

function tracklistOf(data) {
  return (Array.isArray(data.tracklist) ? data.tracklist : [])
    .filter((t) => t.title || t.type_ === 'heading')
    .map((t) => ({
      position: t.position || '',
      title: t.title || '',
      duration: t.duration || '',
      heading: t.type_ === 'heading',
    }));
}

function normalizeTitle(title) {
  return String(title || '').replace(/^[^-]+ - /, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

async function fetchMaster(id) {
  const key = `master:${id}`;
  const hit = cached(key);
  if (hit !== undefined) return hit;
  const { data } = await client.get(`/masters/${id}`, { params: { token: TOKEN } });
  return remember(key, data);
}

async function fetchRelease(id) {
  const key = `release:${id}`;
  const hit = cached(key);
  if (hit !== undefined) return hit;
  const { data } = await client.get(`/releases/${id}`, { params: { token: TOKEN } });
  return remember(key, data);
}

function masterDetails(master) {
  return {
    id: String(master.id),
    type: 'master',
    master_id: String(master.id),
    title: master.title || '',
    artist: artistsOf(master),
    year: master.year || null,
    original_year: master.year || null,
    genre: Array.isArray(master.genres) ? master.genres[0] : null,
    cover_url: coverOf(master),
    tracklist: tracklistOf(master),
  };
}

/**
 * Tracklist and original release year of an album.
 *
 * Discogs ids of masters and releases are separate number spaces, and the
 * clients don't always know which one they hold (albums added from the
 * discography are masters). With no type, the release is tried first; if the
 * caller gave the album title and the release does not match it, the master
 * with that id is tried as well.
 *
 * @param {string} id
 * @param {'master'|'release'|undefined} type
 * @param {string} [titleHint]
 */
async function getDetails(id, type, titleHint = '') {
  if (type === 'master') return masterDetails(await fetchMaster(id));

  let release = null;
  try {
    release = await fetchRelease(id);
  } catch (err) {
    if (type === 'release' || err.response?.status !== 404) throw err;
  }

  const hint = normalizeTitle(titleHint);
  if (type !== 'release' && (!release || (hint && normalizeTitle(release.title) !== hint))) {
    try {
      const master = await fetchMaster(id);
      if (!release || normalizeTitle(master.title) === hint) return masterDetails(master);
    } catch (err) {
      if (!release) throw err;
    }
  }

  let originalYear = release.year || null;
  let tracklist = tracklistOf(release);
  if (release.master_id) {
    try {
      const master = await fetchMaster(release.master_id);
      if (master.year && (!originalYear || master.year < originalYear)) originalYear = master.year;
      if (!tracklist.length) tracklist = tracklistOf(master);
    } catch {
      // the release's own year stands in
    }
  }

  return {
    id: String(release.id),
    type: 'release',
    master_id: release.master_id ? String(release.master_id) : null,
    title: release.title || '',
    artist: artistsOf(release),
    year: release.year || null,
    original_year: originalYear,
    genre: Array.isArray(release.genres) ? release.genres[0] : null,
    cover_url: coverOf(release),
    country: release.country || null,
    tracklist,
  };
}

// ── Marketplace price ───────────────────────────────────────────────────────

const PRICE_TTL_MS = 6 * 60 * 60 * 1000;
const priceCache = new Map();

/**
 * Lowest price of an album on the Discogs marketplace, in euros.
 *
 * A release (a precise pressing) gives the price of that pressing. A master
 * (an album with all its pressings, as added from the discography) gives
 * the price of its main release, and links to every copy for sale.
 *
 * @param {string} id
 * @param {'master'|'release'|undefined} type
 * @param {string} [titleHint] see getDetails
 */
async function getPrice(id, type, titleHint = '') {
  const album = await getDetails(id, type, titleHint);
  let releaseId = album.type === 'release' ? album.id : null;
  if (!releaseId) {
    const master = await fetchMaster(album.id);
    releaseId = master.main_release ? String(master.main_release) : null;
  }
  const masterId = album.master_id || (album.type === 'master' ? album.id : null);
  const result = {
    release_id: releaseId,
    scope: album.type === 'release' ? 'release' : 'main_release',
    lowest_price: null,
    currency: 'EUR',
    num_for_sale: 0,
    url: album.type === 'master' && masterId
      ? `https://www.discogs.com/sell/list?master_id=${masterId}`
      : `https://www.discogs.com/sell/release/${releaseId}`,
  };
  if (!releaseId) return result;

  const hit = priceCache.get(releaseId);
  if (hit && Date.now() - hit.at < PRICE_TTL_MS) return { ...result, ...hit.value };

  const { data } = await client.get(`/marketplace/stats/${releaseId}`, {
    params: { curr_abbr: 'EUR', token: TOKEN },
  });
  const value = {
    lowest_price: typeof data.lowest_price?.value === 'number' ? data.lowest_price.value : null,
    currency: data.lowest_price?.currency || 'EUR',
    num_for_sale: data.num_for_sale || 0,
    blocked: Boolean(data.blocked_from_sale),
  };
  if (priceCache.size >= DETAILS_MAX) priceCache.delete(priceCache.keys().next().value);
  priceCache.set(releaseId, { at: Date.now(), value });
  return { ...result, ...value };
}

// ── A user's Discogs collection and wantlist (import) ───────────────────────

function importItem(entry) {
  const info = entry.basic_information || {};
  const formats = Array.isArray(info.formats) ? info.formats : [];
  const notes = (Array.isArray(entry.notes) ? entry.notes : [])
    .map((n) => String(n.value || '').trim())
    .filter(Boolean)
    .join(' · ');
  return {
    id: String(info.id || entry.id || ''),
    type: 'release',
    master_id: info.master_id ? String(info.master_id) : null,
    title: info.title || '',
    artist: artistsOf(info),
    year: info.year || null,
    genre: Array.isArray(info.genres) ? info.genres[0] : null,
    cover_url: info.cover_image || info.thumb || null,
    formats: formats.map((f) => f.name).join(', ') || null,
    vinyl: formats.length === 0 || formats.some((f) => f.name === 'Vinyl'),
    added_at: entry.date_added || null,
    notes: notes || null,
  };
}

/**
 * One page (100 items) of a Discogs user's collection or wantlist.
 * Only works for collections the user made public on Discogs.
 * @param {string} username
 * @param {'collection'|'wants'} list
 * @param {number} page
 */
async function getUserList(username, list = 'collection', page = 1) {
  const user = encodeURIComponent(username);
  const path = list === 'wants'
    ? `/users/${user}/wants`
    : `/users/${user}/collection/folders/0/releases`;
  try {
    const { data } = await client.get(path, {
      params: { per_page: 100, page, sort: 'added', sort_order: 'desc', token: TOKEN },
    });
    const items = (list === 'wants' ? data.wants : data.releases) || [];
    const pagination = data.pagination || {};
    return {
      items: items.map(importItem),
      page: pagination.page || page,
      pages: pagination.pages || 1,
      total: pagination.items ?? items.length,
    };
  } catch (err) {
    const status = err.response?.status;
    if (status === 404) {
      const e = new Error('Utilisateur Discogs introuvable.');
      e.status = 404;
      throw e;
    }
    if (status === 401 || status === 403) {
      const e = new Error(list === 'wants'
        ? 'Cette liste d’envies est privée sur Discogs.'
        : 'Cette collection est privée sur Discogs. Rends-la publique dans les réglages Discogs, ou importe le fichier CSV.');
      e.status = 403;
      throw e;
    }
    throw err;
  }
}

module.exports = {
  getDetails,
  getPrice,
  getUserList,
  cleanArtistName,
  searchByBarcode,
  searchByArtistAlbum,
  searchArtistId,
  getRelease,
  getArtistMasters,
  searchByGenreAndEra,
};
