import { listenURL, listenService } from './listen';

test('builds a Spotify album search without the "Artist - " prefix', () => {
  expect(listenURL('spotify', 'Pink Floyd', 'Pink Floyd - The Wall'))
    .toBe('https://open.spotify.com/search/album%3AThe%20Wall%20artist%3APink%20Floyd');
});

test('falls back to Spotify for an unknown service', () => {
  expect(listenService('nope').label).toBe('Spotify');
  expect(listenURL('deezer', 'Air', 'Moon Safari')).toBe('https://www.deezer.com/search/Air%20Moon%20Safari');
});
