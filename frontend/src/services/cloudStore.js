/**
 * The collection of an Apple account, stored in its iCloud private database.
 *
 * Shared schema (the native app uses the same one):
 *   zone        "Collection" (custom zone, so clients can sync by change token)
 *   record type "Vinyl"
 *   recordName  "discogs-<discogsID>" when known, else "vinyl-<uuid>"
 *   fields      title, artist, year, originalYear, genre, coverURL, barcode, discogsID,
 *               masterID, musicbrainzID, discogsRating, discogsRatingCount,
 *               notes, addedAt, legacyID
 *
 * Records are exposed to the UI with the same snake_case shape as the legacy
 * Postgres rows, so pages don't need to know where the data comes from.
 */
import { getContainer } from './cloudkit';

export const ZONE_ID = { zoneName: 'Collection' };
export const RECORD_TYPE = 'Vinyl';
const CACHE_KEY = 'vinyl_ck_cache_v1';
const SYNC_MIN_INTERVAL_MS = 5000;
const BATCH_SIZE = 100;

let state = emptyState();

function emptyState() {
  return { records: new Map(), syncToken: null, lastSync: 0, zoneReady: false, syncing: null };
}

// ── Local cache, so the collection shows instantly and offline ──────────────

function loadCache() {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (!raw) return;
    const { syncToken, vinyls } = JSON.parse(raw);
    state.syncToken = syncToken || null;
    state.records = new Map((vinyls || []).map((v) => [v.id, v]));
  } catch {}
}

function saveCache() {
  try {
    localStorage.setItem(CACHE_KEY, JSON.stringify({
      syncToken: state.syncToken,
      vinyls: [...state.records.values()],
    }));
  } catch {}
}

loadCache();

/** Forget everything (logout). */
export function resetCloudStore() {
  state = emptyState();
  try {
    localStorage.removeItem(CACHE_KEY);
  } catch {}
}

// ── Mapping ──────────────────────────────────────────────────────────────────

const FIELD_MAP = [
  // [ui key, CloudKit field, kind]
  ['title', 'title', 'string'],
  ['artist', 'artist', 'string'],
  ['year', 'year', 'int'],
  ['original_year', 'originalYear', 'int'],
  ['genre', 'genre', 'string'],
  ['cover_url', 'coverURL', 'string'],
  ['barcode', 'barcode', 'string'],
  ['discogs_id', 'discogsID', 'string'],
  ['master_id', 'masterID', 'string'],
  ['musicbrainz_id', 'musicbrainzID', 'string'],
  ['discogs_rating', 'discogsRating', 'double'],
  ['discogs_rating_count', 'discogsRatingCount', 'int'],
  ['notes', 'notes', 'string'],
  ['legacy_id', 'legacyID', 'int'],
];

/**
 * Discogs titles read "Artist - Title"; the artist has its own field, so keep
 * only the album name (as the iOS app does).
 */
export function albumTitle(title, artist) {
  const t = String(title || '').trim();
  const prefix = `${String(artist || '').trim()} - `;
  return prefix.length > 3 && t.toLowerCase().startsWith(prefix.toLowerCase()) && t.length > prefix.length
    ? t.slice(prefix.length).trim()
    : t;
}

function toFields(vinyl) {
  const fields = {};
  for (const [key, field, kind] of FIELD_MAP) {
    const v = vinyl[key];
    if (v === undefined || v === null || v === '') continue;
    if (key === 'title') {
      fields.title = { value: albumTitle(v, vinyl.artist), type: 'STRING' };
      continue;
    }
    // Explicit types: CloudKit fixes a field's type on first save, and the
    // iOS app writes the same fields (a rating of 4 must stay a DOUBLE).
    if (kind === 'string') fields[field] = { value: String(v), type: 'STRING' };
    else if (kind === 'int' && Number.isFinite(Number(v))) fields[field] = { value: Math.round(Number(v)), type: 'INT64' };
    else if (kind === 'double' && Number.isFinite(Number(v))) fields[field] = { value: Number(v), type: 'DOUBLE' };
  }
  const added = vinyl.added_at ? new Date(vinyl.added_at).getTime() : Date.now();
  fields.addedAt = { value: Number.isFinite(added) ? added : Date.now(), type: 'TIMESTAMP' };
  return fields;
}

export function fromRecord(record) {
  const f = record.fields || {};
  const vinyl = { id: record.recordName, recordChangeTag: record.recordChangeTag };
  for (const [key, field] of FIELD_MAP) {
    vinyl[key] = f[field]?.value ?? null;
  }
  vinyl.added_at = f.addedAt?.value ? new Date(f.addedAt.value).toISOString() : null;
  return vinyl;
}

