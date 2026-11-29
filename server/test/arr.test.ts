// Sonarr / Radarr (docs/ARR.md) against mock v3 servers (test/helpers/mockArr.ts), builtin engine.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { FastifyInstance } from 'fastify';
import { startMockRadarr, startMockSonarr, ymd, dayOffset, type MockRadarr, type MockSonarr } from './helpers/mockArr.js';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-arr-'));

let sonarr: MockSonarr;
let radarr: MockRadarr;
let app: FastifyInstance;
let adminToken = '';
let userToken = '';
let arrQueue: typeof import('../src/arr/queue.js');
const refreshed: string[][] = [];

const req = async (method: string, url: string, body?: unknown, token: string | null = adminToken) => {
  const res = await app.inject({ method: method as any, url, payload: body as any, headers: token ? { authorization: `Bearer ${token}` } : {} });
  let parsed: any = null;
  try {
    parsed = res.body ? JSON.parse(res.body) : null;
  } catch {
    parsed = null;
  }
  return { status: res.statusCode, body: parsed, raw: res.body, headers: res.headers };
};

before(async () => {
  sonarr = await startMockSonarr();
  radarr = await startMockRadarr();
  const db = await import('../src/db.js');
  const { createUser, issueToken, userFromToken, tokenFromRequest } = await import('../src/auth.js');
  const { HttpError } = await import('../src/util/misc.js');
  arrQueue = await import('../src/arr/queue.js');
  arrQueue.arrHooks.refreshLibrary = async (kinds) => {
    refreshed.push(kinds);
  };

  const adminId = createUser('admin', 'passord', true);
  const userId = createUser('ola', 'passord', false);
  adminToken = issueToken(adminId, 'Test', 'web');
  userToken = issueToken(userId, 'Test', 'web');

  // Library: Vinterhavn S1E1–3 + S2E1, movie Fjellet
  const t = '2026-01-01T00:00:00Z';
  db.run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('ls', 'Serier', 'shows', '[]', ?)", t);
  db.run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('lm', 'Filmer', 'movies', '[]', ?)", t);
  db.run("INSERT INTO items (id, library_id, type, title, tvdb_id, tmdb_id, official_rating, added_at, updated_at) VALUES ('show1', 'ls', 'show', 'Vinterhavn', 81189, 1396, 'TV-14', ?, ?)", t, t);
  for (const s of [1, 2]) db.run("INSERT INTO items (id, library_id, type, parent_id, show_id, title, season_number, added_at, updated_at) VALUES (?, 'ls', 'season', 'show1', 'show1', ?, ?, ?, ?)", `s${s}`, `Sesong ${s}`, s, t, t);
  const eps: [string, number, number, string][] = [['e11', 1, 1, ymd(-60)], ['e12', 1, 2, ymd(-53)], ['e13', 1, 3, ymd(-46)], ['e21', 2, 1, ymd(-1)]];
  for (const [id, s, e, date] of eps) {
    db.run(
      "INSERT INTO items (id, library_id, type, parent_id, show_id, season_id, title, season_number, episode_number, premiere_date, added_at, updated_at) VALUES (?, 'ls', 'episode', ?, 'show1', ?, ?, ?, ?, ?, ?, ?)",
      id, `s${s}`, `s${s}`, `Episode ${e}`, s, e, date, t, t,
    );
  }
  db.run("INSERT INTO items (id, library_id, type, title, tmdb_id, official_rating, added_at, updated_at) VALUES ('movie1', 'lm', 'movie', 'Fjellet', 603, '12', ?, ?)", t, t);

  const Fastify = (await import('fastify')).default;
  app = Fastify();
  app.decorateRequest('user', null as any);
  const { ARR_PUBLIC } = await import('../src/routes/arr.js');
  const PUBLIC = [/^\/api\/system\/info$/, ARR_PUBLIC];
  app.addHook('onRequest', async (r) => {
    const u = userFromToken(tokenFromRequest(r));
    if (u) r.user = u;
    else if (!PUBLIC.some((re) => re.test(r.url.split('?')[0]!))) throw new HttpError(401, 'Ikke innlogget');
  });
  app.setErrorHandler((err: any, _r, reply) => {
    reply.code(err instanceof HttpError ? err.statusCode : (err.statusCode ?? 500)).send({ error: err.message });
  });
  await app.register((await import('../src/arr/index.js')).default);
  await app.register((await import('../src/routes/auth.js')).default);
  await app.register((await import('../src/routes/admin.js')).default);
  await app.register((await import('../src/routes/calendar.js')).default);
  await app.register((await import('../src/routes/arr.js')).default);
  await app.ready();
});

