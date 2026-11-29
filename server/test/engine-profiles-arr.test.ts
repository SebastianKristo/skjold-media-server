// Jellyfin engine mode: the calendar handler in engine/jellyfin/browse.ts merges Sonarr/Radarr through the shared helper,
// the kids filter applies to Jellyfin responses, and kid profiles get MaxParentalRating on their Jellyfin user.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import type { AddressInfo } from 'node:net';
import type { FastifyInstance } from 'fastify';
import { startMockRadarr, startMockSonarr, ymd, type MockRadarr, type MockSonarr } from './helpers/mockArr.js';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-engine-arr-'));

const id = (n: number) => String(n).padStart(32, '0');
const SERIES = id(1);
const policies: { id: string; body: any }[] = [];
const movies = [
  { Id: id(10), Type: 'Movie', Name: 'Bamse på tur', OfficialRating: 'A', ProviderIds: { Tmdb: '9001' } },
  { Id: id(11), Type: 'Movie', Name: 'Skrekkhuset', OfficialRating: 'R', ProviderIds: { Tmdb: '603' } },
];
const episodes = [
  { Id: id(21), Type: 'Episode', Name: 'Tilbake', SeriesId: SERIES, SeriesName: 'Vinterhavn', ParentIndexNumber: 2, IndexNumber: 1, PremiereDate: `${ymd(-1)}T00:00:00.0000000Z` },
  { Id: id(22), Type: 'Episode', Name: 'Isen legger seg', SeriesId: SERIES, SeriesName: 'Vinterhavn', ParentIndexNumber: 1, IndexNumber: 1, PremiereDate: `${ymd(-60)}T00:00:00.0000000Z` },
];
const series = [{ Id: SERIES, Type: 'Series', Name: 'Vinterhavn', OfficialRating: 'TV-14', ProviderIds: { Tvdb: '81189', Tmdb: '1396' } }];
const byId = new Map<string, any>([...movies, ...episodes, ...series].map((x) => [x.Id, x]));

const jellyfin = http.createServer((rq, rs) => {
  const url = new URL(rq.url ?? '/', 'http://x');
  const q = Object.fromEntries(url.searchParams);
  const send = (d: unknown, s = 200) => {
    rs.writeHead(s, { 'content-type': 'application/json' });
    rs.end(d === undefined ? '' : JSON.stringify(d));
  };
  const items = (list: any[]) => send({ Items: list, TotalRecordCount: list.length });
  let body = '';
  rq.on('data', (c) => (body += c));
  rq.on('end', () => {
    const p = url.pathname;
    if (p === '/Users' && rq.method === 'GET') return send([]);
    if (p === '/Users/New') return send({ Id: `u${Math.random().toString(16).slice(2, 10)}` });
    const um = p.match(/^\/Users\/([^/]+)(\/Policy)?$/);
    if (um && um[2] && rq.method === 'POST') {
      policies.push({ id: um[1]!, body: JSON.parse(body) });
      return send(undefined, 204);
    }
    if (um && rq.method === 'GET') return send({ Id: um[1], Name: 'x', Policy: { IsAdministrator: false, EnableAllFolders: true } });
    if (p === '/UserItems/Resume') return items([]);
    if (p === `/Shows/${SERIES}/Episodes`) return items(episodes);
    if (p === '/Items') {
      if (q.ids) return items(q.ids.split(',').map((i) => byId.get(i)).filter(Boolean));
      if (q.minPremiereDate) return items(episodes.filter((e) => e.PremiereDate >= q.minPremiereDate! && e.PremiereDate <= q.maxPremiereDate!));
      const types = (q.includeItemTypes ?? '').split(',');
      if (q.isPlayed || q.isFavorite) return items([]);
      const out = [...(types.includes('Movie') ? movies : []), ...(types.includes('Series') ? series : []), ...(types.includes('Episode') ? episodes : [])];
      return items(out);
    }
    send({ message: 'nope' }, 404);
  });
});

let app: FastifyInstance;
let sonarr: MockSonarr;
let radarr: MockRadarr;
let adminToken = '';

const req = async (method: string, url: string, body?: unknown, token: string | null = adminToken) => {
  const res = await app.inject({ method: method as any, url, payload: body as any, headers: token ? { authorization: `Bearer ${token}` } : {} });
  return { status: res.statusCode, body: res.body ? JSON.parse(res.body) : null, raw: res.body };
};

