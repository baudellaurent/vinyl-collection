/**
 * Collections other people share with this Apple account (read-only on the
 * web). The iPhone app shares its whole "Collection" zone; on this side the
 * zone shows up in the iCloud shared database, owned by the person sharing.
 * Vinyls and the wishlist are read straight from there: nothing is copied,
 * nothing goes through our server.
 */
import { getContainer } from './cloudkit';
import { fromRecord, RECORD_TYPE, ZONE_ID } from './cloudStore';

export const WISH_RECORD_TYPE = 'Wish';
export const UNNAMED_OWNER = 'Collection partagée';

let cache = null; // { collections, at }
const CACHE_MS = 60 * 1000;

/** A wishlist record, in the same shape as a vinyl so the grid can show it. */
export function fromWishRecord(record) {
  const f = record.fields || {};
  return {
    id: record.recordName,
    title: f.title?.value ?? null,
    artist: f.artist?.value ?? null,
    year: f.year?.value ?? null,
    genre: f.genre?.value ?? null,
    cover_url: f.coverURL?.value ?? null,
    discogs_id: f.discogsID?.value ?? null,
    master_id: f.masterID?.value ?? null,
    added_at: f.addedAt?.value ? new Date(f.addedAt.value).toISOString() : null,
  };
}

function personName(identity) {
  const n = identity?.nameComponents;
  const name = [n?.givenName, n?.familyName].filter(Boolean).join(' ').trim();
  return name || null;
}

/** Name of whoever shares the zone, from its share record when iCloud gives it. */
export function ownerNameOf(records) {
  const share = records.find((r) => r.recordType === 'cloudkit.share');
  return personName(share?.owner?.userIdentity) || UNNAMED_OWNER;
}

const byArtist = (a, b) =>
  (a.artist || '').localeCompare(b.artist || '', 'fr', { sensitivity: 'base' })
  || (a.year ?? 99999) - (b.year ?? 99999);

/** Turn the records of one shared zone into a collection. */
export function collectionFromRecords(ownerRecordName, records) {
  const vinyls = [];
  const wishes = [];
  for (const record of records) {
    if (record.deleted) continue;
    if (record.recordType === RECORD_TYPE) vinyls.push(fromRecord(record));
    else if (record.recordType === WISH_RECORD_TYPE) wishes.push(fromWishRecord(record));
  }
  return {
    id: ownerRecordName,
    ownerName: ownerNameOf(records),
    vinyls: vinyls.sort(byArtist),
    wishes: wishes.sort((a, b) => String(b.added_at || '').localeCompare(String(a.added_at || ''))),
  };
}

function failure(e) {
  const err = new Error(e?.reason || e?.message || 'iCloud est injoignable.');
  err.ckErrorCode = e?.ckErrorCode || e?.serverErrorCode || null;
  return err;
}

async function check(promise) {
  let response;
  try {
    response = await promise;
  } catch (e) {
    throw failure(e);
  }
  if (response?.hasErrors) throw failure(response.errors[0]);
  return response;
}

async function readZone(db, zoneID) {
  const records = [];
  let syncToken;
  let more = true;
  while (more) {
    const response = await check(db.fetchRecordZoneChanges({ zoneID, syncToken }));
    const zone = response.zones?.[0] || {};
    records.push(...(zone.records || []));
    syncToken = zone.syncToken;
    more = Boolean(zone.moreComing) && Boolean(syncToken);
  }
  return records;
}

/** Every collection shared with the signed-in user, owner name first. */
export async function getSharedCollections({ force = false } = {}) {
  if (!force && cache && Date.now() - cache.at < CACHE_MS) return cache.collections;
  const container = await getContainer();
  const db = container.sharedCloudDatabase;
  const { zones = [] } = await check(db.fetchAllRecordZones());
  const collections = [];
  for (const zone of zones) {
    const zoneID = zone.zoneID || zone;
    if (zoneID.zoneName !== ZONE_ID.zoneName) continue;
    const records = await readZone(db, zoneID);
    collections.push(collectionFromRecords(zoneID.ownerRecordName, records));
  }
  collections.sort((a, b) => a.ownerName.localeCompare(b.ownerName, 'fr', { sensitivity: 'base' }));
  cache = { collections, at: Date.now() };
  return collections;
}

/** Forget what was read (logout). */
export function resetSharedCollections() {
  cache = null;
}
