import { collectionFromRecords, fromWishRecord, ownerNameOf, UNNAMED_OWNER } from './sharedCollections';

const vinyl = (name, artist, year) => ({
  recordName: name,
  recordType: 'Vinyl',
  fields: { title: { value: `Album ${name}` }, artist: { value: artist }, year: { value: year } },
});

test('builds a collection from a shared zone, vinyls sorted by artist', () => {
  const c = collectionFromRecords('_owner1', [
    vinyl('b', 'Pink Floyd', 1973),
    vinyl('a', 'ABBA', 1977),
    { recordName: 'gone', recordType: 'Vinyl', deleted: true },
    {
      recordName: 'w1',
      recordType: 'Wish',
      fields: { title: { value: 'Blue Train' }, artist: { value: 'John Coltrane' }, coverURL: { value: 'https://x/c.jpg' }, addedAt: { value: 0 } },
    },
    { recordName: 'cloudkit.zoneshare', recordType: 'cloudkit.share', owner: { userIdentity: { nameComponents: { givenName: 'Laurent', familyName: 'B.' } } } },
  ]);
  expect(c.id).toBe('_owner1');
  expect(c.ownerName).toBe('Laurent B.');
  expect(c.vinyls.map((v) => v.artist)).toEqual(['ABBA', 'Pink Floyd']);
  expect(c.wishes).toHaveLength(1);
  expect(c.wishes[0]).toMatchObject({ title: 'Blue Train', cover_url: 'https://x/c.jpg' });
});

test('falls back to a generic name when iCloud hides the owner', () => {
  expect(ownerNameOf([{ recordType: 'cloudkit.share', owner: { userIdentity: {} } }])).toBe(UNNAMED_OWNER);
  expect(ownerNameOf([])).toBe(UNNAMED_OWNER);
});

test('maps a wish record', () => {
  expect(fromWishRecord({ recordName: 'w', fields: { discogsID: { value: '42' } } })).toMatchObject({ id: 'w', discogs_id: '42', title: null });
});
