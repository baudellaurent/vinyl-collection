import { parseCSV, vinylsFromCSV, isVinylFormat, cleanArtist, vinylFromImportItem } from './discogsImport';

const CSV = '﻿Catalog#,Artist,Title,Label,Format,Rating,Released,release_id,CollectionFolder,Date Added,Collection Media Condition,Collection Sleeve Condition,Collection Notes\r\n'
  + 'SHVL 804,Pink Floyd,The Dark Side Of The Moon,Harvest,"LP, Album",,1973-03-01,1873013,Uncategorized,2021-03-15 10:22:33,Very Good Plus (VG+),Very Good (VG),"Gatefold, ""poster"" included"\r\n'
  + 'X1,Nirvana (2),Nevermind,DGC,"CD, Album",,1991,367084,Uncategorized,2020-01-01 00:00:00,,,\r\n'
  + '"7"" single",Someone,"Multi\nline",Lbl,"7"", 45 RPM",,,999,Uncategorized,,,,\r\n';

test('parseCSV handles quotes, doubled quotes and line breaks', () => {
  const rows = parseCSV('a,"b,c","d ""e"""\n"x\ny",z\n');
  expect(rows).toEqual([['a', 'b,c', 'd "e"'], ['x\ny', 'z']]);
});

test('vinylsFromCSV maps a Discogs export and skips non-vinyl', () => {
  const { vinyls, notVinyl } = vinylsFromCSV(CSV);
  expect(notVinyl).toBe(1);
  expect(vinyls).toHaveLength(2);
  expect(vinyls[0]).toMatchObject({
    discogs_id: '1873013',
    artist: 'Pink Floyd',
    year: 1973,
    added_at: '2021-03-15T10:22:33.000Z',
    notes: 'Disque : Very Good Plus (VG+) · Pochette : Very Good (VG) · Gatefold, "poster" included',
  });
  expect(vinyls[1]).toMatchObject({ discogs_id: '999', title: 'Multi\nline', year: null });
});

test('vinylsFromCSV keeps everything when vinylOnly is off', () => {
  const { vinyls } = vinylsFromCSV(CSV, { vinylOnly: false });
  expect(vinyls.map((v) => v.artist)).toContain('Nirvana');
});

test('vinylsFromCSV rejects other files', () => {
  expect(() => vinylsFromCSV('name,price\nfoo,1\n')).toThrow(/export de collection Discogs/);
});

test('format and artist helpers', () => {
  expect(isVinylFormat('2xLP, Album, RE')).toBe(true);
  expect(isVinylFormat('12", 33 ⅓ RPM')).toBe(true);
  expect(isVinylFormat('CD, EP')).toBe(false);
  expect(isVinylFormat('Cass, Album')).toBe(false);
  expect(cleanArtist('Nirvana (2)')).toBe('Nirvana');
  expect(cleanArtist('Prince*')).toBe('Prince');
});

test('vinylFromImportItem', () => {
  expect(vinylFromImportItem({ id: '5', title: 'T', artist: 'A', year: 1980, added_at: '2020-01-01T00:00:00-08:00' }))
    .toMatchObject({ discogs_id: '5', added_at: '2020-01-01T08:00:00.000Z', master_id: null });
});
