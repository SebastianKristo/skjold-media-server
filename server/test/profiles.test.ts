// Household profiles (docs/PROFILES.md): «Hvem ser på?», switching with PIN + lockout, kids filter (builtin engine).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { FastifyInstance } from 'fastify';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-profiles-'));

let app: FastifyInstance;
let adminToken = '';
let userToken = '';
let tvToken = '';
let profiles: typeof import('../src/profiles/index.js');
let rating: typeof import('../src/profiles/ageRating.js');

const req = async (method: string, url: string, body?: unknown, token: string | null = adminToken) => {
  const res = await app.inject({ method: method as any, url, payload: body as any, headers: token ? { authorization: `Bearer ${token}` } : {} });
  let parsed: any = null;
  try {
    parsed = res.body ? JSON.parse(res.body) : null;
  } catch {
    parsed = null;
  }
  return { status: res.statusCode, body: parsed, raw: res.body };
};

before(async () => {
  const db = await import('../src/db.js');
  const { createUser, issueToken, userFromToken, tokenFromRequest } = await import('../src/auth.js');
  const { HttpError } = await import('../src/util/misc.js');
  profiles = await import('../src/profiles/index.js');
  rating = await import('../src/profiles/ageRating.js');
  const adminId = createUser('admin', 'passord', true);
  const userId = createUser('ola', 'passord', false);
  adminToken = issueToken(adminId, 'Chrome på Mac', 'web');
  userToken = issueToken(userId, 'Telefon', 'ios');
  tvToken = issueToken(adminId, 'Stue-TV', 'tvos');

  const t = '2026-01-01T00:00:00Z';
  db.run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('lm', 'Filmer', 'movies', '[]', ?)", t);
  db.run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('ls', 'Serier', 'shows', '[]', ?)", t);
  const movies: [string, string, string | null][] = [
    ['m-a', 'Bamse på tur', 'A'], ['m-7', 'Eventyrskogen', '7'], ['m-pg', 'Dragedalen', 'PG'], ['m-12', 'Tolv', '12'], ['m-r', 'Skrekkhuset', 'R'], ['m-x', 'Ukjent film', null],
  ];
  for (const [id, title, r] of movies) {
    db.run("INSERT INTO items (id, library_id, type, title, sort_title, official_rating, added_at, updated_at) VALUES (?, 'lm', 'movie', ?, ?, ?, ?, ?)", id, title, title.toLowerCase(), r, t, t);
  }
  // shows: kids show (TV-Y7) with an unrated episode (inherits the show's rating), adult show
  db.run("INSERT INTO items (id, library_id, type, title, sort_title, official_rating, added_at, updated_at) VALUES ('sh-kid', 'ls', 'show', 'Bamse og venner', 'bamse og venner', 'TV-Y7', ?, ?)", t, t);
  db.run("INSERT INTO items (id, library_id, type, title, sort_title, official_rating, added_at, updated_at) VALUES ('sh-ad', 'ls', 'show', 'Bamse noir', 'bamse noir', 'TV-MA', ?, ?)", t, t);
  for (const sh of ['sh-kid', 'sh-ad']) {
    db.run("INSERT INTO items (id, library_id, type, parent_id, show_id, title, season_number, added_at, updated_at) VALUES (?, 'ls', 'season', ?, ?, 'Sesong 1', 1, ?, ?)", `${sh}-s1`, sh, sh, t, t);
    db.run(
      "INSERT INTO items (id, library_id, type, parent_id, show_id, season_id, title, season_number, episode_number, premiere_date, added_at, updated_at) VALUES (?, 'ls', 'episode', ?, ?, ?, 'Bamse-episode', 1, 1, ?, ?, ?)",
      `${sh}-e1`, `${sh}-s1`, sh, `${sh}-s1`, new Date().toISOString().slice(0, 10), t, t,
    );
  }

  const Fastify = (await import('fastify')).default;
  app = Fastify();
  app.decorateRequest('user', null as any);
  app.addHook('onRequest', async (r) => {
    const u = userFromToken(tokenFromRequest(r));
    if (u) r.user = u;
    else if (!/^\/api\/system\/info$/.test(r.url.split('?')[0]!)) throw new HttpError(401, 'Ikke innlogget');
  });
  app.setErrorHandler((err: any, _r, reply) => {
    reply.code(err instanceof HttpError ? err.statusCode : (err.statusCode ?? 500)).send({ error: err.message });
  });
  await app.register((await import('../src/profiles/hooks.js')).default);
  await app.register((await import('../src/routes/auth.js')).default);
  await app.register((await import('../src/routes/admin.js')).default);
  await app.register((await import('../src/routes/library.js')).default);
  await app.register((await import('../src/routes/calendar.js')).default);
  await app.register((await import('../src/routes/playback.js')).default);
  await app.register((await import('../src/routes/profiles.js')).default);
  await app.ready();
});

after(async () => {
  await app.close();
});

