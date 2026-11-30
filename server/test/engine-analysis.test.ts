// Jellyfin mode: Skjold's own intro/credits detection (engine/jellyfin/analysis.ts), segment merging and HLS proxy helpers.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-analysis-test-'));

const { markerKinds, seasonSignature, chaptersOf } = await import('../src/engine/jellyfin/analysis.js');
const { detectEpisodes } = await import('../src/segments/detect.js');
const { POINT } = await import('../src/segments/fingerprint.js');
const { segmentsFor } = await import('../src/engine/jellyfin/items.js');
const { stripKeys, trickplayFor } = await import('../src/engine/jellyfin/playback.js');
const { encodingPatch, hwDeviceMissing } = await import('../src/engine/jellyfin/settingsSync.js');
const { setTarget } = await import('../src/engine/jellyfin/client.js');
const { run } = await import('../src/db.js');
const { getSettings } = await import('../src/settings.js');

function rand(seed: number) {
  let s = seed >>> 0;
  return () => (s = (Math.imul(s, 1664525) + 1013904223) >>> 0);
}
const series = (seconds: number, seed: number) => {
  const r = rand(seed);
  return Array.from({ length: Math.round(seconds / POINT) }, () => r());
};

test('marker kinds follow «Intromarkører» / «Rulletekstmarkører»', () => {
  const s = { introMarkersMode: 'scheduledAndAdded', creditsMarkersMode: 'scheduled', segmentDetection: true };
  assert.deepEqual(markerKinds(s, 'added'), { intro: true, credits: false });
  assert.deepEqual(markerKinds(s, 'scheduled'), { intro: true, credits: true });
  assert.deepEqual(markerKinds({ ...s, creditsMarkersMode: 'never' }, 'scheduled'), { intro: true, credits: false });
  assert.deepEqual(markerKinds({ ...s, segmentDetection: false }, 'scheduled'), { intro: false, credits: false });
});

test('season signature changes with files and kinds, not with order', () => {
  const k = { intro: true, credits: true };
  const a = seasonSignature([{ id: 'a', size: 1 }, { id: 'b', size: 2 }], k);
  assert.equal(a, seasonSignature([{ id: 'b', size: 2 }, { id: 'a', size: 1 }], k));
  assert.notEqual(a, seasonSignature([{ id: 'a', size: 1 }, { id: 'b', size: 3 }], k)); // file replaced
  assert.notEqual(a, seasonSignature([{ id: 'a', size: 1 }, { id: 'b', size: 2 }, { id: 'c', size: 9 }], k)); // episode added
  assert.notEqual(a, seasonSignature([{ id: 'a', size: 1 }, { id: 'b', size: 2 }], { intro: true, credits: false }));
});

test('Jellyfin chapters get end times', () => {
  const c = chaptersOf([{ StartPositionTicks: 900_000_000, Name: 'Intro' }, { StartPositionTicks: 0, Name: 'Kold åpning' }], 1200);
  assert.deepEqual(c, [{ start: 0, end: 90, title: 'Kold åpning' }, { start: 90, end: 1200, title: 'Intro' }]);
  assert.deepEqual(chaptersOf(null, 10), []);
});

test('detectEpisodes: shared intro at different offsets and shared credits (Jellyfin items, no database)', async () => {
  const intro = series(30, 777);
  const credits = series(40, 999);
  const duration = 1500;
  // start region = first 600 s, end region = last 360 s (computeFingerprint)
  const offsets = [60, 95, 12];
  const start = offsets.map((o, i) => [...series(o, 10 + i), ...intro, ...series(600 - o - 30, 20 + i)]);
  const end = offsets.map((_, i) => [...series(320, 30 + i), ...credits]);
  const eps = offsets.map((_, i) => ({ id: `ep${i}`, sourceId: `ms${i}`, path: '/dev/null', duration, chapters: [] }));
  const getFp = async (ep: { id: string }, region: 'start' | 'end') => {
    const i = Number(ep.id.slice(2));
    return region === 'start' ? { data: Uint32Array.from(start[i]!), start: 0 } : { data: Uint32Array.from(end[i]!), start: duration - 360 };
  };
  const r = await detectEpisodes(eps, { intro: true, credits: true }, getFp);
  offsets.forEach((o, i) => {
    const segs = r.get(`ep${i}`)!;
    const it = segs.find((s) => s.type === 'intro')!;
    const cr = segs.find((s) => s.type === 'credits')!;
    assert.ok(it && Math.abs(it.start - o) < 1.5 && Math.abs(it.end - (o + 30)) < 1.5, `ep${i} intro ${it?.start}–${it?.end} (ventet ${o}–${o + 30})`);
    assert.ok(cr && Math.abs(cr.start - (duration - 40)) < 1.5 && cr.end === duration, `ep${i} credits ${cr?.start}–${cr?.end}`);
  });
  // Intro only: no credits
  const onlyIntro = await detectEpisodes(eps, { intro: true, credits: false }, getFp);
  assert.ok([...onlyIntro.values()].every((s) => !s.some((x) => x.type === 'credits')));
});

