// Mock Sonarr + Radarr (v3 API) for tests and local UI checks.
// Run standalone: `npx tsx test/helpers/mockArr.ts [sonarrPort] [radarrPort]` – API key "sonarr-key" / "radarr-key".
import http from 'node:http';
import zlib from 'node:zlib';
import type { AddressInfo } from 'node:net';
import { pathToFileURL } from 'node:url';

const CRC = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (b: Buffer) => {
  let c = 0xffffffff;
  for (const x of b) c = CRC[(c ^ x) & 0xff]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
const chunk = (type: string, data: Buffer) => {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
};
const hsl = (h: number, s: number, l: number) => {
  const a = s * Math.min(l, 1 - l);
  const f = (n: number) => {
    const k = (n + h / 30) % 12;
    return Math.round(255 * (l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1))));
  };
  return [f(0), f(8), f(4)] as const;
};
/** Placeholder artwork: a diagonal two-colour gradient with a soft light disc (poster 2:3, fanart 16:9). */
export function artPng(seed: number, w = 300, h = 450) {
  const h1 = (seed * 67) % 360;
  const h2 = (h1 + 48) % 360;
  const rows: Buffer[] = [];
  const cx = w * 0.68;
  const cy = h * 0.3;
  const r = Math.min(w, h) * 0.42;
  for (let y = 0; y < h; y++) {
    const row = Buffer.alloc(1 + w * 3);
    for (let x = 0; x < w; x++) {
      const t = (x / w + y / h) / 2;
      const [r1, g1, b1] = hsl(h1, 0.55, 0.42 - t * 0.22);
      const [r2, g2, b2] = hsl(h2, 0.6, 0.2);
      const d = Math.hypot(x - cx, y - cy) / r;
      const glow = d < 1 ? (1 - d) * 0.35 : 0;
      const fade = Math.max(0, (y / h - 0.55) / 0.45) * 0.7;
      const mix = (a: number, b: number) => Math.max(0, Math.min(255, Math.round((a * (1 - t) + b * t) * (1 - fade) + 255 * glow)));
      row[1 + x * 3] = mix(r1, r2);
      row[2 + x * 3] = mix(g1, g2);
      row[3 + x * 3] = mix(b1, b2);
    }
    rows.push(row);
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0);
  ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8;
  ihdr[9] = 2;
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(Buffer.concat(rows))), chunk('IEND', Buffer.alloc(0))]);
}
const artCache = new Map<string, Buffer>();
const art = (kind: string, id: number, fanart: boolean) => {
  const k = `${kind}:${id}:${fanart}`;
  let b = artCache.get(k);
  if (!b) artCache.set(k, (b = fanart ? artPng(id + (kind === 'radarr' ? 7 : 0), 480, 270) : artPng(id + (kind === 'radarr' ? 7 : 0))));
  return b;
};

export const dayOffset = (n: number, hour = 20) => {
  const d = new Date();
  d.setUTCHours(hour, 0, 0, 0);
  d.setUTCDate(d.getUTCDate() + n);
  return d;
};
export const ymd = (n: number) => dayOffset(n).toISOString().slice(0, 10);

interface Call {
  method: string;
  path: string;
  query: Record<string, string>;
  body: any;
}

