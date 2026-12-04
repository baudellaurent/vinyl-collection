// In-memory fake of the CloudKit JS private database, to test the store logic.
const mockDb = (() => {
  let zones = new Set();
  let records = new Map(); // recordName -> record
  let log = []; // change log: { recordName, deleted }
  let tag = 0;
  return {
    reset() {
      zones = new Set();
      records = new Map();
      log = [];
      tag = 0;
    },
    calls: { save: 0 },
    async fetchRecordZones([zone]) {
      if (zones.has(zone.zoneName)) return { zones: [zone] };
      return { hasErrors: true, errors: [{ ckErrorCode: 'ZONE_NOT_FOUND' }] };
    },
    async saveRecordZones([zone]) {
      zones.add(zone.zoneName);
      return { zones: [zone] };
    },
    async fetchRecordZoneChanges({ zoneID, syncToken }) {
      if (!zones.has(zoneID.zoneName)) return { hasErrors: true, errors: [{ ckErrorCode: 'ZONE_NOT_FOUND' }] };
      const from = syncToken ? Number(syncToken) : 0;
      const changes = log.slice(from).map(({ recordName, deleted }) =>
        deleted ? { recordName, deleted: true } : records.get(recordName));
      return { zones: [{ zoneID, records: changes.filter(Boolean), syncToken: String(log.length), moreComing: false }] };
    },
    async saveRecords(batch) {
      this.calls.save++;
      if (this.missingType) {
        return { hasErrors: true, records: [], errors: batch.map((r) => ({ ckErrorCode: 'NOT_FOUND', reason: "could not find record_type with name 'Vinyl'", recordName: r.recordName })) };
      }
      const saved = [];
      const errors = [];
      for (const r of batch) {
        const existing = records.get(r.recordName);
        if (existing && existing.recordChangeTag !== r.recordChangeTag) {
          errors.push({ ckErrorCode: 'CONFLICT', recordName: r.recordName });
          continue;
        }
        const rec = { ...r, recordChangeTag: `t${++tag}` };
        records.set(r.recordName, rec);
        log.push({ recordName: r.recordName });
        saved.push(rec);
      }
      return errors.length && batch.length === 1
        ? { hasErrors: true, errors, records: saved }
        : { records: saved, errors };
    },
    async deleteRecords(list) {
      for (const { recordName } of list) {
        records.delete(recordName);
        log.push({ recordName, deleted: true });
      }
      return { records: list };
    },
    // Simulates another device (the iPhone app) writing to iCloud
    externalAdd(recordName, fields) {
      records.set(recordName, { recordName, recordType: 'Vinyl', fields, recordChangeTag: `t${++tag}` });
      log.push({ recordName });
    },
  };
})();

jest.mock('./cloudkit', () => ({
  getContainer: async () => ({ privateCloudDatabase: mockDb }),
}));

let store;
beforeEach(() => {
  jest.resetModules();
  localStorage.clear();
  mockDb.reset();
  store = require('./cloudStore');
  store.resetCloudStore();
});

const pink = { discogs_id: '123', title: 'The Wall', artist: 'Pink Floyd', year: 1979, genre: 'Rock', barcode: '0777' };

test('empty iCloud account: empty collection, no error', async () => {
  const data = await store.getCollection();
  expect(data).toMatchObject({ vinyls: [], total: 0, storage: 'icloud' });
});

test('add creates the zone and a deterministic record name', async () => {
  const v = await store.addVinyl(pink);
  expect(v.id).toBe('discogs-123');
  expect(v).toMatchObject({ title: 'The Wall', artist: 'Pink Floyd', year: 1979, barcode: '0777' });
  expect(v.added_at).toBeTruthy();
  const data = await store.getCollection();
  expect(data.total).toBe(1);
});

test('duplicates by discogs id, barcode or master are refused with 409', async () => {
  await store.addVinyl({ ...pink, master_id: 'm1' });
  await expect(store.addVinyl(pink)).rejects.toMatchObject({ status: 409 });
  await expect(store.addVinyl({ title: 'x', artist: 'y', barcode: '0777' })).rejects.toMatchObject({ status: 409 });
  await expect(store.addVinyl({ title: 'x', artist: 'y', discogs_id: '999', master_id: 'm1' })).rejects.toMatchObject({ status: 409 });
});

