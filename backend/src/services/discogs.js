const axios = require('axios');

const BASE_URL = 'https://api.discogs.com';
const TOKEN = process.env.DISCOGS_TOKEN;

const client = axios.create({
  baseURL: BASE_URL,
  headers: {
    'User-Agent': 'VinylCollection/1.0',
    'Authorization': `Discogs token=${TOKEN}`,
  },
  timeout: 10000,
});

/**
 * Normalize a Discogs release/search result into a consistent shape.
 */
function normalizeRelease(item) {
  return {
    id: String(item.id || ''),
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

module.exports = {
  searchByBarcode,
  searchByArtistAlbum,
  searchArtistId,
  getRelease,
  getArtistMasters,
  searchByGenreAndEra,
};
