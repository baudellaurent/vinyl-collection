import axios from 'axios';
import * as cloud from './cloudStore';

const AUTH_KEY = 'vinyl_auth';

const api = axios.create({
  baseURL: process.env.REACT_APP_API_URL || '/api',
  headers: {
    'Content-Type': 'application/json',
  },
  timeout: 15000,
});

function storedAuth() {
  try {
    const stored = localStorage.getItem(AUTH_KEY);
    return stored ? JSON.parse(stored) : null;
  } catch {
    return null;
  }
}

/** Apple accounts keep their collection in iCloud, not on the server. */
export function isCloudSession() {
  return storedAuth()?.mode === 'apple';
}

// Inject the session token, unless the caller set its own (legacy import)
api.interceptors.request.use((config) => {
  const token = storedAuth()?.token;
  if (token && !config.headers['Authorization']) {
    config.headers['Authorization'] = `Bearer ${token}`;
  }
  return config;
});

// Response interceptor for consistent error handling
api.interceptors.response.use(
  (response) => response,
  (error) => {
    const message =
      error.response?.data?.error ||
      error.message ||
      'An unexpected error occurred';
    const err = new Error(message);
    err.status = error.response?.status;
    return Promise.reject(err);
  }
);

// Mark Discogs results the user owns, from the iCloud collection
function markOwned(items, { byMaster = false } = {}) {
  const { discogsIds, masterIds } = cloud.ownedSets();
  return items.map((item) => ({
    ...item,
    inCollection: discogsIds.has(String(item.id))
      || (byMaster && masterIds.has(String(item.id)))
      || Boolean(item.master_id && masterIds.has(String(item.master_id))),
  }));
}

async function syncQuietly() {
  try {
    await cloud.sync();
  } catch {
    // ownership falls back to the local cache
  }
}

/** Fetch the full vinyl collection, optionally filtered by search term. */
export async function getCollection(search = '') {
  if (isCloudSession()) return cloud.getCollection(search);
  const params = search ? { search } : {};
  const { data } = await api.get('/collection', { params });
  return data;
}

/** Search Discogs by barcode and check if it's in the collection. */
export async function searchBarcode(barcode) {
  const { data } = await api.get(`/search/barcode/${encodeURIComponent(barcode)}`);
  if (!isCloudSession()) return data;

  await syncQuietly();
  const entry = cloud.findByBarcode(barcode)
    || (data.album?.id ? cloud.findByDiscogsId(data.album.id) : null);
  return { ...data, inCollection: Boolean(entry), collectionEntry: entry };
}

/** Search Discogs by artist and/or album name. */
export async function searchQuery(artist = '', album = '', country = '', page = 1, sortOrder = 'relevance') {
  const { data } = await api.get('/search/query', {
    params: { artist, album, country, page, sortOrder },
  });
  if (!isCloudSession()) return data;

  await syncQuietly();
  return { ...data, results: markOwned(data.results || []) };
}

// iCloud: fetch the Discogs master id after adding, as the server does for Postgres
async function fillMasterId(vinyl) {
  if (vinyl.master_id || !vinyl.discogs_id || !/^\d+$/.test(String(vinyl.discogs_id))) return;
  try {
    const { data } = await api.get(`/search/master/${encodeURIComponent(vinyl.discogs_id)}`);
    if (data.master_id) await cloud.updateVinyl(vinyl.id, { master_id: data.master_id });
  } catch (err) {
    console.warn('master_id lookup failed:', err.message);
  }
}

/** Add a vinyl to the collection. */
export async function addToCollection(albumData) {
  if (isCloudSession()) {
    const vinyl = await cloud.addVinyl(albumData);
    fillMasterId(vinyl); // fire and forget
    invalidateRecommendationsCache();
    return { vinyl };
  }
  const { data } = await api.post('/collection', albumData);
  return data;
}

/** Remove a vinyl from the collection by Discogs ID. */
export async function removeFromCollectionByDiscogsId(discogsId) {
  if (isCloudSession()) {
    const result = await cloud.removeByDiscogsId(discogsId);
    invalidateRecommendationsCache();
    return result;
  }
  const { data } = await api.delete(`/collection/discogs/${encodeURIComponent(discogsId)}`);
  return data;
}

/** Remove a vinyl from the collection by ID. */
export async function removeFromCollection(id) {
  if (isCloudSession()) {
    const result = await cloud.removeVinyl(id);
    invalidateRecommendationsCache();
    return result;
  }
  const { data } = await api.delete(`/collection/${id}`);
  return data;
}

/** Quick check if a barcode is already in the collection. */
export async function checkBarcode(barcode) {
  if (isCloudSession()) {
    await syncQuietly();
    const vinyl = cloud.findByBarcode(barcode);
    return { inCollection: Boolean(vinyl), vinyl };
  }
  const { data } = await api.get(`/collection/check/${encodeURIComponent(barcode)}`);
  return data;
}

/** Get artist discography ranked by weighted rating. */
export async function getDiscography(artistName, page = 1, sortOrder = 'weighted') {
  const { data } = await api.get(`/discography/${encodeURIComponent(artistName)}`, {
    params: { page, sortOrder },
  });
  if (!isCloudSession()) return data;

  await syncQuietly();
  return { ...data, releases: markOwned(data.releases || [], { byMaster: true }) };
}

/** Get personalized recommendations based on the collection. */
export async function getRecommendations() {
  if (isCloudSession()) {
    const { vinyls } = await cloud.getCollection();
    const minimal = vinyls.map((v) => ({
      artist: v.artist,
      title: v.title,
      genre: v.genre,
      year: v.year,
      discogs_id: v.discogs_id,
      master_id: v.master_id,
      discogs_rating_count: v.discogs_rating_count,
      added_at: v.added_at,
    }));
    const { data } = await api.post('/recommendations', { vinyls: minimal });
    return data;
  }
  const { data } = await api.get('/recommendations');
  return data;
}

/** Invalidate the recommendations cache (call after adding/removing a vinyl). */
export async function invalidateRecommendationsCache() {
  try {
    await api.delete('/recommendations/cache');
  } catch {
    // non-blocking
  }
}

/**
 * Read the legacy (password) collection, to import it into iCloud.
 * Uses the legacy credentials only for this call: the current session is kept.
 */
export async function fetchLegacyExport(username, password) {
  const { data: login } = await api.post('/auth/login', { username, password });
  const { data } = await api.get('/collection/export', {
    headers: { Authorization: `Bearer ${login.token}` },
    timeout: 60000,
  });
  return data;
}

export default api;