test('search filters and sorts by artist then year', async () => {
  await store.addVinyl({ title: 'B', artist: 'Zappa', year: 1970 });
  await store.addVinyl({ title: 'A2', artist: 'abba', year: 1976 });
  await store.addVinyl({ title: 'A1', artist: 'ABBA', year: 1974 });
  const all = await store.getCollection();
  expect(all.vinyls.map((v) => v.title)).toEqual(['A1', 'A2', 'B']);
  const filtered = await store.getCollection('zap');
  expect(filtered.vinyls.map((v) => v.title)).toEqual(['B']);
});

test('remove by discogs id and by record id', async () => {
  await store.addVinyl(pink);
  const other = await store.addVinyl({ title: 'Kind of Blue', artist: 'Miles Davis' });
  expect(other.id).toMatch(/^vinyl-/);
  await store.removeByDiscogsId('123');
  await store.removeVinyl(other.id);
  expect((await store.getCollection()).total).toBe(0);
  await expect(store.removeByDiscogsId('123')).rejects.toMatchObject({ status: 404 });
});

test('changes from another device are pulled on sync', async () => {
  await store.addVinyl(pink);
  mockDb.externalAdd('discogs-555', { title: { value: 'Blue' }, artist: { value: 'Joni Mitchell' }, discogsID: { value: '555' } });
  await store.sync({ force: true });
  const data = await store.getCollection();
  expect(data.vinyls.map((v) => v.artist)).toEqual(['Joni Mitchell', 'Pink Floyd']);
});

test('update keeps the change tag in step (master id filled later)', async () => {
  const v = await store.addVinyl(pink);
  const updated = await store.updateVinyl(v.id, { master_id: '777' });
  expect(updated.master_id).toBe('777');
  expect(store.ownedSets().masterIds.has('777')).toBe(true);
});

test('local cache survives a reload (offline start)', async () => {
  await store.addVinyl(pink);
  jest.resetModules();
  const reloaded = require('./cloudStore');
  expect(reloaded.allVinyls().map((v) => v.title)).toEqual(['The Wall']);
});

test('import skips vinyls already present and is safe to rerun', async () => {
  await store.addVinyl(pink);
  const legacy = [
    { legacy_id: 1, ...pink },
    { legacy_id: 2, discogs_id: '2', title: 'Blue Train', artist: 'John Coltrane', added_at: '2024-01-02T00:00:00.000Z' },
    { legacy_id: 3, title: 'Sans Discogs', artist: 'Inconnu' },
    { legacy_id: 4, title: '', artist: 'Invalide' },
  ];
  const progress = jest.fn();
  const first = await store.importVinyls(legacy, progress);
  expect(first).toEqual({ imported: 2, skipped: 2, total: 4 });
  expect(progress).toHaveBeenCalled();
  const coltrane = store.findByDiscogsId('2');
  expect(coltrane.added_at).toBe('2024-01-02T00:00:00.000Z');
  expect(store.allVinyls().some((v) => v.id === 'legacy-3')).toBe(true);

  const second = await store.importVinyls(legacy);
  expect(second).toEqual({ imported: 0, skipped: 4, total: 4 });
  expect((await store.getCollection()).total).toBe(3);
});

test('import reports iCloud failures instead of counting them as skipped', async () => {
  mockDb.missingType = true;
  try {
    await expect(store.importVinyls([{ legacy_id: 9, discogs_id: '9', title: 'Kind of Blue', artist: 'Miles Davis' }]))
      .rejects.toThrow(/schéma CloudKit/);
    expect(store.findByDiscogsId('9')).toBeFalsy();
  } finally {
    mockDb.missingType = false;
  }
});

test('album titles drop the Discogs "Artist - " prefix', async () => {
  expect(store.albumTitle('Cock Robin - Cock Robin', 'Cock Robin')).toBe('Cock Robin');
  expect(store.albumTitle('pink floyd - Animals', 'Pink Floyd')).toBe('Animals');
  expect(store.albumTitle('Animals', 'Pink Floyd')).toBe('Animals');
  expect(store.albumTitle('Pink Floyd - ', 'Pink Floyd')).toBe('Pink Floyd -');
  await store.addVinyl({ discogs_id: '77', title: 'Cat Stevens - Teaser And The Firecat', artist: 'Cat Stevens' });
  expect(store.findByDiscogsId('77').title).toBe('Teaser And The Firecat');
});

test('logout clears the local copy', async () => {
  await store.addVinyl(pink);
  store.resetCloudStore();
  expect(store.allVinyls()).toEqual([]);
  expect(localStorage.getItem('vinyl_ck_cache_v1')).toBeNull();
});