function base(kind: 'sonarr' | 'radarr', apiKey: string) {
  const calls: Call[] = [];
  const handlers: ((c: Call, res: http.ServerResponse) => boolean | void)[] = [];
  const server = http.createServer(async (req, res) => {
    const chunks: Buffer[] = [];
    for await (const c of req) chunks.push(c as Buffer);
    let body: any = undefined;
    try {
      body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : undefined;
    } catch {
      body = undefined;
    }
    const url = new URL(req.url ?? '/', 'http://x');
    const call: Call = { method: req.method ?? 'GET', path: url.pathname, query: Object.fromEntries(url.searchParams), body };
    if (req.headers['x-api-key'] !== apiKey) {
      res.writeHead(401, { 'content-type': 'application/json' });
      return res.end(JSON.stringify({ error: 'Unauthorized' }));
    }
    calls.push(call);
    const mc = url.pathname.match(/^\/api\/v3\/mediacover\/(\d+)\/(\w+)/);
    if (mc) {
      res.writeHead(200, { 'content-type': 'image/png' });
      return res.end(art(kind, Number(mc[1]), mc[2] === 'fanart'));
    }
    for (const h of handlers) if (h(call, res) !== false && res.writableEnded) return;
    res.writeHead(404, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ message: 'NotFound' }));
  });
  const json = (res: http.ServerResponse, data: unknown, status = 200) => {
    res.writeHead(status, { 'content-type': 'application/json' });
    res.end(data === undefined ? '' : JSON.stringify(data));
  };
  return { kind, calls, handlers, server, json, url: '' };
}