test('segmentsFor: Jellyfin segments win per kind, Skjold detection fills in, manual overrides win over both', async () => {
  const item = 'a'.repeat(32);
  const srv = http.createServer((req, res) => {
    res.setHeader('Content-Type', 'application/json');
    if (req.url?.startsWith(`/MediaSegments/${item}`)) {
      res.end(JSON.stringify({ Items: [{ Id: 'jf1', Type: 'Intro', StartTicks: 50_000_000, EndTicks: 350_000_000 }] }));
    } else res.end(JSON.stringify({ Items: [] }));
  });
  await new Promise<void>((r) => srv.listen(0, '127.0.0.1', () => r()));
  setTarget({ url: `http://127.0.0.1:${(srv.address() as any).port}`, apiKey: 'k' });
  try {
    const now = new Date().toISOString();
    run('INSERT INTO jf_segments (item_id, id, type, start, "end", created_at, source) VALUES (?, ?, ?, ?, ?, ?, ?)', item, 'd1', 'intro', 1, 31, now, 'detected');
    run('INSERT INTO jf_segments (item_id, id, type, start, "end", created_at, source) VALUES (?, ?, ?, ?, ?, ?, ?)', item, 'd2', 'credits', 1300, 1400, now, 'detected');
    const merged = await segmentsFor(item);
    assert.deepEqual(merged.map((s) => [s.type, s.start, s.end, s.source]), [['intro', 5, 35, 'detected'], ['credits', 1300, 1400, 'detected']]);
    assert.equal(merged[0]!.id, 'jf1'); // Jellyfin's own intro, not Skjold's
    // Manual override: only manual rows
    run('INSERT INTO jf_segments (item_id, id, type, start, "end", created_at) VALUES (?, ?, ?, ?, ?, ?)', item, 'm1', 'intro', 2, 40, now);
    run('INSERT INTO jf_segment_overrides (item_id, updated_at) VALUES (?, ?)', item, now);
    assert.deepEqual((await segmentsFor(item)).map((s) => [s.id, s.source]), [['m1', 'manual']]);
  } finally {
    setTarget(null);
    srv.close();
  }
});

test('playlist keys are stripped without breaking quoted URIs (trickplay image stream)', () => {
  const line = '#EXT-X-IMAGE-STREAM-INF:BANDWIDTH=4844,RESOLUTION=320x180,CODECS="jpeg",URI="Trickplay/320/tiles.m3u8?MediaSourceId=abc&ApiKey=secret"';
  assert.equal(stripKeys(line), '#EXT-X-IMAGE-STREAM-INF:BANDWIDTH=4844,RESOLUTION=320x180,CODECS="jpeg",URI="Trickplay/320/tiles.m3u8?MediaSourceId=abc"');
  assert.equal(stripKeys('main.m3u8?api_key=x&DeviceId=d'), 'main.m3u8?DeviceId=d');
  assert.equal(stripKeys('hls1/main/0.mp4?DeviceId=d&ApiKey=x'), 'hls1/main/0.mp4?DeviceId=d');
});

test('Jellyfin never throttles the transcoder (seeking), whatever the builtin buffer says', () => {
  assert.equal(encodingPatch({ ...getSettings(), throttleBufferSec: 60 }, true).EnableThrottling, false);
});

test('trickplay info: Jellyfin tile layout, sheet URL names the source that has the sheets', () => {
  const info = { Width: 320, Height: 180, TileWidth: 10, TileHeight: 10, ThumbnailCount: 72, Interval: 10000 };
  const d = { Id: 'a'.repeat(32), Trickplay: { ['a'.repeat(32)]: { '320': info } } };
  assert.deepEqual(trickplayFor(d, 'a'.repeat(32)), {
    interval: 10, width: 320, height: 180, columns: 10, rows: 10, count: 72, sheetUrl: `/api/trickplay/${'a'.repeat(32)}/320/{index}.jpg`,
  });
  // Another version without sheets of its own: fall back to the item's sheets – and their URL
  assert.equal(trickplayFor(d, 'b'.repeat(32))!.sheetUrl, `/api/trickplay/${'a'.repeat(32)}/320/{index}.jpg`);
  assert.equal(trickplayFor({ Id: 'c'.repeat(32) }, 'c'.repeat(32)), null);
});

test('hardware acceleration without its device is detected (black picture otherwise)', () => {
  const base = getSettings();
  assert.equal(hwDeviceMissing({ ...base, hwAccel: 'none' }, () => false), null);
  assert.equal(hwDeviceMissing({ ...base, hwAccel: 'vaapi', vaapiDevice: '/dev/dri/renderD128' }, () => false), '/dev/dri/renderD128');
  assert.equal(hwDeviceMissing({ ...base, hwAccel: 'qsv', vaapiDevice: '/dev/dri/renderD128' }, () => true), null);
  assert.equal(hwDeviceMissing({ ...base, hwAccel: 'nvenc' }, (p) => p !== '/dev/nvidia0'), '/dev/nvidia0');
});

test('missing media file: a renamed folder next to it is suggested', async () => {
  const { lookAlike } = await import('../src/engine/jellyfin/missingFile.js');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-missing-'));
  fs.mkdirSync(path.join(root, 'Gran Torino (2008)'));
  fs.mkdirSync(path.join(root, 'Gravity (2013)'));
  assert.equal(lookAlike(path.join(root, 'Gran Torino (2008) [1080p]')), path.join(root, 'Gran Torino (2008)'));
  assert.equal(lookAlike(path.join(root, 'Heat (1995)')), null);
  fs.rmSync(root, { recursive: true, force: true });
});
