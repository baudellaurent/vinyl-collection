import { albumTitle } from './cloudStore';

/**
 * Streaming services the "Écouter" link opens. On a phone, these web links
 * open the service's app when it is installed.
 */
export const LISTEN_SERVICES = [
  // Field filters so the album comes first, not the artist
  { value: 'spotify', label: 'Spotify', url: (t, artist, title) => `https://open.spotify.com/search/${encodeURIComponent(spotifyTerm(artist, title) || t)}` },
  { value: 'appleMusic', label: 'Apple Music', url: (t) => `https://music.apple.com/search?term=${encodeURIComponent(t)}` },
  { value: 'deezer', label: 'Deezer', url: (t) => `https://www.deezer.com/search/${encodeURIComponent(t)}` },
  { value: 'youtubeMusic', label: 'YouTube Music', url: (t) => `https://music.youtube.com/search?q=${encodeURIComponent(t)}` },
  { value: 'amazonMusic', label: 'Amazon Music', url: (t) => `https://music.amazon.fr/search/${encodeURIComponent(t)}` },
  { value: 'tidal', label: 'Tidal', url: (t) => `https://listen.tidal.com/search?q=${encodeURIComponent(t)}` },
  { value: 'qobuz', label: 'Qobuz', url: (t) => `https://play.qobuz.com/search?q=${encodeURIComponent(t)}` },
];

function spotifyTerm(artist, title) {
  if (!title) return '';
  return artist ? `album:${title} artist:${artist}` : `album:${title}`;
}

export function listenService(value) {
  return LISTEN_SERVICES.find((s) => s.value === value) || LISTEN_SERVICES[0];
}

/** Search link for an album on the chosen service. */
export function listenURL(value, artist, title) {
  const cleanTitle = albumTitle(title || '', artist || '');
  const term = [artist, cleanTitle].filter(Boolean).join(' ');
  return listenService(value).url(term, artist || '', cleanTitle);
}