before(async () => {
  await new Promise<void>((r) => jellyfin.listen(0, '127.0.0.1', r));
  sonarr = await startMockSonarr();
  radarr = await startMockRadarr();
  const { updateSettings } = await import('../src/settings.js');
  updateSettings({ engineMode: 'jellyfin', jellyfinManaged: false, sonarrUrl: sonarr.url, sonarrApiKey: 'sonarr-key', radarrUrl: radarr.url, radarrApiKey: 'radarr-key' });
  const { engineState } = await import('../src/engine/state.js');
  const { setTarget } = await import('../src/engine/jellyfin/client.js');
  Object.assign(engineState, { ready: true, serverId: 'srv1', version: '10.11.0' });
  setTarget({ url: `http://127.0.0.1:${(jellyfin.address() as AddressInfo).port}`, apiKey: 'jf-key' });

  const { createUser, issueToken, userFromToken, tokenFromRequest } = await import('../src/auth.js');
  const { HttpError } = await import('../src/util/misc.js');
  adminToken = issueToken(createUser('admin', 'passord', true), 'Stue-TV', 'androidtv');

  const Fastify = (await import('fastify')).default;
  app = Fastify();
  app.decorateRequest('user', null as any);
  app.addHook('onRequest', async (r) => {
    const u = userFromToken(tokenFromRequest(r));
    if (u) r.user = u;
    else throw new HttpError(401, 'Ikke innlogget');
  });
  app.setErrorHandler((err: any, _r, reply) => {
    reply.code(err instanceof HttpError ? err.statusCode : (err.statusCode ?? 500)).send({ error: err.message });
  });
  const { installInterceptor } = await import('../src/engine/router.js');
  const { registerBrowse } = await import('../src/engine/jellyfin/browse.js');
  installInterceptor(app);
  registerBrowse();
  await app.register((await import('../src/profiles/hooks.js')).default);
  await app.register((await import('../src/routes/library.js')).default);
  await app.register((await import('../src/routes/calendar.js')).default);
  await app.register((await import('../src/routes/profiles.js')).default);
  await app.ready();
});

after(async () => {
  (await import('../src/arr/queue.js')).watcher.stop();
  await app.close();
  jellyfin.close();
  await sonarr.close();
  await radarr.close();
});

test('Jellyfin engine: /api/calendar merges Sonarr/Radarr and links Jellyfin items by tvdb/tmdb + episode number', async () => {
  const r = await req('GET', `/api/calendar?from=${ymd(-7)}&to=${ymd(7)}`);
  assert.equal(r.status, 200, r.raw);
  const items = r.body.days.flatMap((d: any) => d.items);
  const s2e1 = items.filter((i: any) => i.seasonNumber === 2 && i.episodeNumber === 1);
  assert.equal(s2e1.length, 1, 'library episode not duplicated');
  assert.equal(s2e1[0].id, id(21));
  assert.equal(s2e1[0].source, 'library');
  assert.equal(s2e1[0].sonarrId, 1004);
  assert.equal(s2e1[0].downloadState, 'available');
  const s2e2 = items.find((i: any) => i.id === 'sonarr:ep:1005');
  assert.equal(s2e2.showId, SERIES);
  assert.equal(s2e2.downloadState, 'downloading');
  assert.ok(items.some((i: any) => i.id === 'radarr:movie:13:digital'));
});

test('Jellyfin engine: kids filter + MaxParentalRating on the profile\'s Jellyfin user', async () => {
  const kid = await req('POST', '/api/profiles', { name: 'Mia', isKid: true, maxRating: '9' });
  assert.equal(kid.status, 200, kid.raw);
  const sw = await req('POST', `/api/profiles/${kid.body.id}/switch`, {});
  assert.equal(sw.status, 200, sw.raw);
  const t = sw.body.token;
  const list = await req('GET', '/api/items?type=movie', undefined, t);
  assert.equal(list.status, 200, list.raw);
  assert.deepEqual(list.body.items.map((i: any) => i.title), ['Bamse på tur']);
  assert.equal((await req('GET', `/api/items/${id(11)}`, undefined, t)).status, 403);
  // Jellyfin episode without its own rating → the series' TV-14 (age 12 > 9); Sonarr/Radarr items by certification
  const cal = await req('GET', `/api/calendar?from=${ymd(-7)}&to=${ymd(7)}`, undefined, t);
  assert.deepEqual(cal.body.days.flatMap((d: any) => d.items).map((i: any) => i.id).sort(), ['radarr:movie:14:cinema', 'sonarr:ep:2001', 'sonarr:ep:2002']);
  // policy written to the hidden Jellyfin user
  for (let i = 0; i < 50 && !policies.some((p) => p.body.MaxParentalRating === 9); i++) await new Promise((r) => setTimeout(r, 20));
  const pol = policies.find((p) => p.body.MaxParentalRating === 9);
  assert.ok(pol, JSON.stringify(policies));
  assert.ok(pol.body.BlockUnratedItems.includes('Movie'));
  assert.equal(pol.body.EnableAllFolders, true, 'the rest of the policy is kept');
});
