#!/usr/bin/env node
// Seeking through Skjold's HLS proxy (Jellyfin engine) and direct play, checked like AVPlayer would use it:
// master → variant playlist (VOD, all segments) → fMP4 init + a segment near the end (decoded with ffprobe, timestamps
// where the playlist says) → a segment near the start again (out of order) → a burst of abandoned requests (player seeks
// that are cancelled right away) followed by the one that counts, which must not wait for the abandoned ones.
//
//   node server/scripts/seek-check.mjs <base> <user> <password> [itemId …]
//
// Without item ids it checks every movie and the first episodes. Used by engine-e2e.mjs as a module too.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

export const IOS = { name: 'ios', containers: ['mp4', 'm4v', 'mov'], videoCodecs: ['h264', 'hevc'], audioCodecs: ['aac', 'ac3', 'eac3', 'mp3', 'flac', 'alac'], supportsHdr: false };
export const WEB = { name: 'web', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac', 'mp3'] };

const hasFfprobe = () => spawnSync(process.env.FFPROBE ?? 'ffprobe', ['-version'], { stdio: 'ignore' }).status === 0;

/** First video start time of an fMP4 init + segment (or a TS segment) – null without ffprobe. */
function probeStart(bytes) {
  if (!hasFfprobe()) return null;
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-seek-')), 'seg');
  fs.writeFileSync(f, bytes);
  const r = spawnSync(process.env.FFPROBE ?? 'ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'frame=pts_time', '-read_intervals', '%+#3', '-of', 'csv=p=0', f], { encoding: 'utf8' });
  fs.rmSync(path.dirname(f), { recursive: true, force: true });
  if (r.status !== 0) throw new Error(`ffprobe kunne ikke dekode segmentet: ${r.stderr.slice(0, 300)}`);
  const t = r.stdout.split('\n').map((l) => parseFloat(l)).filter((x) => Number.isFinite(x));
  if (!t.length) throw new Error('ffprobe fant ingen videobilder i segmentet');
  return Math.min(...t);
}

/**
 * Playback + seeking checks for one item. `api(path, opts)` returns { status, data } (JSON); `ok(cond, msg)` asserts.
 * Returns a summary object.
 */
export async function checkSeeking({ base, api, ok, log = console.log, itemId, device = IOS, quality = 'original', label = itemId }) {
  const pb = (await api(`/api/items/${itemId}/playback`, { method: 'POST', body: { quality, startPosition: 0, burnSubtitles: false, device } })).data;
  const tag = `${label} [${pb.method}${quality !== 'original' ? ` ${quality}` : ''}]`;
  try {
    if (!pb.isHls) {
      // Direct play: AVPlayer needs byte ranges
      const tok = pb.url.includes('?') ? '&' : '?';
      const u = `${base}${pb.url}${tok}token=${encodeURIComponent(api.token ?? '')}`;
      const head = await fetch(u, { headers: { Range: 'bytes=0-1' } });
      await head.arrayBuffer();
      const size = Number((head.headers.get('content-range') ?? '').split('/')[1]);
      ok(head.status === 206 && head.headers.get('accept-ranges') === 'bytes' && size > 0, `${tag}: Range 0-1 → ${head.status}, ${head.headers.get('content-range')}`);
      const tail = await fetch(u, { headers: { Range: `bytes=${size - 1000}-` } });
      const tb = await tail.arrayBuffer();
      ok(tail.status === 206 && tb.byteLength === 1000 && tail.headers.get('content-length') === '1000', `${tag}: Range mot slutten → ${tail.status} (${tb.byteLength} byte)`);
      return { method: pb.method };
    }
    const dir = base + pb.url.split('?')[0].replace(/\/[^/]*$/, '/');
    const master = await (await fetch(base + pb.url)).text();
    ok(master.startsWith('#EXTM3U') && !/api_?key/i.test(master), `${tag}: master.m3u8 uten nøkkel`);
    ok(master.split('\n').filter((l) => l.startsWith('#') && l.includes('URI="')).every((l) => (l.match(/"/g) ?? []).length % 2 === 0), `${tag}: hele anførselstegn i master (URI="…")`);
    const variant = master.split('\n').find((l) => l && !l.startsWith('#'));
    const media = await (await fetch(dir + variant)).text();
    const lines = media.split('\n');
    ok(lines.includes('#EXT-X-PLAYLIST-TYPE:VOD') && lines.includes('#EXT-X-ENDLIST'), `${tag}: VOD-spilleliste med ENDLIST`);
    const segs = [];
    let t = 0;
    for (let i = 0; i < lines.length; i++) {
      const m = /^#EXTINF:([\d.]+)/.exec(lines[i]);
      if (m) {
        segs.push({ start: t, dur: Number(m[1]), uri: lines[i + 1] });
        t += Number(m[1]);
      }
    }
    ok(segs.length >= 3 && Math.abs(t - pb.duration) < Math.max(2, pb.duration * 0.01), `${tag}: ${segs.length} segmenter, ${t.toFixed(1)} s (varighet ${pb.duration.toFixed(1)} s)`);
    const init = /#EXT-X-MAP:URI="([^"]+)"/.exec(media)?.[1];
    const initBytes = init ? Buffer.from(await (await fetch(dir + init)).arrayBuffer()) : Buffer.alloc(0);
    const get = async (i) => {
      const t0 = Date.now();
      const r = await fetch(dir + segs[i].uri);
      const b = Buffer.from(await r.arrayBuffer());
      return { status: r.status, bytes: b, ms: Date.now() - t0 };
    };
    // Far ahead: a segment near the end, first request in this session
    const far = Math.max(1, segs.length - 2);
    const a = await get(far);
    ok(a.status === 200 && a.bytes.length > 1000, `${tag}: segment ${far}/${segs.length} rett mot slutten → ${a.status} (${a.bytes.length} byte, ${a.ms} ms)`);
    const startFar = probeStart(Buffer.concat([initBytes, a.bytes]));
    const slack = Math.max(12, ...segs.map((s) => s.dur)) ; // a restarted transcode begins at the keyframe before the position
    if (startFar !== null) ok(Math.abs(startFar - segs[far].start) <= slack, `${tag}: segment ${far} dekoder og starter på ${startFar.toFixed(2)} s (spillelisten: ${segs[far].start.toFixed(2)} s)`);
    // Out of order: back near the start
    const b = await get(1);
    ok(b.status === 200 && b.bytes.length > 1000, `${tag}: segment 1 etterpå (bakover) → ${b.status} (${b.ms} ms)`);
    const startB = probeStart(Buffer.concat([initBytes, b.bytes]));
    if (startB !== null) ok(Math.abs(startB - segs[1].start) <= slack, `${tag}: segment 1 starter på ${startB.toFixed(2)} s`);
    // Abandoned requests (a player seeking several times in a row) must not delay the request that counts
    const single = (await get(Math.floor(segs.length * 0.1))).ms; // reference: one restart
    const picks = [0.2, 0.35, 0.5, 0.65].map((f) => Math.floor(segs.length * f)).filter((i, k, arr) => i > 1 && arr.indexOf(i) === k);
    const pending = picks.map(async (i) => {
      const c = new AbortController();
      setTimeout(() => c.abort(), 120);
      await fetch(dir + segs[i].uri, { signal: c.signal }).then((r) => r.arrayBuffer()).catch(() => null);
    });
    await new Promise((r) => setTimeout(r, 150));
    const last = Math.floor(segs.length * 0.8);
    const c = await get(last);
    await Promise.all(pending);
    ok(c.status === 200, `${tag}: segment ${last} etter ${picks.length} avbrutte forespørsler → ${c.status} (${c.ms} ms, én omstart ≈ ${single} ms)`);
    return { method: pb.method, segments: segs.length, burstMs: c.ms, singleMs: single };
  } finally {
    await api(`/api/hls/${pb.sessionId}`, { method: 'DELETE', allowError: true }).catch(() => undefined);
  }
}

// ---------- CLI ----------
if (import.meta.url === `file://${process.argv[1]}`) {
  const [base0, user, password, ...ids] = process.argv.slice(2);
  if (!base0 || !user || !password) {
    console.error('Bruk: seek-check.mjs <base> <bruker> <passord> [itemId …]');
    process.exit(2);
  }
  const base = base0.replace(/\/$/, '');
  let failed = 0;
  const api = async (p, opts = {}) => {
    const res = await fetch(base + p, {
      method: opts.method ?? 'GET',
      headers: { ...(api.token ? { Authorization: `Bearer ${api.token}` } : {}), ...(opts.body ? { 'Content-Type': 'application/json' } : {}) },
      body: opts.body ? JSON.stringify(opts.body) : undefined,
    });
    const text = await res.text();
    let data = text;
    try {
      data = JSON.parse(text);
    } catch {
      /* not json */
    }
    if (!res.ok && !opts.allowError) throw new Error(`${opts.method ?? 'GET'} ${p} → ${res.status}: ${text.slice(0, 300)}`);
    return { status: res.status, data };
  };
  const ok = (cond, msg) => {
    console.log(`${cond ? '✓' : '✗'} ${msg}`);
    if (!cond) failed++;
  };
  api.token = (await api('/api/auth/login', { method: 'POST', body: { username: user, password } })).data.token;
  let items = ids.map((id) => ({ id, title: id }));
  if (!items.length) {
    const movies = (await api('/api/items?type=movie&limit=20')).data.items;
    const shows = (await api('/api/items?type=show&limit=1')).data.items;
    items = movies.map((m) => ({ id: m.id, title: m.title }));
    if (shows[0]) {
      const d = (await api(`/api/items/${shows[0].id}`)).data;
      const eps = d.seasons?.[0] ? (await api(`/api/items/${d.seasons[0].id}/children`)).data : [];
      if (eps[0]) items.push({ id: eps[0].id, title: eps[0].title });
    }
  }
  if (!hasFfprobe()) console.log('(ffprobe mangler – segmentene dekodes ikke)');
  for (const it of items) {
    for (const [device, quality] of [[IOS, 'original'], [IOS, '480p-1']]) {
      try {
        await checkSeeking({ base, api, ok, itemId: it.id, device, quality, label: it.title });
      } catch (e) {
        ok(false, `${it.title}: ${e.message}`);
      }
    }
  }
  console.log(failed ? `${failed} feil` : 'ALT OK');
  process.exit(failed ? 1 : 0);
}
