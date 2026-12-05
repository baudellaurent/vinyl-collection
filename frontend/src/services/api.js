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

/**
 * Tracklist and original year of an album (Discogs).
 * @param {string} id Discogs id
 * @param {{ type?: 'master'|'release', title?: string }} hints
 */
export async function getAlbumDetails(id, { type, title } = {}) {
  const { data } = await api.get(`/search/details/${encodeURIComponent(id)}`, {
    params: { type: type || undefined, title: title || undefined },
  });
  return data;
}

/** Lowest Discogs marketplace price, in euros. Same id rules as getAlbumDetails. */
export async function getAlbumPrice(id, { type, title } = {}) {
  const { data } = await api.get(`/search/price/${encodeURIComponent(id)}`, {
    params: { type: type || undefined, title: title || undefined },
  });
  return data;
}

/** "À partir de 24,50 € · 312 en vente", or null when nothing is for sale. */
export function priceSummary(price) {
  if (!price || typeof price.lowest_price !== 'number' || !price.num_for_sale) return null;
  const amount = new Intl.NumberFormat('fr-FR', { style: 'currency', currency: price.currency || 'EUR' })
    .format(price.lowest_price);
  return `À partir de ${amount} · ${price.num_for_sale} en vente`;
}

/** What a vinyl lacks that Discogs' details provide (original year first). */
function detailsPatch(vinyl, details) {
  const patch = { original_year: details.original_year || vinyl.year || details.year || null };
  if (!vinyl.year && details.year) patch.year = details.year;
  if (!vinyl.master_id && details.master_id) patch.master_id = details.master_id;
  if (!vinyl.cover_url && details.cover_url) patch.cover_url = details.cover_url;
  if (!vinyl.genre && details.genre) patch.genre = details.genre;
  return patch;
}

/** Save what the details add to an iCloud vinyl (no-op for other sessions). */
export async function saveDetails(vinyl, details) {
  if (!isCloudSession() || !vinyl?.id || vinyl.original_year) return null;
  return cloud.updateVinyl(vinyl.id, detailsPatch(vinyl, details));
}

// iCloud: fetch the master id and original year after adding
async function fillDetails(vinyl, type) {
  if (!vinyl.discogs_id || !/^\d+$/.test(String(vinyl.discogs_id))) return;
  try {
    const details = await getAlbumDetails(vinyl.discogs_id, { type, title: vinyl.title });
    await saveDetails(vinyl, details);
  } catch (err) {
    console.warn('details lookup failed:', err.message);
  }
}

const SKIPPED_KEY = 'vinyl_details_skipped';

/**
 * Fill, one album every few seconds, the original year (and cover, master id…)
 * of iCloud vinyls that lack it: imported ones, or added before this version.
 * Stops on the first network or server problem; runs again on the next visit.
 * @param {() => boolean} isCancelled
 * @param {(vinyl) => void} onUpdate
 */
export async function backfillDetails(isCancelled, onUpdate = () => {}) {
  if (!isCloudSession()) return;
  let skipped;
  try {
    skipped = new Set(JSON.parse(localStorage.getItem(SKIPPED_KEY) || '[]'));
  } catch {
    skipped = new Set();
  }
  const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  await wait(5000);
  while (!isCancelled()) {
    const vinyl = cloud.allVinyls().find((v) => !v.original_year && v.discogs_id
      && /^\d+$/.test(String(v.discogs_id)) && !skipped.has(v.id));
    if (!vinyl) return;
    try {
      const details = await getAlbumDetails(vinyl.discogs_id, { title: vinyl.title });
      const updated = await saveDetails(vinyl, details);
      if (!updated?.original_year) skipped.add(vinyl.id);
      if (updated) onUpdate(updated);
    } catch (err) {
      if (err.status === 429) {
        await wait(60000);
        continue;
      }
      if (err.status !== 404 && err.status !== 400) return;
      skipped.add(vinyl.id);
    }
    try {
      localStorage.setItem(SKIPPED_KEY, JSON.stringify([...skipped]));
    } catch {}
    await wait(4000);
  }
}

/**
 * One page (100 items) of a public Discogs collection or wantlist.
 * @param {string} username
 * @param {'collection'|'wants'} list
 * @param {number} page
 */
export async function getDiscogsList(username, list = 'collection', page = 1) {
  const { data } = await api.get(`/import/discogs/${encodeURIComponent(username)}`, {
    params: { list, page },
    timeout: 30000,
  });
  return data;
}

/** Add a vinyl to the collection. */
export async function addToCollection(albumData) {
  if (isCloudSession()) {
    const { type, ...data } = albumData;
    const vinyl = await cloud.addVinyl(data);
    fillDetails(vinyl, type); // fire and forget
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