after(async () => {
  arrQueue.watcher.stop();
  await app.close();
  await sonarr.close();
  await radarr.close();
});

test('test connection: version, quality profiles, root folders (+ language profiles for Sonarr v3); wrong key', async () => {
  const s = await req('POST', '/api/admin/arr/test', { kind: 'sonarr', url: `${sonarr.url}/`, apiKey: 'sonarr-key' });
  assert.equal(s.status, 200, s.raw);
  assert.equal(s.body.ok, true);
  assert.equal(s.body.version, '3.0.10.1567');
  assert.deepEqual(s.body.qualityProfiles, [{ id: 1, name: 'HD-1080p' }, { id: 4, name: 'Ultra-HD' }]);
  assert.deepEqual(s.body.rootFolders, [{ path: '/tv', freeSpace: 1_200_000_000_000 }]);
  assert.deepEqual(s.body.languageProfiles, [{ id: 1, name: 'English' }]);

  const r = await req('POST', '/api/admin/arr/test', { kind: 'radarr', url: radarr.url, apiKey: 'radarr-key' });
  assert.equal(r.body.ok, true);
  assert.equal(r.body.languageProfiles, undefined);
  assert.equal(r.body.rootFolders[0].path, '/movies');

  const bad = await req('POST', '/api/admin/arr/test', { kind: 'sonarr', url: sonarr.url, apiKey: 'feil' });
  assert.equal(bad.body.ok, false);
  assert.match(bad.body.error, /Sonarr avviste API-nøkkelen/);
  const wrongApp = await req('POST', '/api/admin/arr/test', { kind: 'radarr', url: sonarr.url, apiKey: 'sonarr-key' });
  assert.equal(wrongApp.body.ok, false);
  assert.match(wrongApp.body.error, /Sonarr, ikke Radarr/);
  const down = await req('POST', '/api/admin/arr/test', { kind: 'sonarr', url: 'http://127.0.0.1:9', apiKey: 'x' });
  assert.match(down.body.error, /Får ikke kontakt med Sonarr/);
  assert.equal((await req('POST', '/api/admin/arr/test', { kind: 'sonarr', url: sonarr.url, apiKey: 'sonarr-key' }, userToken)).status, 403);
});

test('settings: API keys are write-only (only sonarrHasKey / radarrHasKey), system/info gets arr', async () => {
  const info0 = await req('GET', '/api/system/info', undefined, null);
  assert.deepEqual(info0.body.arr, { sonarr: false, radarr: false, requests: false });
  assert.deepEqual(info0.body.profiles, { enabled: true });

  const p = await req('PATCH', '/api/settings', {
    sonarrUrl: `${sonarr.url}/api/v3`, sonarrApiKey: 'sonarr-key', radarrUrl: radarr.url, radarrApiKey: 'radarr-key',
    radarrQualityProfileId: '7', radarrRootFolder: '/movies', sonarrHasKey: false,
  });
  assert.equal(p.status, 200, p.raw);
  for (const r of [p, await req('GET', '/api/settings')]) {
    assert.equal(r.body.sonarrApiKey, undefined);
    assert.equal(r.body.radarrApiKey, undefined);
    assert.equal(r.body.sonarrHasKey, true);
    assert.equal(r.body.radarrHasKey, true);
    assert.equal(r.body.sonarrUrl, sonarr.url); // /api/v3 suffix stripped
    assert.equal(r.body.radarrQualityProfileId, 7);
    assert.ok(!r.raw.includes('sonarr-key') && !r.raw.includes('radarr-key'));
  }
  assert.equal((await req('PATCH', '/api/settings', { sonarrUrl: 'ftp://x' })).status, 400);
  assert.equal((await req('PATCH', '/api/settings', { radarrMinimumAvailability: 'snart' })).status, 400);
  const info = await req('GET', '/api/system/info', undefined, null);
  assert.deepEqual(info.body.arr, { sonarr: true, radarr: true, requests: true });
  // a test with an empty key uses the stored one
  const t = await req('POST', '/api/admin/arr/test', { kind: 'sonarr', url: sonarr.url, apiKey: '' });
  assert.equal(t.body.ok, true);
});