export async function startMockSonarr(port = 0, apiKey = 'sonarr-key') {
  const m = base('sonarr', apiKey);
  const images = (id: number) => [
    { coverType: 'poster', url: `/MediaCover/${id}/poster.jpg`, remoteUrl: `https://artworks.thetvdb.com/banners/posters/${id}.jpg` },
    { coverType: 'fanart', url: `/MediaCover/${id}/fanart.jpg`, remoteUrl: `https://artworks.thetvdb.com/banners/fanart/${id}.jpg` },
  ];
  const state = {
    series: [
      {
        id: 7, title: 'Vinterhavn', year: 2024, tvdbId: 81189, tmdbId: 1396, imdbId: 'tt0903747', network: 'NRK1', status: 'continuing', monitored: true,
        certification: 'TV-14', overview: 'En havneby i nord skjuler mer enn vinteren.', seriesType: 'standard', qualityProfileId: 1,
        seasons: [
          { seasonNumber: 1, monitored: true, statistics: { episodeFileCount: 3, episodeCount: 3, totalEpisodeCount: 3, percentOfEpisodes: 100 } },
          { seasonNumber: 2, monitored: true, statistics: { episodeFileCount: 0, episodeCount: 2, totalEpisodeCount: 3, percentOfEpisodes: 0 } },
        ],
        statistics: { seasonCount: 2, episodeFileCount: 3, episodeCount: 5, totalEpisodeCount: 6, percentOfEpisodes: 60 },
        images: images(7),
      },
      {
        id: 8, title: 'Kystvakten', year: 2022, tvdbId: 70001, tmdbId: 7001, network: 'TV 2', status: 'continuing', monitored: true, certification: 'TV-PG',
        overview: 'Redningsdramaer langs kysten.', seriesType: 'standard',
        seasons: [{ seasonNumber: 1, monitored: true, statistics: { episodeFileCount: 0, episodeCount: 1, totalEpisodeCount: 2 } }],
        statistics: { seasonCount: 1, episodeFileCount: 0, episodeCount: 1, totalEpisodeCount: 2, percentOfEpisodes: 0 },
        images: images(8),
      },
    ] as any[],
    episodes: [] as any[],
    queue: [] as any[],
    lookupExtra: [
      {
        title: 'Nordlys', year: 2026, tvdbId: 90001, tmdbId: 5001, network: 'NRK1', status: 'continuing', certification: 'TV-14', overview: 'Ny serie om nordlysjegerne.',
        seasons: [{ seasonNumber: 1, monitored: false }, { seasonNumber: 2, monitored: false }],
        images: [{ coverType: 'poster', remoteUrl: 'https://artworks.thetvdb.com/banners/posters/90001.jpg' }],
        remotePoster: 'https://artworks.thetvdb.com/banners/posters/90001.jpg',
      },
    ] as any[],
    nextId: 100,
    nextEp: 5000,
  };
  const ep = (id: number, seriesId: number, s: number, e: number, title: string, air: Date, hasFile: boolean, monitored = true) => ({
    id, seriesId, seasonNumber: s, episodeNumber: e, title, airDate: air.toISOString().slice(0, 10), airDateUtc: air.toISOString(), hasFile, monitored,
    overview: `${title} – episode ${e}.`,
  });
  state.episodes.push(
    ep(1001, 7, 1, 1, 'Isen legger seg', dayOffset(-60), true),
    ep(1002, 7, 1, 2, 'Fyrlykta', dayOffset(-53), true),
    ep(1003, 7, 1, 3, 'Storm', dayOffset(-46), true),
    ep(1004, 7, 2, 1, 'Tilbake', dayOffset(-1), false),
    ep(1005, 7, 2, 2, 'Under isen', dayOffset(0, 21), false),
    ep(1006, 7, 2, 3, 'Morgengry', dayOffset(2, 21), false),
    ep(2001, 8, 1, 1, 'Mayday', dayOffset(-3, 19), false, true),
    ep(2002, 8, 1, 2, 'Tåke', dayOffset(4, 19), false, true),
  );
  state.queue.push({
    id: 501, seriesId: 7, episodeId: 1005, title: 'Vinterhavn.S02E02.1080p.WEB.h264', size: 2_000_000_000, sizeleft: 840_000_000, timeleft: '00:12:30',
    estimatedCompletionTime: new Date(Date.now() + 750_000).toISOString(), status: 'downloading', trackedDownloadStatus: 'ok', trackedDownloadState: 'downloading',
    quality: { quality: { id: 3, name: 'WEBDL-1080p' } }, downloadClient: 'qBittorrent', protocol: 'torrent',
  });
  const withSeries = (e: any) => ({ ...e, series: state.series.find((s) => s.id === e.seriesId) });

  m.handlers.push((c, res) => {
    const p = c.path;
    if (p === '/api/v3/system/status') return m.json(res, { appName: 'Sonarr', version: '3.0.10.1567' });
    if (p === '/api/v3/qualityprofile') return m.json(res, [{ id: 1, name: 'HD-1080p' }, { id: 4, name: 'Ultra-HD' }]);
    if (p === '/api/v3/rootfolder') return m.json(res, [{ id: 1, path: '/tv', freeSpace: 1_200_000_000_000 }]);
    if (p === '/api/v3/languageprofile') return m.json(res, [{ id: 1, name: 'English' }]);
    if (p === '/api/v3/series' && c.method === 'GET') return m.json(res, state.series);
    if (p === '/api/v3/series' && c.method === 'POST') {
      const id = state.nextId++;
      const s = { ...c.body, id, statistics: { episodeFileCount: 0, episodeCount: 0 }, images: images(id) };
      state.series.push(s);
      for (const season of s.seasons ?? []) {
        for (let n = 1; n <= 3; n++) state.episodes.push(ep(state.nextEp++, id, season.seasonNumber, n, `Episode ${n}`, dayOffset(-30 + n), false, !!season.monitored));
      }
      return m.json(res, s, 201);
    }
    let mm = p.match(/^\/api\/v3\/series\/(\d+)$/);
    if (mm) {
      const s = state.series.find((x) => x.id === Number(mm![1]));
      if (!s) return m.json(res, { message: 'NotFound' }, 404);
      if (c.method === 'PUT') Object.assign(s, c.body);
      return m.json(res, s, c.method === 'PUT' ? 202 : 200);
    }
    if (p === '/api/v3/series/lookup') {
      const t = String(c.query.term ?? '').toLowerCase();
      const all = [...state.series, ...state.lookupExtra];
      const hit = t.startsWith('tvdb:') ? all.filter((s) => String(s.tvdbId) === t.slice(5)) : t.startsWith('tmdb:') ? all.filter((s) => String(s.tmdbId) === t.slice(5)) : all.filter((s) => s.title.toLowerCase().includes(t));
      return m.json(res, hit.map((s) => (s.id ? s : { ...s })));
    }
    if (p === '/api/v3/episode' && c.method === 'GET') return m.json(res, state.episodes.filter((e) => e.seriesId === Number(c.query.seriesId)));
    if (p === '/api/v3/episode/monitor' && c.method === 'PUT') {
      for (const e of state.episodes) if (c.body.episodeIds.includes(e.id)) e.monitored = c.body.monitored;
      return m.json(res, [], 202);
    }
    if (p === '/api/v3/command' && c.method === 'POST') return m.json(res, { id: 1, name: c.body.name, status: 'queued' }, 201);
    if (p === '/api/v3/calendar') {
      const start = Date.parse(c.query.start!);
      const end = Date.parse(c.query.end!);
      return m.json(res, state.episodes.filter((e) => Date.parse(e.airDateUtc) >= start && Date.parse(e.airDateUtc) <= end).map(withSeries));
    }
    if (p === '/api/v3/queue' && c.method === 'GET') {
      const recs = state.queue.map((q) => ({ ...q, series: state.series.find((s) => s.id === q.seriesId), episode: state.episodes.find((e) => e.id === q.episodeId) }));
      return m.json(res, { page: 1, pageSize: 250, totalRecords: recs.length, records: recs });
    }
    mm = p.match(/^\/api\/v3\/queue\/(\d+)$/);
    if (mm && c.method === 'DELETE') {
      state.queue = state.queue.filter((q) => q.id !== Number(mm![1]));
      return m.json(res, undefined);
    }
    return false;
  });
  await new Promise<void>((r) => m.server.listen(port, '127.0.0.1', r));
  m.url = `http://127.0.0.1:${(m.server.address() as AddressInfo).port}`;
  return Object.assign(m, { state, apiKey, close: () => new Promise<void>((r) => m.server.close(() => r())) });
}