export function recordNameFor(vinyl) {
  if (vinyl.discogs_id) return `discogs-${String(vinyl.discogs_id).replace(/[^\w-]/g, '')}`;
  const uuid = window.crypto?.randomUUID
    ? window.crypto.randomUUID()
    : `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
  return `vinyl-${uuid}`;
}

// ── Errors ───────────────────────────────────────────────────────────────────

const MESSAGES = {
  AUTHENTICATION_REQUIRED: 'Ta session iCloud a expiré. Reconnecte-toi.',
  AUTHENTICATION_FAILED: 'Ta session iCloud a expiré. Reconnecte-toi.',
  QUOTA_EXCEEDED: 'Ton stockage iCloud est plein.',
  NETWORK_ERROR: 'iCloud est injoignable. Vérifie ta connexion.',
  THROTTLED: 'iCloud est surchargé, réessaie dans un instant.',
  TRY_AGAIN_LATER: 'iCloud est surchargé, réessaie dans un instant.',
};

function cloudError(e) {
  const code = e?.ckErrorCode || e?.serverErrorCode || null;
  // The record types must exist in the container's schema (CloudKit Console):
  // the website cannot create them.
  const missingSchema = /record_?type/i.test(e?.reason || '');
  const message = missingSchema
    ? 'La base iCloud n’est pas prête : le type « Vinyl » manque dans le schéma CloudKit.'
    : MESSAGES[code] || e?.reason || e?.message || 'Erreur iCloud';
  const err = new Error(message);
  err.ckErrorCode = code;
  return err;
}

async function run(promise) {
  let response;
  try {
    response = await promise;
  } catch (e) {
    throw cloudError(e);
  }
  if (response?.hasErrors) throw cloudError(response.errors[0]);
  return response;
}

async function database() {
  const container = await getContainer();
  return container.privateCloudDatabase;
}

async function ensureZone() {
  if (state.zoneReady) return;
  const db = await database();
  const fetched = await db.fetchRecordZones([ZONE_ID]).catch((e) => ({ hasErrors: true, errors: [e] }));
  if (fetched?.hasErrors) {
    await run(db.saveRecordZones([ZONE_ID]));
  }
  state.zoneReady = true;
}

// ── Sync ─────────────────────────────────────────────────────────────────────

async function pullChanges() {
  const db = await database();
  let more = true;
  while (more) {
    let response;
    try {
      response = await run(db.fetchRecordZoneChanges({
        zoneID: ZONE_ID,
        syncToken: state.syncToken || undefined,
      }));
    } catch (err) {
      if (err.ckErrorCode === 'ZONE_NOT_FOUND') {
        // First use of iCloud for this account: nothing to pull yet
        state.records = new Map();
        state.syncToken = null;
        state.zoneReady = false;
        return;
      }
      if (err.ckErrorCode === 'CHANGE_TOKEN_EXPIRED' && state.syncToken) {
        state.syncToken = null;
        state.records = new Map();
        continue;
      }
      throw err;
    }
    const zone = response.zones?.[0] || {};
    for (const record of zone.records || []) {
      if (record.deleted) state.records.delete(record.recordName);
      else if (record.recordType === RECORD_TYPE) state.records.set(record.recordName, fromRecord(record));
    }
    state.syncToken = zone.syncToken || state.syncToken;
    state.zoneReady = true;
    more = Boolean(zone.moreComing);
  }
  saveCache();
}

/** Pull the latest changes from iCloud (other devices included). */
export async function sync({ force = false } = {}) {
  if (!force && Date.now() - state.lastSync < SYNC_MIN_INTERVAL_MS) return;
  if (!state.syncing) {
    state.syncing = pullChanges()
      .then(() => {
        state.lastSync = Date.now();
      })
      .finally(() => {
        state.syncing = null;
      });
  }
  await state.syncing;
}

// ── Queries ──────────────────────────────────────────────────────────────────

function sortVinyls(list) {
  return list.sort((a, b) => {
    const byArtist = (a.artist || '').localeCompare(b.artist || '', 'fr', { sensitivity: 'base' });
    if (byArtist) return byArtist;
    return (a.year ?? 99999) - (b.year ?? 99999);
  });
}

export function allVinyls() {
  return [...state.records.values()];
}

/** Same shape as GET /api/collection. Falls back to the local cache offline. */
export async function getCollection(search = '') {
  let offline = false;
  try {
    await sync();
  } catch (err) {
    if (!state.records.size || err.ckErrorCode?.startsWith('AUTHENTICATION')) throw err;
    offline = true;
  }
  const term = search.trim().toLowerCase();
  const list = allVinyls().filter((v) => !term
    || (v.artist || '').toLowerCase().includes(term)
    || (v.title || '').toLowerCase().includes(term));
  const vinyls = sortVinyls(list);
  return { vinyls, total: vinyls.length, storage: 'icloud', offline };
}

export function ownedSets() {
  const discogsIds = new Set();
  const masterIds = new Set();
  const barcodes = new Set();
  for (const v of state.records.values()) {
    if (v.discogs_id) discogsIds.add(String(v.discogs_id));
    if (v.master_id) masterIds.add(String(v.master_id));
    if (v.barcode) barcodes.add(String(v.barcode));
  }
  return { discogsIds, masterIds, barcodes };
}

export function findByBarcode(barcode) {
  return allVinyls().find((v) => v.barcode && String(v.barcode) === String(barcode)) || null;
}

export function findByDiscogsId(discogsId) {
  return allVinyls().find((v) => v.discogs_id && String(v.discogs_id) === String(discogsId)) || null;
}

function findDuplicate(vinyl) {
  return allVinyls().find((v) =>
    (vinyl.barcode && v.barcode === String(vinyl.barcode))
    || (vinyl.discogs_id && v.discogs_id === String(vinyl.discogs_id))
    || (vinyl.master_id && v.master_id === String(vinyl.master_id))) || null;
}

// ── Mutations ────────────────────────────────────────────────────────────────

/** Add a vinyl. Rejects with status 409 if it is already in the collection. */
export async function addVinyl(data) {
  if (!data?.title || !data?.artist) throw new Error('title and artist are required');
  await sync().catch(() => {});
  const dup = findDuplicate(data);
  if (dup) {
    const err = new Error('Ce vinyle est déjà dans ta collection');
    err.status = 409;
    err.vinyl = dup;
    throw err;
  }
  await ensureZone();
  const db = await database();
  const record = {
    recordType: RECORD_TYPE,
    recordName: recordNameFor(data),
    zoneID: ZONE_ID,
    fields: toFields({ ...data, added_at: data.added_at || new Date().toISOString() }),
  };
  const response = await run(db.saveRecords([record], { zoneID: ZONE_ID }));
  const vinyl = fromRecord(response.records[0]);
  state.records.set(vinyl.id, vinyl);
  saveCache();
  return vinyl;
}

/** Set fields on an existing vinyl (e.g. master_id fetched after adding it). */
export async function updateVinyl(id, patch) {
  const current = state.records.get(id);
  if (!current) throw new Error('Vinyle introuvable');
  const db = await database();
  const record = {
    recordType: RECORD_TYPE,
    recordName: id,
    recordChangeTag: current.recordChangeTag,
    zoneID: ZONE_ID,
    fields: toFields({ ...current, ...patch }),
  };
  const response = await run(db.saveRecords([record], { zoneID: ZONE_ID }));
  const vinyl = fromRecord(response.records[0]);
  state.records.set(vinyl.id, vinyl);
  saveCache();
  return vinyl;
}

export async function removeVinyl(id) {
  const db = await database();
  await run(db.deleteRecords([{ recordName: id, zoneID: ZONE_ID }], { zoneID: ZONE_ID }));
  state.records.delete(id);
  saveCache();
  return { deleted: true, id };
}

export async function removeByDiscogsId(discogsId) {
  await sync().catch(() => {});
  const vinyl = findByDiscogsId(discogsId);
  if (!vinyl) {
    const err = new Error('Vinyl not found');
    err.status = 404;
    throw err;
  }
  await removeVinyl(vinyl.id);
  return { deleted: true, discogs_id: String(discogsId) };
}

/**
 * Import a list of vinyls (legacy export). Skips the ones already present.
 * @returns {Promise<{ imported: number, skipped: number, total: number }>}
 */
export async function importVinyls(vinyls, onProgress = () => {}) {
  await sync({ force: true });
  await ensureZone();
  const db = await database();

  const toAdd = [];
  let skipped = 0;
  const seenNames = new Set(state.records.keys());
  for (const v of vinyls) {
    if (!v?.title || !v?.artist || findDuplicate(v)) {
      skipped++;
      continue;
    }
    const recordName = v.discogs_id
      ? recordNameFor(v)
      : `legacy-${v.legacy_id ?? recordNameFor(v).slice(6)}`;
    if (seenNames.has(recordName)) {
      skipped++;
      continue;
    }
    seenNames.add(recordName);
    toAdd.push({ recordType: RECORD_TYPE, recordName, zoneID: ZONE_ID, fields: toFields(v) });
  }

  let imported = 0;
  onProgress({ imported, skipped, total: vinyls.length });
  for (let i = 0; i < toAdd.length; i += BATCH_SIZE) {
    const batch = toAdd.slice(i, i + BATCH_SIZE);
    let response;
    try {
      response = await db.saveRecords(batch, { zoneID: ZONE_ID, atomic: false });
    } catch (e) {
      saveCache();
      throw cloudError(e);
    }
    for (const record of response.records || []) {
      const vinyl = fromRecord(record);
      state.records.set(vinyl.id, vinyl);
      imported++;
    }
    // A record that already exists is a duplicate: skip it. Any other
    // failure means nothing reached iCloud for that record: stop and say so.
    const errors = response.errors || [];
    const failures = errors.filter((e) => (e.ckErrorCode || e.serverErrorCode) !== 'CONFLICT');
    skipped += errors.length - failures.length;
    onProgress({ imported, skipped, total: vinyls.length });
    if (failures.length) {
      saveCache();
      throw cloudError(failures[0]);
    }
  }
  saveCache();
  return { imported, skipped, total: vinyls.length };
}
