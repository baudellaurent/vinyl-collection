import { listenURL, listenService } from './listen';

test('builds a Spotify search link without the "Artist - " prefix', () => {
  expect(listenURL('spotify', 'Pink Floyd', 'Pink Floyd - The Wall'))
    .toBe('https://open.spotify.com/search/Pink%20Floyd%20The%20Wall');
});

test('falls back to Spotify for an unknown service', () => {
  expect(listenService('nope').label).toBe('Spotify');
  expect(listenURL('deezer', 'Air', 'Moon Safari')).toBe('https://www.deezer.com/search/Air%20Moon%20Safari');
});
