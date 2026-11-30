#!/usr/bin/env node
// End-to-end check of the Jellyfin engine through Skjold's own API (used by .github/workflows/engine.yml).
// Usage: node server/scripts/engine-e2e.mjs http://127.0.0.1:7979
const base = (process.argv[2] ?? 'http://127.0.0.1:7979').replace(/\/$/, '');
let token = null;
const PASSWORD = process.env.E2E_PASSWORD ?? 'e2e-passord';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

async function api(path, opts = {}) {
  const res = await fetch(base + path, {
    method: opts.method ?? 'GET',
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(opts.body ? { 'Content-Type': 'application/json' } : {}) },
    body: opts.body ? JSON.stringify(opts.body) : undefined,
  });
  const text = await res.text();
  let data = text;
  try {
    data = JSON.parse(text);
  } catch {
    /* not json */
  }
  if (!res.ok && !opts.allowError) throw new Error(`${opts.method ?? 'GET'} ${path} → ${res.status}: ${text.slice(0, 300)}`);
  return { status: res.status, data, headers: res.headers };
}

async function until(label, fn, timeoutMs = 600_000, every = 5000) {
  const t0 = Date.now();
  let last;
  while (Date.now() - t0 < timeoutMs) {
    try {
      const v = await fn();
      if (v) {
        log(`✓ ${label} (${Math.round((Date.now() - t0) / 1000)} s)`);
        return v;
      }
    } catch (e) {
      last = e;
      log(`  (${label}) feil: ${e.message}`);
    }
    await sleep(every);
  }
  throw new Error(`Tidsavbrudd: ${label}${last ? ` – ${last.message}` : ''}`);
}

function assert(cond, msg) {
  if (!cond) throw new Error(`FEIL: ${msg}`);
  log(`✓ ${msg}`);
}

await until('Skjold svarer', async () => (await api('/api/health', { allowError: true })).status === 200, 120_000, 2000);
const info = (await api('/api/system/info')).data;
assert(info.engine?.mode === 'jellyfin', `system/info engine.mode = jellyfin (${JSON.stringify(info.engine)})`);
if (info.setupRequired) {
  token = (await api('/api/setup', { method: 'POST', body: { username: 'admin', password: PASSWORD, serverName: 'Skjold CI' } })).data.token;
} else {
  token = (await api('/api/auth/login', { method: 'POST', body: { username: 'admin', password: PASSWORD } })).data.token;
}

const status = await until('Jellyfin-motoren er klar', async () => {
  const s = (await api('/api/engine/status')).data;
  if (s.error) log('  motor:', s.error);
  return s.ready ? s : null;
}, 300_000, 3000);
assert(/^10\.11\./.test(status.version ?? ''), `Jellyfin-versjon ${status.version}`);
assert(status.managed === true, 'innebygd (managed) Jellyfin');

const libs = await until('bibliotekene er opprettet i Jellyfin', async () => {
  const l = (await api('/api/libraries')).data;
  return l.length >= 2 ? l : null;
}, 180_000);
log('  biblioteker:', libs.map((l) => `${l.name} (${l.type}) ${l.paths.join(',')}`).join(' · '));

