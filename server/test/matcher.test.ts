import { test, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-test-'));
process.env.SKJOLD_DATA_DIR = dir;

const movieDetails = {
  id: 603, title: 'Matrix', original_title: 'The Matrix', release_date: '1999-03-30', overview: '', tagline: '',
  vote_average: 8.2, vote_count: 25000, runtime: 136, status: 'Released', imdb_id: 'tt0133093',
  genres: [{ id: 28, name: 'Action' }, { id: 878, name: 'Science Fiction' }],
  production_companies: [{ name: 'Warner Bros.' }], poster_path: '/poster.jpg', backdrop_path: '/bd.jpg',
  credits: {
    cast: [{ id: 6384, name: 'Keanu Reeves', character: 'Neo', profile_path: '/keanu.jpg' }],
    crew: [{ id: 9339, name: 'Lana Wachowski', job: 'Director', profile_path: null }],
  },
  release_dates: { results: [{ iso_3166_1: 'NO', release_dates: [{ certification: '15' }] }] },
  images: { logos: [{ file_path: '/logo-en.png', iso_639_1: 'en', vote_average: 5 }], backdrops: [{ file_path: '/textless.jpg', iso_639_1: null, vote_average: 6 }] },
  videos: { results: [{ site: 'YouTube', type: 'Trailer', official: true, key: 'abc' }] },
  recommendations: { results: [{ id: 604 }] },
  translations: { translations: [{ iso_639_1: 'en', data: { overview: 'A hacker learns the truth.', tagline: 'Welcome to the Real World.' } }] },
};

const tvDetails = {
  id: 1399, name: 'Game of Thrones', original_name: 'Game of Thrones', first_air_date: '2011-04-17', overview: 'Ni familier...',
  vote_average: 8.4, vote_count: 20000, status: 'Ended', genres: [{ name: 'Drama' }], networks: [{ name: 'HBO' }],
  poster_path: '/got.jpg', backdrop_path: '/gotbd.jpg', external_ids: { imdb_id: 'tt0944947', tvdb_id: 121361 },
  aggregate_credits: { cast: [{ id: 22970, name: 'Peter Dinklage', roles: [{ character: 'Tyrion Lannister' }], profile_path: '/p.jpg' }] },
  created_by: [{ id: 9813, name: 'David Benioff' }],
  content_ratings: { results: [{ iso_3166_1: 'US', rating: 'TV-MA' }] },
  images: { logos: [], backdrops: [] }, videos: { results: [] }, recommendations: { results: [] }, translations: { translations: [] },
};
const seasonDetails = {
  id: 3624, name: 'Sesong 1', air_date: '2011-04-17', overview: '', poster_path: '/s1.jpg', vote_average: 8,
  episodes: [
    { episode_number: 1, name: 'Vinteren kommer', overview: 'Ep 1', air_date: '2011-04-17', still_path: '/e1.jpg', vote_average: 8, vote_count: 100, id: 63056 },
    { episode_number: 2, name: 'Kongeveien', overview: 'Ep 2', air_date: '2011-04-24', still_path: '/e2.jpg', vote_average: 8, vote_count: 100, id: 63057 },
  ],
};

// Episode ratings come from TMDB season details (`vote_average`, only with votes)
const ratedSeason = {
  id: 4000, name: 'Sesong 1', air_date: '2026-11-20', overview: '', poster_path: null, vote_average: 7.85,
  episodes: [
    {
      episode_number: 1, name: 'Første', overview: 'Ep 1', air_date: '2026-11-20', still_path: null, vote_average: 7.345, vote_count: 12, id: 7001, runtime: 52,
      guest_stars: [{ id: 5001, name: 'Gjestestjerne', character: 'Naboen', profile_path: null }],
      crew: [{ id: 5002, name: 'Episoderegissør', job: 'Director', profile_path: null }, { id: 5003, name: 'Manusforfatter', job: 'Writer', profile_path: null }],
    },
    { episode_number: 2, name: 'Andre', overview: 'Ep 2', air_date: '2026-11-27', still_path: null, vote_average: 6.5, vote_count: 0, id: 7002 },
  ],
};

const calls: string[] = [];
before(() => {
  (globalThis as any).fetch = async (input: any) => {
    const url = new URL(String(input));
    calls.push(url.pathname);
    const body = (() => {
      switch (true) {
        case url.pathname === '/3/search/movie':
          return { results: [{ id: 999, title: 'Matrix Resurrections', release_date: '2021-12-16', vote_count: 5000 }, { id: 603, title: 'Matrix', original_title: 'The Matrix', release_date: '1999-03-30', vote_count: 25000 }] };
        case url.pathname === '/3/movie/603':
          return movieDetails;
        case url.pathname === '/3/movie/604':
          return { ...movieDetails, id: 604, title: 'Matrix Reloaded', original_title: 'The Matrix Reloaded', release_date: '2003-05-15' };
        case url.pathname === '/3/search/tv':
          return { results: [{ id: 1399, name: 'Game of Thrones', first_air_date: '2011-04-17', vote_count: 20000 }] };
        case url.pathname === '/3/tv/1399':
          return tvDetails;
        case url.pathname === '/3/tv/1399/season/1':
          return seasonDetails;
        case url.pathname === '/3/tv/1400':
          return { ...tvDetails, id: 1400, name: 'Ratet serie', original_name: 'Ratet serie' };
        case url.pathname === '/3/tv/1400/season/1':
          return ratedSeason;
        default:
          return null;
      }
    })();
    return new Response(body ? JSON.stringify(body) : '{}', { status: body ? 200 : 404, headers: { 'content-type': 'application/json' } });
  };
});

test('movie matching, metadata, credits and fix-match', async () => {
  const { run, get } = await import('../src/db.js');
  const { updateSettings } = await import('../src/settings.js');
  const { refreshMovie, identifyItem } = await import('../src/metadata/matcher.js');
  const { detail } = await import('../src/items.js');
  updateSettings({ tmdbApiKey: 'test-key', metadataLanguage: 'nb-NO' });
  run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('lib', 'Filmer', 'movies', '[]', 'x')");
  run("INSERT INTO users (id, username, password_hash, created_at) VALUES ('u', 'a', 'x', 'x')");
  run("INSERT INTO items (id, library_id, type, title, year, added_at, updated_at) VALUES ('m1', 'lib', 'movie', 'The Matrix', 1999, 'x', 'x')");
  await refreshMovie(get<any>("SELECT * FROM items WHERE id = 'm1'"));
  const d = detail(get<any>("SELECT * FROM items WHERE id = 'm1'"), 'u');
  assert.equal(d.title, 'Matrix');
  assert.equal(d.originalTitle, 'The Matrix');
  assert.equal(d.externalIds.tmdb, 603); // ranked above the 2021 film thanks to the year
  assert.equal(d.overview, 'A hacker learns the truth.'); // English fallback
  assert.equal(d.officialRating, '15');
  assert.deepEqual(d.genres, ['Action', 'Science Fiction']);
  assert.equal(d.cast[0]!.name, 'Keanu Reeves');
  assert.equal(d.cast[0]!.role, 'Neo');
  assert.equal(d.crew[0]!.role, 'Regi');
  assert.equal(d.trailerUrl, 'https://www.youtube.com/watch?v=abc');
  assert.ok(d.logoUrl);
  assert.equal(get<any>("SELECT backdrop FROM items WHERE id = 'm1'").backdrop, 'tmdb:/textless.jpg');

  // Wrong match → user corrects it
  await identifyItem('m1', 604);
  const d2 = detail(get<any>("SELECT * FROM items WHERE id = 'm1'"), 'u');
  assert.equal(d2.title, 'Matrix Reloaded');
  assert.equal(d2.year, 2003);
});

test('locked fields survive refresh', async () => {
  const { run, get } = await import('../src/db.js');
  const { refreshMovie } = await import('../src/metadata/matcher.js');
  run(`UPDATE items SET title = 'Min tittel', locked_fields = '["title"]' WHERE id = 'm1'`);
  await refreshMovie(get<any>("SELECT * FROM items WHERE id = 'm1'"));
  assert.equal(get<any>("SELECT title FROM items WHERE id = 'm1'").title, 'Min tittel');
});

test('show, season and episode metadata', async () => {
  const { run, get } = await import('../src/db.js');
  const { refreshShow } = await import('../src/metadata/matcher.js');
  run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('lib2', 'Serier', 'shows', '[]', 'x')");
  run("INSERT INTO items (id, library_id, type, title, year, added_at, updated_at) VALUES ('s', 'lib2', 'show', 'Game of Thrones', null, 'x', 'x')");
  run("INSERT INTO items (id, library_id, type, parent_id, show_id, title, season_number, added_at, updated_at) VALUES ('s1', 'lib2', 'season', 's', 's', 'Sesong 1', 1, 'x', 'x')");
  run("INSERT INTO items (id, library_id, type, parent_id, show_id, season_id, title, season_number, episode_number, episode_end, added_at, updated_at) VALUES ('e1', 'lib2', 'episode', 's1', 's', 's1', 'Episode 1', 1, 1, 2, 'x', 'x')");
  await refreshShow(get<any>("SELECT * FROM items WHERE id = 's'"));
  const show = get<any>("SELECT * FROM items WHERE id = 's'");
  assert.equal(show.tmdb_id, 1399);
  assert.equal(show.official_rating, 'TV-MA');
  assert.equal(show.tvdb_id, 121361);
  const ep = get<any>("SELECT * FROM items WHERE id = 'e1'");
  assert.equal(ep.title, 'Vinteren kommer / Kongeveien'); // multi-episode file
  assert.equal(ep.thumb, 'tmdb:/e1.jpg');
  assert.equal(get<any>("SELECT poster FROM items WHERE id = 's1'").poster, 'tmdb:/s1.jpg');
});

test('tmdbRating: one decimal, null without votes', async () => {
  const { tmdbRating } = await import('../src/metadata/tmdb.js');
  assert.equal(tmdbRating(7.345, 12), 7.3);
  assert.equal(tmdbRating(8, 100), 8);
  assert.equal(tmdbRating(6.5, 0), null);
  assert.equal(tmdbRating(0, 10), null);
  assert.equal(tmdbRating(7.85), 7.9); // season details have no vote_count
  assert.equal(tmdbRating(undefined), null);
});

test('builtin engine: episode ratings from TMDB season details, in list summaries and detail with guest stars', async () => {
  const { run, get } = await import('../src/db.js');
  const { refreshShow } = await import('../src/metadata/matcher.js');
  const { summary, detail } = await import('../src/items.js');
  run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('lib3', 'Serier 2', 'shows', '[]', 'x')");
  run("INSERT INTO items (id, library_id, type, title, tmdb_id, added_at, updated_at) VALUES ('rs', 'lib3', 'show', 'Ratet serie', 1400, 'x', 'x')");
  run("INSERT INTO items (id, library_id, type, parent_id, show_id, title, season_number, added_at, updated_at) VALUES ('rs1', 'lib3', 'season', 'rs', 'rs', 'Sesong 1', 1, 'x', 'x')");
  for (const n of [1, 2]) {
    run(
      "INSERT INTO items (id, library_id, type, parent_id, show_id, season_id, title, season_number, episode_number, added_at, updated_at) VALUES (?, 'lib3', 'episode', 'rs1', 'rs', 'rs1', ?, 1, ?, 'x', 'x')",
      `re${n}`, `Episode ${n}`, n,
    );
  }
  await refreshShow(get<any>("SELECT * FROM items WHERE id = 'rs'"));
  const e1 = get<any>("SELECT * FROM items WHERE id = 're1'");
  const e2 = get<any>("SELECT * FROM items WHERE id = 're2'");
  assert.equal(e1.rating, 7.3);
  assert.equal(e2.rating, null); // no votes → no rating
  assert.equal(get<any>("SELECT rating FROM items WHERE id = 'rs1'").rating, 7.9);
  assert.equal(e1.runtime, 52 * 60);

  // List summary (season episode lists, «Neste episode») carries the rating
  const s = summary(e1, 'nobody');
  assert.equal(s.rating, 7.3);
  assert.equal(s.runtime, 3120);
  assert.equal(s.premiereDate, '2026-11-20');

  // Detail: show cast first, then the episode's guest stars; own crew + the show's creators
  const d = detail(e1, 'nobody');
  assert.equal(d.rating, 7.3);
  assert.deepEqual(d.cast.map((c) => c.name), ['Peter Dinklage', 'Gjestestjerne']);
  assert.equal(d.cast[0]!.guest, undefined);
  assert.equal(d.cast[1]!.guest, true);
  assert.equal(d.cast[1]!.role, 'Naboen');
  assert.deepEqual(d.crew.map((c) => `${c.role}:${c.name}`), ['Regi:Episoderegissør', 'Manus:Manusforfatter', 'Skaper:David Benioff']);
  assert.deepEqual(d.studios, ['HBO']);
});