test('age ratings map Norwegian, MPAA and TV ratings', () => {
  const { ratingAge, ratingAllowed } = rating;
  assert.equal(ratingAge('A'), 0);
  assert.equal(ratingAge('TV-Y7'), 7);
  assert.equal(ratingAge('PG'), 9);
  assert.equal(ratingAge('PG-13'), 12);
  assert.equal(ratingAge('TV-14'), 12);
  assert.equal(ratingAge('NO-15'), 15);
  assert.equal(ratingAge('R'), 16);
  assert.equal(ratingAge('TV-MA'), 18);
  assert.equal(ratingAge('NR'), null);
  assert.equal(ratingAllowed(null, '12'), false); // unknown → hidden for kids
  assert.equal(ratingAllowed('R', null), true); // adults see everything
  assert.equal(ratingAllowed('9', '9'), true);
});

test('non-household devices get 403 on /api/profiles; admins share a device; TVs signed in by an admin are shared by default', async () => {
  const r = await req('GET', '/api/profiles');
  assert.equal(r.status, 403);
  assert.match(r.body.error, /deles ikke med husstanden/);
  assert.equal((await req('GET', '/api/profiles', undefined, userToken)).status, 403);
  assert.equal((await req('PATCH', '/api/me/device', { householdDevice: true }, userToken)).status, 403);

  const tv = await req('GET', '/api/me/device', undefined, tvToken);
  assert.equal(tv.body.householdDevice, true);
  assert.equal((await req('GET', '/api/profiles', undefined, tvToken)).status, 200);

  const on = await req('PATCH', '/api/me/device', { householdDevice: true });
  assert.equal(on.status, 200, on.raw);
  assert.equal(on.body.householdDevice, true);
  const list = await req('GET', '/api/profiles');
  assert.equal(list.status, 200);
  assert.deepEqual(list.body.map((p: any) => p.name).sort(), ['admin', 'ola']);
  assert.equal(list.body.find((p: any) => p.name === 'admin').active, true);
  assert.equal((await req('GET', '/api/system/info', undefined, null)).body.profiles.enabled, true);
});

let kidId = '';
test('admin creates a kid profile with PIN and avatar; /api/me carries the profile fields', async () => {
  assert.equal((await req('POST', '/api/profiles', { name: 'Mia' }, userToken)).status, 403);
  assert.equal((await req('POST', '/api/profiles', { name: 'Mia', pin: '12' })).status, 400);
  const c = await req('POST', '/api/profiles', { name: 'Mia', isKid: true, maxRating: '9', pin: '1234', avatar: { kind: 'emoji', value: '🦊', bg: '#7DD3A8' } });
  assert.equal(c.status, 200, c.raw);
  kidId = c.body.id;
  assert.equal(c.body.isKid, true);
  assert.equal(c.body.maxRating, '9');
  assert.equal(c.body.hasPin, true);
  assert.equal(c.body.hasPassword, false);
  assert.deepEqual(c.body.avatar, { kind: 'emoji', value: '🦊', bg: '#7DD3A8' });
  assert.ok(!c.raw.includes('pin_hash') && !c.raw.includes('1234'));
  const list = (await req('GET', '/api/profiles')).body;
  const mia = list.find((p: any) => p.id === kidId);
  assert.deepEqual({ isKid: mia.isKid, hasPin: mia.hasPin, isAdmin: mia.isAdmin, active: mia.active }, { isKid: true, hasPin: true, isAdmin: false, active: false });
  // admin › users shows the fields too
  const users = (await req('GET', '/api/users')).body;
  assert.equal(users.find((u: any) => u.id === kidId).isKid, true);
  // users edit their own avatar / PIN only
  const self = await req('PATCH', `/api/profiles/${(users.find((u: any) => u.username === 'ola')).id}`, { avatar: { kind: 'emoji', value: '😎', bg: '#F0C46A' } }, userToken);
  assert.equal(self.status, 200, self.raw);
  assert.equal((await req('PATCH', `/api/profiles/${self.body.id}`, { isKid: false }, userToken)).status, 403);
  assert.equal((await req('PATCH', `/api/profiles/${kidId}`, { pin: '9999' }, userToken)).status, 403);
});