export async function startMockRadarr(port = 0, apiKey = 'radarr-key') {
  const m = base('radarr', apiKey);
  const images = (id: number) => [{ coverType: 'poster', url: `/MediaCover/${id}/poster.jpg`, remoteUrl: `https://image.tmdb.org/t/p/original/${id}.jpg` }];
  const state = {
    movies: [
      { id: 12, title: 'Fjellet', year: 2025, tmdbId: 603, imdbId: 'tt0133093', hasFile: true, monitored: true, certification: '12', runtime: 112, status: 'released', overview: 'En klatrer, et fjell og en storm.', inCinemas: dayOffset(-200).toISOString(), digitalRelease: dayOffset(-100).toISOString(), images: images(12) },
      { id: 13, title: 'Polarnatt', year: 2026, tmdbId: 604, hasFile: false, monitored: true, certification: '15', runtime: 98, status: 'inCinemas', overview: 'Seks uker uten sol.', inCinemas: dayOffset(-20).toISOString(), digitalRelease: dayOffset(3, 0).toISOString(), images: images(13) },
      { id: 14, title: 'Bamsefar', year: 2026, tmdbId: 605, hasFile: false, monitored: true, certification: 'A', runtime: 80, status: 'announced', overview: 'Familiefilm.', inCinemas: dayOffset(5, 0).toISOString(), images: images(14) },
    ] as any[],
    lookupExtra: [
      { title: 'The Matrix', year: 1999, tmdbId: 6030, imdbId: 'tt0133094', certification: 'R', runtime: 136, overview: 'Velkommen til den virkelige verden.', images: [{ coverType: 'poster', remoteUrl: 'https://image.tmdb.org/t/p/original/matrix.jpg' }], remotePoster: 'https://image.tmdb.org/t/p/original/matrix.jpg' },
    ] as any[],
    queue: [
      { id: 601, movieId: 13, title: 'Polarnatt.2026.2160p.WEB-DL', size: 8_000_000_000, sizeleft: 6_000_000_000, timeleft: '01:05:00', status: 'downloading', trackedDownloadState: 'downloading', quality: { quality: { id: 19, name: 'WEBDL-2160p' } }, downloadClient: 'SABnzbd' },
    ] as any[],
    nextId: 200,
  };
  m.handlers.push((c, res) => {
    const p = c.path;
    if (p === '/api/v3/system/status') return m.json(res, { appName: 'Radarr', version: '5.14.0.9383' });
    if (p === '/api/v3/qualityprofile') return m.json(res, [{ id: 6, name: 'HD - 720p/1080p' }, { id: 7, name: 'Ultra-HD' }]);
    if (p === '/api/v3/rootfolder') return m.json(res, [{ id: 1, path: '/movies', freeSpace: 900_000_000_000 }]);
    if (p === '/api/v3/movie' && c.method === 'GET') return m.json(res, c.query.tmdbId ? state.movies.filter((x) => String(x.tmdbId) === c.query.tmdbId) : state.movies);
    if (p === '/api/v3/movie' && c.method === 'POST') {
      const id = state.nextId++;
      const mv = { ...c.body, id, hasFile: false, images: images(id) };
      state.movies.push(mv);
      return m.json(res, mv, 201);
    }
    const mm = p.match(/^\/api\/v3\/movie\/(\d+)$/);
    if (mm) {
      const mv = state.movies.find((x) => x.id === Number(mm[1]));
      if (!mv) return m.json(res, { message: 'NotFound' }, 404);
      if (c.method === 'PUT') Object.assign(mv, c.body);
      return m.json(res, mv);
    }
    if (p === '/api/v3/movie/lookup') {
      const t = String(c.query.term ?? '').toLowerCase();
      const all = [...state.movies, ...state.lookupExtra];
      if (t === 'alle') return m.json(res, all);
      return m.json(res, t.startsWith('tmdb:') ? all.filter((x) => String(x.tmdbId) === t.slice(5)) : all.filter((x) => x.title.toLowerCase().includes(t)));
    }
    if (p === '/api/v3/command' && c.method === 'POST') return m.json(res, { id: 1, name: c.body.name, status: 'queued' }, 201);
    if (p === '/api/v3/calendar') {
      const start = Date.parse(c.query.start!);
      const end = Date.parse(c.query.end!);
      const inRange = (d?: string) => !!d && Date.parse(d) >= start && Date.parse(d) <= end;
      return m.json(res, state.movies.filter((x) => inRange(x.inCinemas) || inRange(x.digitalRelease) || inRange(x.physicalRelease)));
    }
    if (p === '/api/v3/queue' && c.method === 'GET') {
      const recs = state.queue.map((q) => ({ ...q, movie: state.movies.find((x) => x.id === q.movieId) }));
      return m.json(res, { page: 1, pageSize: 250, totalRecords: recs.length, records: recs });
    }
    const qm = p.match(/^\/api\/v3\/queue\/(\d+)$/);
    if (qm && c.method === 'DELETE') {
      state.queue = state.queue.filter((q) => q.id !== Number(qm[1]));
      return m.json(res, undefined);
    }
    return false;
  });
  await new Promise<void>((r) => m.server.listen(port, '127.0.0.1', r));
  m.url = `http://127.0.0.1:${(m.server.address() as AddressInfo).port}`;
  return Object.assign(m, { state, apiKey, close: () => new Promise<void>((r) => m.server.close(() => r())) });
}

export type MockSonarr = Awaited<ReturnType<typeof startMockSonarr>>;
export type MockRadarr = Awaited<ReturnType<typeof startMockRadarr>>;

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const s = await startMockSonarr(Number(process.argv[2] ?? 8989));
  const r = await startMockRadarr(Number(process.argv[3] ?? 7878));
  console.log(`Mock Sonarr ${s.url} (key ${s.apiKey}) · Mock Radarr ${r.url} (key ${r.apiKey})`);
}
