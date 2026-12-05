/**
 * Discogs import helpers: the CSV file Discogs exports (Collection → Export)
 * and the shape of the items returned by GET /api/import/discogs/:username.
 * Both become vinyls in the UI's snake_case shape, ready for importVinyls().
 */

/** RFC 4180 CSV: quoted fields, doubled quotes, line breaks inside quotes. */
export function parseCSV(text) {
  const rows = [];
  let row = [];
  let field = '';
  let inQuotes = false;
  const src = String(text || '').replace(/^﻿/, '');
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (inQuotes) {
      if (c === '"') {
        if (src[i + 1] === '"') {
          field += '"';
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field += c;
      }
      continue;
    }
    if (c === '"') inQuotes = true;
    else if (c === ',') {
      row.push(field);
      field = '';
    } else if (c === '\n') {
      row.push(field);
      field = '';
      if (row.length > 1 || row[0] !== '') rows.push(row);
      row = [];
    } else if (c !== '\r') field += c;
  }
  row.push(field);
  if (row.length > 1 || row[0] !== '') rows.push(row);
  return rows;
}

/** Discogs format descriptions: "2xLP, Album, RE", '12", 33 ⅓ RPM', "CD, Album"… */
export function isVinylFormat(format) {
  if (!format) return true;
  return /(LP|Vinyl|12"|10"|7"|Flexi|Lathe|Acetate|\b(33|45|78) RPM)/i.test(format);
}

/** "Nirvana (2)" → "Nirvana" (Discogs numbers artists who share a name). */
export function cleanArtist(name) {
  return String(name || '').replace(/\s*\(\d+\)$/, '').replace(/\*$/, '').trim();
}

function parseDate(raw) {
  if (!raw) return null;
  const iso = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(raw) ? `${raw.replace(' ', 'T')}Z` : raw;
  const date = new Date(iso);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}

/**
 * Vinyls from a Discogs collection CSV export.
 * @returns {{ vinyls: Object[], notVinyl: number }}
 */
export function vinylsFromCSV(text, { vinylOnly = true } = {}) {
  const rows = parseCSV(text);
  const header = (rows[0] || []).map((h) => h.trim().toLowerCase());
  const col = (name) => header.indexOf(name);
  const idCol = col('release_id');
  const artistCol = col('artist');
  const titleCol = col('title');
  if (idCol < 0 || artistCol < 0 || titleCol < 0) {
    throw new Error('Ce fichier ne ressemble pas à un export de collection Discogs (colonnes release_id, Artist, Title).');
  }
  const formatCol = col('format');
  const releasedCol = col('released');
  const addedCol = col('date added');
  const notesCol = col('collection notes');
  const mediaCol = col('collection media condition');
  const sleeveCol = col('collection sleeve condition');

  const vinyls = [];
  let notVinyl = 0;
  for (const row of rows.slice(1)) {
    const value = (i) => (i >= 0 && i < row.length ? row[i].trim() : '') || null;
    const releaseId = value(idCol);
    const artist = value(artistCol);
    const title = value(titleCol);
    if (!releaseId || !/^\d+$/.test(releaseId) || !artist || !title) continue;
    if (vinylOnly && !isVinylFormat(value(formatCol))) {
      notVinyl++;
      continue;
    }
    const year = parseInt(String(value(releasedCol) || '').slice(0, 4), 10);
    const notes = [
      value(mediaCol) && `Disque : ${value(mediaCol)}`,
      value(sleeveCol) && `Pochette : ${value(sleeveCol)}`,
      value(notesCol),
    ].filter(Boolean).join(' · ');
    vinyls.push({
      discogs_id: releaseId,
      title,
      artist: cleanArtist(artist),
      year: year > 0 ? year : null,
      notes: notes || null,
      added_at: parseDate(value(addedCol)) || new Date().toISOString(),
    });
  }
  if (!vinyls.length && !notVinyl) throw new Error('Aucun disque trouvé dans ce fichier.');
  return { vinyls, notVinyl };
}

/** A vinyl from one item of GET /api/import/discogs/:username. */
export function vinylFromImportItem(item) {
  return {
    discogs_id: item.id,
    master_id: item.master_id || null,
    title: item.title,
    artist: item.artist,
    year: item.year || null,
    genre: item.genre || null,
    cover_url: item.cover_url || null,
    notes: item.notes || null,
    added_at: item.added_at ? new Date(item.added_at).toISOString() : new Date().toISOString(),
  };
}