test('calendar: Sonarr + Radarr merged, linked to library items and not duplicated', async () => {
  const r = await req('GET', `/api/calendar?from=${ymd(-7)}&to=${ymd(7)}`);
  assert.equal(r.status, 200, r.raw);
  const items = r.body.days.flatMap((d: any) => d.items.map((i: any) => ({ ...i, day: d.date })));
  // library S2E1 appears once, enriched with the Sonarr fields
  const s2e1 = items.filter((i: any) => i.seasonNumber === 2 && i.episodeNumber === 1 && (i.showTitle === 'Vinterhavn'));
  assert.equal(s2e1.length, 1);
  assert.equal(s2e1[0].id, 'e21');
  assert.equal(s2e1[0].source, 'library');
  assert.equal(s2e1[0].libraryItemId, 'e21');
  assert.equal(s2e1[0].downloadState, 'available');
  assert.equal(s2e1[0].sonarrId, 1004);

  const s2e2 = items.find((i: any) => i.id === 'sonarr:ep:1005');
  assert.equal(s2e2.source, 'sonarr');
  assert.equal(s2e2.showTitle, 'Vinterhavn');
  assert.equal(s2e2.showId, 'show1');
  assert.equal(s2e2.libraryItemId, null);
  assert.equal(s2e2.downloadState, 'downloading');
  assert.equal(s2e2.progress, 0.58);
  assert.equal(s2e2.airDateUtc, dayOffset(0, 21).toISOString());
  assert.equal(s2e2.posterUrl, '/api/arr/image/sonarr/7/poster.jpg');
  assert.equal(s2e2.officialRating, 'TV-14');
  assert.equal(s2e2.premiere, false);
  assert.equal(items.find((i: any) => i.id === 'sonarr:ep:1006').downloadState, 'upcoming');
  const kyst = items.find((i: any) => i.id === 'sonarr:ep:2001');
  assert.equal(kyst.premiere, true);
  assert.equal(kyst.downloadState, 'missing');

  const polar = items.find((i: any) => i.id === 'radarr:movie:13:digital');
  assert.equal(polar.type, 'movie');
  assert.equal(polar.releaseKind, 'digital');
  assert.equal(polar.downloadState, 'downloading');
  assert.equal(polar.day, ymd(3));
  assert.ok(!items.some((i: any) => i.id === 'radarr:movie:13:cinema')); // outside the range
  const bamse = items.find((i: any) => i.id === 'radarr:movie:14:cinema');
  assert.equal(bamse.premiere, true);
  assert.equal(bamse.downloadState, 'upcoming');
  // days are sorted, items by time
  const dates = r.body.days.map((d: any) => d.date);
  assert.deepEqual(dates, [...dates].sort());

  // scope=mine: nothing watched / requested yet → only items of shows the user follows (none)
  const mine = await req('GET', `/api/calendar?from=${ymd(-7)}&to=${ymd(7)}&scope=mine`, undefined, userToken);
  assert.equal(mine.body.days.flatMap((d: any) => d.items).length, 0);
});