let kidToken = '';
test('switch: wrong PIN → 401 { error: "pin" }, 5 failures → 60 s lock, then a new token for the same device', async () => {
  const sharedToken = adminToken;
  for (let i = 1; i <= 4; i++) {
    const r = await req('POST', `/api/profiles/${kidId}/switch`, { pin: '0000' }, sharedToken);
    assert.equal(r.status, 401);
    assert.equal(r.body.error, 'pin');
    assert.equal(r.body.attemptsLeft, 5 - i);
  }
  const fifth = await req('POST', `/api/profiles/${kidId}/switch`, { pin: '0000' }, sharedToken);
  assert.equal(fifth.status, 401);
  assert.equal(fifth.body.retryAfter, 60);
  const locked = await req('POST', `/api/profiles/${kidId}/switch`, { pin: '1234' }, sharedToken);
  assert.equal(locked.status, 429);
  assert.equal(locked.body.error, 'locked');
  assert.ok(locked.body.retryAfter > 50);

  // lock runs out
  profiles.pinLimits.lockMs = 50;
  for (let i = 0; i < 5; i++) await req('POST', `/api/profiles/${kidId}/switch`, { pin: '0000' }, tvToken);
  assert.equal((await req('POST', `/api/profiles/${kidId}/switch`, { pin: '1234' }, tvToken)).status, 429);
  await new Promise((r) => setTimeout(r, 80));
  const ok = await req('POST', `/api/profiles/${kidId}/switch`, { pin: '1234' }, tvToken);
  assert.equal(ok.status, 200, ok.raw);
  kidToken = ok.body.token;
  assert.equal(ok.body.user.id, kidId);
  assert.equal(ok.body.user.isKid, true);
  // the old token is gone, the new one is a household device with the same name/type
  assert.equal((await req('GET', '/api/me', undefined, tvToken)).status, 401);
  const dev = await req('GET', '/api/me/device', undefined, kidToken);
  assert.equal(dev.body.householdDevice, true);
  assert.equal(dev.body.deviceName, 'Stue-TV');
  assert.equal(dev.body.deviceType, 'tvos');
  assert.equal(dev.body.canChange, false);
  const list = (await req('GET', '/api/profiles', undefined, kidToken)).body;
  assert.equal(list.find((p: any) => p.id === kidId).active, true);
  profiles.pinLimits.lockMs = 60_000;
});

test('kids filter: lists, search, detail, children, calendar and the 403 on playback', async () => {
  const items = await req('GET', '/api/items?type=movie', undefined, kidToken);
  assert.equal(items.status, 200, items.raw);
  assert.deepEqual(items.body.items.map((i: any) => i.id).sort(), ['m-7', 'm-a', 'm-pg']);
  assert.equal(items.body.total, 3);
  // adults see everything
  assert.equal((await req('GET', '/api/items?type=movie')).body.items.length, 6);

  const s = await req('GET', '/api/search?q=bamse', undefined, kidToken);
  assert.deepEqual(s.body.movies.map((m: any) => m.id), ['m-a']);
  assert.deepEqual(s.body.shows.map((m: any) => m.id), ['sh-kid']);
  assert.deepEqual(s.body.episodes.map((m: any) => m.id), ['sh-kid-e1']); // unrated episode uses the show's TV-Y7
  assert.equal((await req('GET', '/api/search?q=bamse')).body.shows.length, 2);

  assert.equal((await req('GET', '/api/items/m-7', undefined, kidToken)).status, 200);
  const d = await req('GET', '/api/items/m-r', undefined, kidToken);
  assert.equal(d.status, 403);
  assert.match(d.body.error, /Ikke tilgjengelig for denne profilen/);
  assert.equal((await req('GET', '/api/items/m-x', undefined, kidToken)).status, 403); // unknown rating
  assert.equal((await req('GET', '/api/items/sh-ad/children', undefined, kidToken)).status, 403);
  assert.equal((await req('GET', '/api/items/sh-kid/children', undefined, kidToken)).status, 200);

  const cal = await req('GET', `/api/calendar?from=${new Date(Date.now() - 86400000).toISOString().slice(0, 10)}&to=${new Date(Date.now() + 86400000).toISOString().slice(0, 10)}`, undefined, kidToken);
  assert.deepEqual(cal.body.days.flatMap((x: any) => x.items).map((i: any) => i.id), ['sh-kid-e1']);

  const play = await req('POST', '/api/items/m-r/playback', { device: { name: 'web', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac'] } }, kidToken);
  assert.equal(play.status, 403);
  assert.match(play.body.error, /Ikke tilgjengelig/);
  const epPlay = await req('POST', '/api/items/sh-ad-e1/playback', { device: { name: 'web', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac'] } }, kidToken);
  assert.equal(epPlay.status, 403); // episode without own rating → the show's TV-MA
});

test('switching back to an admin profile without PIN; admin lowers the limit; delete', async () => {
  const admin = (await req('GET', '/api/profiles', undefined, kidToken)).body.find((p: any) => p.isAdmin);
  const back = await req('POST', `/api/profiles/${admin.id}/switch`, {}, kidToken);
  assert.equal(back.status, 200, back.raw);
  const t = back.body.token;
  assert.equal((await req('GET', '/api/me', undefined, kidToken)).status, 401);
  const p = await req('PATCH', `/api/profiles/${kidId}`, { maxRating: 'A', pin: null }, t);
  assert.equal(p.body.maxRating, 'A');
  assert.equal(p.body.hasPin, false);
  assert.equal((await req('PATCH', `/api/profiles/${kidId}`, { maxRating: 'snart' }, t)).status, 400);
  const kid2 = await req('POST', `/api/profiles/${kidId}/switch`, {}, t);
  assert.equal(kid2.status, 200, kid2.raw);
  assert.deepEqual((await req('GET', '/api/items?type=movie', undefined, kid2.body.token)).body.items.map((i: any) => i.id), ['m-a']);
  const back2 = await req('POST', `/api/profiles/${admin.id}/switch`, {}, kid2.body.token);
  assert.equal((await req('DELETE', `/api/profiles/${admin.id}`, undefined, back2.body.token)).status, 400);
  assert.equal((await req('DELETE', `/api/profiles/${kidId}`, undefined, back2.body.token)).status, 200);
});