// ---- Movie matched against TMDB ----
const matrix = await until('The Matrix er gjenkjent (TMDB 603)', async () => {
  const r = (await api('/api/items?type=movie&search=Matrix')).data;
  const hit = r.items.find((i) => /matrix/i.test(i.title));
  if (!hit) return null;
  const d = (await api(`/api/items/${hit.id}`)).data;
  log(`  ${d.title} (${d.year}) tmdb=${d.externalIds.tmdb} poster=${!!d.posterUrl} cast=${d.cast?.length ?? 0}`);
  // Jellyfin fills people in a later refresh pass than title/poster – wait for the cast as well
  return d.externalIds.tmdb === 603 && d.posterUrl && d.cast?.length ? d : null;
}, 900_000, 10_000);
assert(matrix.year === 1999, 'år 1999');
assert(matrix.overview && matrix.overview.length > 20, 'har beskrivelse');
assert(matrix.genres.length > 0, `sjangre: ${matrix.genres.join(', ')}`);
assert(matrix.cast.length > 0, `rolleliste (${matrix.cast.length}), f.eks. ${matrix.cast[0]?.name}`);
assert(matrix.mediaSources.length === 1 && matrix.mediaSources[0].video, 'mediekilde med videospor');
const poster = await fetch(`${base}${matrix.posterUrl}?w=300`);
assert(poster.status === 200 && /^image\//.test(poster.headers.get('content-type') ?? ''), `plakat ${matrix.posterUrl} → ${poster.status} ${poster.headers.get('content-type')}`);
if (matrix.backdropUrl) {
  const bd = await fetch(`${base}${matrix.backdropUrl}?w=780`);
  assert(bd.status === 200, `bakgrunnsbilde → ${bd.status}`);
}
const withPhoto = matrix.cast.find((c) => c.profileUrl);
if (withPhoto) {
  const ph = await fetch(base + withPhoto.profileUrl);
  assert(ph.status === 200, `portrett av ${withPhoto.name} → ${ph.status}`);
}

/** Raw Jellyfin view of an item (GET /api/engine/debug/item/:id) – printed when a check fails. */
async function dumpEngineItem(id, label) {
  try {
    const d = (await api(`/api/engine/debug/item/${id}`)).data;
    log(`  ---- Jellyfin-diagnose for ${label} (${id}) ----`);
    for (const [k, v] of Object.entries(d)) {
      if (v && typeof v === 'object' && 'total' in v && Array.isArray(v.items)) {
        log(`  ${k}: ${v.total}`);
        for (const i of v.items.slice(0, 12)) {
          log(`      ${i.Type} ${i.Id} «${i.Name}» parent=${i.ParentId} series=${i.SeriesId} season=${i.SeasonId} S${i.ParentIndexNumber}E${i.IndexNumber} ${i.LocationType ?? ''} rating=${i.OfficialRating ?? '–'} children=${i.ChildCount ?? '–'}`);
        }
      } else {
        log(`  ${k}: ${JSON.stringify(v).slice(0, 1500)}`);
      }
    }
  } catch (e) {
    log(`  (diagnose feilet: ${e.message})`);
  }
}

// ---- Show with seasons / episodes ----
let showId = null;
let dumpedEarly = false;
const showT0 = Date.now();
const show = await until('Breaking Bad har sesonger og episoder', async () => {
  const r = (await api('/api/items?type=show&search=Breaking')).data;
  const all = (await api('/api/items?type=show&limit=20')).data;
  const hit = r.items[0];
  log(`  søk «Breaking»: ${r.items.length} treff · alle serier: ${all.items.map((i) => `${i.title} [${i.id.slice(0, 8)} sesonger=${i.childCount}]`).join(', ') || '–'}`);
  if (!hit) return null;
  showId = hit.id;
  const d = (await api(`/api/items/${hit.id}`)).data;
  const kids = (await api(`/api/items/${hit.id}/children`)).data;
  log(`  ${d.title}: tmdb=${d.externalIds.tmdb} seasons=${d.seasons?.length ?? 'null'} children=${kids.map((k) => `${k.title}(${k.childCount})`).join(', ') || '–'}`);
  if (!d.seasons?.length) {
    // Dump once after two minutes as well, so a timeout later still shows how Jellyfin looked early on
    if (!dumpedEarly && Date.now() - showT0 > 120_000) {
      dumpedEarly = true;
      await dumpEngineItem(hit.id, 'Breaking Bad uten sesonger');
    }
    return null;
  }
  const eps = (await api(`/api/items/${d.seasons[0].id}/children`)).data;
  log(`  episoder i ${d.seasons[0].title}: ${eps.length} ep1="${eps[0]?.title}"`);
  return eps.length && d.externalIds.tmdb ? { d, eps } : null;
}, 600_000, 10_000).catch(async (e) => {
  if (showId) await dumpEngineItem(showId, 'Breaking Bad');
  throw e;
});
assert(show.eps.length === 2, `2 episoder i sesong 1 (${show.eps.map((e) => e.title).join(', ')})`);
assert(show.d.externalIds.tmdb === 1396, `serien matchet TMDB 1396 (${show.d.externalIds.tmdb})`);
assert(show.eps[0].seasonNumber === 1 && show.eps[0].episodeNumber === 1, 'S01E01');
assert(!!show.d.nextUp && show.eps.some((e) => e.id === show.d.nextUp.id), `«Spill av» peker på en episode (${show.d.nextUp?.title})`);
{
  // Jellyfin's own series queries must work too (not only Skjold's fallback): no series grouping, keys line up
  const dbg = (await api(`/api/engine/debug/item/${show.d.id}`)).data;
  const shows = (dbg.libraries ?? []).filter((l) => l.CollectionType === 'tvshows');
  assert(shows.length && shows.every((l) => l.EnableAutomaticSeriesGrouping === false), `EnableAutomaticSeriesGrouping av (${shows.map((l) => `${l.Name}=${l.EnableAutomaticSeriesGrouping}`).join(', ')})`);
  const seasons = dbg['/Shows/{id}/Seasons (bruker)']?.total ?? 0;
  const episodes = dbg['/Shows/{id}/Episodes (bruker)']?.total ?? 0;
  if (!(seasons >= 1 && episodes >= 2)) await dumpEngineItem(show.d.id, 'Breaking Bad');
  assert(seasons >= 1 && episodes >= 2, `Jellyfin /Shows/{id}/Seasons=${seasons} /Shows/{id}/Episodes=${episodes}`);
}

// ---- Identify search (needs internet access to TMDB) ----
if (!process.env.E2E_OFFLINE) {
const candidates = (await api(`/api/items/${matrix.id}/identify?q=${encodeURIComponent('The Matrix')}&year=1999`)).data;
assert(Array.isArray(candidates) && candidates.length > 0, `identify gir kandidater (${candidates.length})`);
assert(candidates.some((c) => c.tmdbId === 603), 'kandidatene inneholder TMDB 603');
const byLink = (await api(`/api/items/${matrix.id}/identify?q=${encodeURIComponent('https://www.themoviedb.org/movie/603-the-matrix')}`)).data;
assert(byLink.some((c) => c.tmdbId === 603), 'identify med limt inn TMDB-lenke');
}

// ---- Home ----
const home = (await api('/api/home')).data;
assert(home.recentMovies.some((m) => m.id === matrix.id), 'Hjem: nylig lagt til filmer');

// ---- Playback (HLS through Skjold) ----
const pb = (await api(`/api/items/${matrix.id}/playback`, {
  method: 'POST',
  body: { device: { name: 'web', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac', 'mp3'] } },
})).data;
assert(pb.isHls && pb.url.startsWith('/api/engine/s/'), `avspilling via HLS-proxy (${pb.method}: ${pb.transcodeReasons.join(', ')})`);
assert(!/api_?key/i.test(pb.url), 'ingen API-nøkkel i klient-URL');
const master = await (await fetch(base + pb.url)).text();
assert(master.startsWith('#EXTM3U') && !/api_?key/i.test(master), 'master.m3u8 uten nøkkel');
const dir = pb.url.split('?')[0].replace(/\/[^/]*$/, '');
const variant = master.split('\n').find((l) => l && !l.startsWith('#'));
const media = await (await fetch(`${base}${dir}/${variant}`)).text();
const seg = media.split('\n').find((l) => l && !l.startsWith('#'));
const segRes = await fetch(`${base}${dir}/${seg}`);
const segBytes = (await segRes.arrayBuffer()).byteLength;
assert(segRes.status === 200 && segBytes > 1000, `første segment ${segRes.status} (${segBytes} byte)`);
await api('/api/playback/progress', { method: 'POST', body: { itemId: matrix.id, sessionId: pb.sessionId, position: 3, paused: false, event: 'start' } });
await api('/api/playback/progress', { method: 'POST', body: { itemId: matrix.id, sessionId: pb.sessionId, position: 4, paused: true, event: 'stop' } });
await api(`/api/hls/${pb.sessionId}`, { method: 'DELETE' });

// ---- Seeking, trickplay and intro markers on the episodes (engine.yml makes them with scripts/test-media.mjs:
// 240 s, the same 30 s intro at 8 s / 25 s, the same 40 s credits at the end) ----
const { checkSeeking, IOS } = await import('./seek-check.mjs');
const apiWithToken = Object.assign((p, o) => api(p, o), { get token() { return token; } });
for (const quality of ['original', '480p-1']) {
  await checkSeeking({ base, api: apiWithToken, ok: assert, log, itemId: show.eps[0].id, device: IOS, quality, label: show.eps[0].title });
}

const playbackOf = async (id) => {
  const r = (await api(`/api/items/${id}/playback`, { method: 'POST', body: { device: IOS } })).data;
  await api(`/api/hls/${r.sessionId}`, { method: 'DELETE', allowError: true });
  return r;
};
const tp = await until('trickplay for episoden (Jellyfin)', async () => (await playbackOf(show.eps[0].id)).trickplay, 600_000, 10_000);
assert(tp.count >= Math.floor(show.eps[0].runtime / tp.interval) - 1 && tp.columns > 0 && tp.rows > 0, `trickplay: ${tp.count} bilder à ${tp.width}×${tp.height}, ${tp.columns}×${tp.rows} per ark, hvert ${tp.interval} s`);
const sheet = await fetch(base + tp.sheetUrl.replace('{index}', '0'));
const sheetBytes = (await sheet.arrayBuffer()).byteLength;
assert(sheet.status === 200 && /^image\/jpeg/.test(sheet.headers.get('content-type') ?? '') && sheetBytes > 1000, `trickplay-ark 0 → ${sheet.status} ${sheet.headers.get('content-type')} (${sheetBytes} byte)`);

for (const [i, ep] of show.eps.slice(0, 2).entries()) {
  const want = 8 + i * 17;
  const intro = await until(`intro funnet i ${ep.title} (Skjolds egen gjenkjenning)`, async () => {
    const segs = (await playbackOf(ep.id)).segments ?? [];
    return segs.find((x) => x.type === 'intro') ?? null;
  }, 600_000, 10_000);
  assert(Math.abs(intro.start - want) <= 1.5 && Math.abs(intro.end - (want + 30)) <= 1.5, `intro ${intro.start.toFixed(2)}–${intro.end.toFixed(2)} s (ventet ${want}–${want + 30} ±1,5)`);
}
const markers = (await api('/api/admin/markers')).data;
assert(markers.supported && markers.shows.some((x) => x.intro >= 2), `Hopp-over-markører: ${markers.shows.map((x) => `${x.title} intro ${x.intro}/${x.episodes}`).join(', ')}`);

// ---- Plugins ----
const installed = (await api('/api/plugins')).data;
assert(installed.length > 0, `installerte plugins (${installed.map((p) => p.name).join(', ')})`);
const repos = (await api('/api/plugins/repositories')).data;
assert(repos.some((r) => /repo\.jellyfin\.org/.test(r.url)), 'offisielt repositorium');
if (!process.env.E2E_OFFLINE) {
const catalog = await until('pluginkatalogen er ikke tom', async () => {
  const c = (await api('/api/plugins/catalog')).data;
  return c.length ? c : null;
}, 120_000);
log(`  katalog: ${catalog.length} plugins, f.eks. ${catalog.slice(0, 5).map((p) => p.name).join(', ')}`);
}

log('ALT OK');