test('search: movies and shows with status and library links', async () => {
  const shows = await req('GET', '/api/arr/search?q=vinter&type=show');
  assert.equal(shows.status, 200, shows.raw);
  assert.deepEqual(shows.body.movies, []);
  const v = shows.body.shows[0];
  assert.equal(v.tvdbId, 81189);
  assert.equal(v.status, 'downloading');
  assert.equal(v.libraryItemId, 'show1');
  assert.equal(v.sonarrId, 7);
  assert.equal(v.network, 'NRK1');
  assert.equal(v.seasonCount, 2);
  assert.equal((await req('GET', '/api/arr/search?q=kyst&type=show')).body.shows[0].status, 'missing');
  const nord = (await req('GET', '/api/arr/search?q=nord')).body.shows[0];
  assert.equal(nord.status, 'notRequested');
  assert.equal(nord.sonarrId, null);
  assert.match(nord.posterUrl, /^\/api\/arr\/image\/remote\//);

  const movies = await req('GET', '/api/arr/search?q=alle&type=movie');
  const by = (t: string) => movies.body.movies.find((m: any) => m.title === t);
  assert.equal(by('Fjellet').status, 'available');
  assert.equal(by('Fjellet').libraryItemId, 'movie1');
  assert.equal(by('Polarnatt').status, 'downloading');
  assert.equal(by('Bamsefar').status, 'missing');
  assert.equal(by('The Matrix').status, 'notRequested');
  assert.equal(by('The Matrix').radarrId, null);

  // the remote poster proxy only fetches allow-listed hosts
  assert.equal((await req('GET', `/api/arr/image/remote/${Buffer.from('https://evil.example/x.jpg').toString('base64url')}.jpg`, undefined, null)).status, 404);
  const img = await req('GET', '/api/arr/image/sonarr/7/poster.jpg', undefined, null);
  assert.equal(img.status, 200);
  assert.match(String(img.headers['content-type']), /^image\//);
  assert.equal((await req('GET', '/api/arr/image/sonarr/7/../../x', undefined, null)).status, 404);
});

test('requests: admin is auto-approved and Radarr adds + searches the movie', async () => {
  const r = await req('POST', '/api/arr/requests', { kind: 'movie', tmdbId: 6030 });
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.status, 'approved');
  assert.equal(r.body.title, 'The Matrix');
  const add = radarr.calls.find((c) => c.method === 'POST' && c.path === '/api/v3/movie');
  assert.ok(add);
  assert.equal(add.body.tmdbId, 6030);
  assert.equal(add.body.qualityProfileId, 7);
  assert.equal(add.body.rootFolderPath, '/movies');
  assert.equal(add.body.minimumAvailability, 'released');
  assert.equal(add.body.monitored, true);
  assert.deepEqual(add.body.addOptions, { searchForMovie: true });

  // already in Radarr → MoviesSearch
  const again = await req('POST', '/api/arr/requests', { kind: 'movie', tmdbId: 604 });
  assert.equal(again.body.status, 'approved');
  const cmd = radarr.calls.filter((c) => c.path === '/api/v3/command').at(-1)!;
  assert.deepEqual(cmd.body, { name: 'MoviesSearch', movieIds: [13] });
});

test('requests: a user request waits for approval, then Sonarr adds the chosen seasons', async () => {
  const before = sonarr.calls.length;
  const r = await req('POST', '/api/arr/requests', { kind: 'show', tvdbId: 90001, seasons: [1] }, userToken);
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.status, 'pending');
  assert.equal(r.body.summary, 'Sesong 1');
  assert.ok(!sonarr.calls.slice(before).some((c) => c.method === 'POST' && c.path === '/api/v3/series'));
  assert.equal((await req('GET', '/api/arr/search?q=nord&type=show', undefined, userToken)).body.shows[0].status, 'requested');

  const mine = await req('GET', '/api/arr/requests?mine=1', undefined, userToken);
  assert.equal(mine.body.length, 1);
  const all = await req('GET', '/api/arr/requests?status=pending');
  assert.equal(all.body.length, 1);
  assert.equal(all.body[0].username, 'ola');
  // only admins decide
  assert.equal((await req('POST', `/api/arr/requests/${r.body.id}/approve`, {}, userToken)).status, 403);

  const ok = await req('POST', `/api/arr/requests/${r.body.id}/approve`, {});
  assert.equal(ok.status, 200, ok.raw);
  assert.equal(ok.body.status, 'approved');
  assert.equal(ok.body.decidedBy, 'admin');
  const add = sonarr.calls.find((c) => c.method === 'POST' && c.path === '/api/v3/series')!;
  assert.equal(add.body.tvdbId, 90001);
  assert.deepEqual(add.body.seasons, [{ seasonNumber: 1, monitored: true }, { seasonNumber: 2, monitored: false }]);
  assert.equal(add.body.addOptions.searchForMissingEpisodes, true);
  assert.equal(add.body.addOptions.monitor, 'unknown');
  assert.equal(add.body.qualityProfileId, 1);
  assert.equal(add.body.languageProfileId, 1);
  assert.equal(add.body.rootFolderPath, '/tv');
  assert.equal(add.body.seasonFolder, true);

  // decline + withdraw
  const d = await req('POST', '/api/arr/requests', { kind: 'show', tvdbId: 70001, seasons: 'future' }, userToken);
  assert.equal(d.body.status, 'pending');
  const declined = await req('POST', `/api/arr/requests/${d.body.id}/decline`, { message: 'Ikke nå' });
  assert.equal(declined.body.status, 'declined');
  assert.equal(declined.body.message, 'Ikke nå');
  assert.equal((await req('DELETE', `/api/arr/requests/${d.body.id}`, undefined, userToken)).status, 403);
  const w = await req('POST', '/api/arr/requests', { kind: 'movie', tmdbId: 605 }, userToken);
  assert.equal((await req('DELETE', `/api/arr/requests/${w.body.id}`, undefined, userToken)).status, 200);

  // auto-approve for everyone; requests off
  await req('PATCH', '/api/settings', { requestsAutoApprove: 'everyone' });
  const auto = await req('POST', '/api/arr/requests', { kind: 'movie', tmdbId: 605 }, userToken);
  assert.equal(auto.body.status, 'approved');
  await req('PATCH', '/api/settings', { requestsAutoApprove: 'admins', requestsEnabled: false });
  assert.equal((await req('POST', '/api/arr/requests', { kind: 'movie', tmdbId: 605 }, userToken)).status, 403);
  assert.equal((await req('GET', '/api/system/info', undefined, null)).body.arr.requests, false);
  await req('PATCH', '/api/settings', { requestsEnabled: true });
  assert.equal((await req('POST', '/api/arr/requests', { kind: 'nope' })).status, 400);
});

test('episode search: monitors the episodes and sends EpisodeSearch', async () => {
  const r = await req('POST', '/api/arr/requests', { kind: 'episodes', tvdbId: 70001, episodes: [{ season: 1, episode: 1 }, { season: 1, episode: 2 }] });
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.status, 'approved', r.body.message);
  assert.equal(r.body.summary, '2 episoder');
  const mon = sonarr.calls.filter((c) => c.path === '/api/v3/episode/monitor').at(-1)!;
  assert.deepEqual(mon.body, { episodeIds: [2001, 2002], monitored: true });
  const cmd = sonarr.calls.filter((c) => c.path === '/api/v3/command').at(-1)!;
  assert.deepEqual(cmd.body, { name: 'EpisodeSearch', episodeIds: [2001, 2002] });

  // show sheet: per-episode status
  const show = await req('GET', '/api/arr/show/81189');
  assert.equal(show.status, 200, show.raw);
  assert.equal(show.body.libraryItemId, 'show1');
  assert.equal(show.body.episodesSource, 'sonarr');
  const s1 = show.body.seasons.find((s: any) => s.seasonNumber === 1);
  assert.ok(s1.episodes.every((e: any) => e.status === 'available' && e.inLibrary));
  const s2 = show.body.seasons.find((s: any) => s.seasonNumber === 2).episodes;
  assert.deepEqual(s2.map((e: any) => e.status), ['available', 'downloading', 'upcoming']);
  assert.equal(s2[0].libraryItemId, 'e21');
  const viaTmdb = await req('GET', '/api/arr/show/tmdb:1396');
  assert.equal(viaTmdb.body.tvdbId, 81189);
  const kyst = await req('GET', '/api/arr/show/70001');
  assert.equal(kyst.body.missingCount, 1);
});

test('queue: progress, ETA, quality; admins remove; a finished download triggers a library refresh', async () => {
  const q = await req('GET', '/api/arr/queue', undefined, userToken);
  assert.equal(q.status, 200, q.raw);
  assert.equal(q.body.items.length, 2);
  const ep = q.body.items.find((i: any) => i.kind === 'sonarr');
  assert.equal(ep.title, 'Vinterhavn');
  assert.equal(ep.subtitle, 'S2 · E2 – Under isen');
  assert.equal(ep.progress, 0.58);
  assert.equal(ep.timeLeft, 750);
  assert.equal(ep.quality, 'WEBDL-1080p');
  assert.equal(ep.status, 'downloading');
  assert.equal(ep.posterUrl, '/api/arr/image/sonarr/7/poster.jpg');
  const mv = q.body.items.find((i: any) => i.kind === 'radarr');
  assert.equal(mv.progress, 0.25);
  assert.equal(mv.requestedBy, 'admin');
  assert.ok(arrQueue.watcher.timer, 'polling while the queue is non-empty');

  assert.equal((await req('DELETE', '/api/arr/queue/sonarr/501', undefined, userToken)).status, 403);
  const del = await req('DELETE', '/api/arr/queue/sonarr/501?blocklist=1');
  assert.equal(del.status, 200, del.raw);
  const delCall = sonarr.calls.find((c) => c.method === 'DELETE')!;
  assert.equal(delCall.path, '/api/v3/queue/501');
  assert.deepEqual(delCall.query, { removeFromClient: 'true', blocklist: 'true' });
  await req('GET', '/api/arr/queue');
  assert.deepEqual(refreshed, [], 'a removed item is not a finished download');

  // Radarr finishes Polarnatt
  radarr.state.queue = [];
  radarr.state.movies.find((m) => m.id === 13).hasFile = true;
  await arrQueue.watcher.tick();
  assert.deepEqual(refreshed, [['radarr']]);
  const done = (await req('GET', '/api/arr/requests')).body.find((r: any) => r.tmdbId === 604);
  assert.equal(done.status, 'done');
  assert.equal(arrQueue.watcher.timer, null, 'polling stops when the queue is empty');
});
