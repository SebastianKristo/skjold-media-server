// Avspilling gjennom Jellyfin-motoren mot en falsk Jellyfin: direkte / remux / omkoding ut fra hva klienten faktisk
// kan spille, reserve når klienten ikke fikk spilt, løkkevern, og ffmpeg-feil med reserve til programvarekoding.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import type { AddressInfo } from 'node:net';
import type { FastifyInstance } from 'fastify';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-engine-playback-'));

const id = (n: number) => String(n).padStart(32, '0');
const MKV = id(1); // Gran Torino: MKV, H.264 + AC-3
const MP4 = id(2); // Alien: MP4, H.264 + AAC
const BROKEN = id(3); // Jellyfin gives neither direct play nor a stream URL

const movie = (Id: string, Name: string, Container: string, audio: string) => ({
  Id, Type: 'Movie', Name, RunTimeTicks: 600_000_000,
  MediaSources: [{
    Id, Container, Path: `/finnes/ikke/${Name}.${Container}`, RunTimeTicks: 600_000_000,
    MediaStreams: [
      { Type: 'Video', Index: 0, Codec: 'h264', Width: 1920, Height: 1080 },
      { Type: 'Audio', Index: 1, Codec: audio, Channels: 6, IsDefault: true, Language: 'eng' },
    ],
  }],
});
const items = new Map<string, any>([
  [MKV, movie(MKV, 'Gran Torino', 'mkv', 'ac3')],
  [MP4, movie(MP4, 'Alien', 'mov,mp4,m4a,3gp,3g2,mj2', 'aac')],
  [BROKEN, movie(BROKEN, 'Mercury Rising', 'avi', 'dts')],
]);

const playbackBodies: any[] = [];
let alwaysDirect = false;
let hwOff = false;
let segmentCalls = 0;
const encoding: Record<string, any> = { HardwareAccelerationType: 'vaapi', EnableHardwareEncoding: true };
const FFMPEG_LOG = `/usr/lib/jellyfin-ffmpeg/ffmpeg -f matroska -i file:"/media/Gran Torino.mkv" -codec:v:0 h264_vaapi -vf "scale=1280:720,format=nv12,hwupload_vaapi" -f hls x.m3u8

ffmpeg version 7.1.4-Jellyfin Copyright (c) 2000-2026 the FFmpeg developers
  configuration: --enable-vaapi
Input #0, matroska,webm, from 'file:/media/Gran Torino.mkv':
  Duration: 00:01:00.00, start: 0.000000, bitrate: 3685 kb/s
  Stream #0:0: Video: h264 (High), yuv420p, 1920x1080
[AVFilterGraph @ 0x7f4d9a617d80] Error initializing filters
Error opening output file /config/transcode/x.m3u8.
Error opening output files: Generic error in an external library
`;

/** Container match like Jellyfin's ContainerHelper: an empty profile container matches anything. */
const containerOk = (profile: string, media: string) =>
  !profile || profile.split(',').some((c) => media.split(',').includes(c));
const listOk = (profile: string, codec: string) => !profile || profile.split(',').includes(codec);

const jellyfin = http.createServer((rq, rs) => {
  const url = new URL(rq.url ?? '/', 'http://x');
  const send = (d: unknown, s = 200, type = 'application/json') => {
    rs.writeHead(s, { 'content-type': type });
    rs.end(d === undefined ? '' : typeof d === 'string' ? d : JSON.stringify(d));
  };
  let body = '';
  rq.on('data', (c) => (body += c));
  rq.on('end', () => {
    const p = url.pathname;
    if (p === '/Users' && rq.method === 'GET') return send([]);
    if (p === '/Users/New') return send({ Id: 'jfuser1' });
    if (p === '/Users/AuthenticateByName') return send({ AccessToken: 'user-token' });
    if (/^\/Users\/[^/]+\/Policy$/.test(p)) return send(undefined, 204);
    if (/^\/Users\/[^/]+$/.test(p)) return send({ Id: 'jfuser1', Policy: {} });
    if (p.startsWith('/MediaSegments/')) return send({ Items: [] });
    if (p === '/Sessions/Playing' || p === '/Sessions/Playing/Progress' || p === '/Sessions/Playing/Stopped') return send(undefined, 204);
    if (p === '/Videos/ActiveEncodings') return send(undefined, 204);
    if (p === '/System/Configuration/encoding') {
      if (rq.method === 'POST') {
        Object.assign(encoding, JSON.parse(body));
        hwOff = encoding.HardwareAccelerationType === 'none';
        return send(undefined, 204);
      }
      return send(encoding);
    }
    if (p === '/System/Logs') {
      return send([
        { Name: `FFmpeg.Transcode-2026-11-30_01-16-20_${id(9)}_aa.log`, DateModified: new Date().toISOString() },
        { Name: `FFmpeg.Transcode-2026-11-30_01-16-23_${MKV}_ff5f9cd4.log`, DateModified: new Date().toISOString() },
      ]);
    }
    if (p === '/System/Logs/Log') return send(url.searchParams.get('name')?.includes(MKV) ? FFMPEG_LOG : 'nei', 200, 'text/plain');
    const pi = p.match(/^\/Items\/([0-9a-f]{32})\/PlaybackInfo$/);
    if (pi) {
      const b = JSON.parse(body);
      playbackBodies.push(b);
      const it = items.get(pi[1]!);
      const ms = it.MediaSources[0];
      const audio = ms.MediaStreams[1].Codec;
      const direct = b.EnableDirectPlay !== false && (alwaysDirect || (b.DeviceProfile.DirectPlayProfiles as any[]).some((d) =>
        containerOk(d.Container, ms.Container) && listOk(d.VideoCodec, 'h264') && listOk(d.AudioCodec, audio)));
      const tu = pi[1] === BROKEN ? undefined
        : `/videos/${pi[1]}/master.m3u8?MediaSourceId=${pi[1]}&api_key=hemmelig&TranscodeReasons=${!b.AllowVideoStreamCopy ? 'VideoCodecNotSupported' : ms.Container === 'mkv' ? 'ContainerNotSupported' : 'DirectPlayError'}`;
      return send({ PlaySessionId: 'ps1', MediaSources: [{ ...ms, SupportsDirectPlay: direct, SupportsDirectStream: true, TranscodingUrl: direct ? undefined : tu, TranscodingContainer: 'ts' }] });
    }
    const item = p.match(/^\/Items\/([0-9a-f]{32})$/);
    if (item && items.has(item[1]!)) return send(items.get(item[1]!));
    if (/\/master\.m3u8$/.test(p)) return send('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?x=1\n', 200, 'application/vnd.apple.mpegurl');
    if (/\/hls1\/main\/\d+\.ts$/.test(p)) {
      segmentCalls++;
      // vaapi without /dev/dri: ffmpeg exits at once, Jellyfin answers 500 on the segment
      if (!hwOff) return send({ title: 'Error processing request.' }, 500);
      return send('segmentdata', 200, 'video/mp2t');
    }
    send({ message: 'nope' }, 404);
  });
});

let app: FastifyInstance;
let token = '';
const req = async (method: string, url: string, body?: unknown, auth = true) => {
  const res = await app.inject({ method: method as any, url, payload: body as any, headers: auth ? { authorization: `Bearer ${token}` } : {} });
  let parsed: any = null;
  try {
    parsed = res.body ? JSON.parse(res.body) : null;
  } catch {
    /* playlist */
  }
  return { status: res.statusCode, body: parsed, raw: res.body };
};

/** What Chrome on a Mac answers (canPlayType per container, MSE for hls.js) – see web/src/player/deviceProfile.ts */
const CHROME = {
  name: 'web',
  containers: ['mp4', 'm4v', 'mov', 'webm', 'mkv'],
  videoCodecs: ['h264', 'hevc', 'vp9', 'av1'],
  audioCodecs: ['aac', 'mp3', 'opus', 'flac'],
  directPlay: [
    { container: 'mp4,m4v,mov', videoCodecs: ['h264', 'hevc', 'av1', 'vp9'], audioCodecs: ['aac', 'mp3', 'opus', 'flac'] },
    { container: 'webm', videoCodecs: ['vp9', 'av1'], audioCodecs: ['opus'] },
    { container: 'mkv', videoCodecs: ['h264'], audioCodecs: ['aac', 'mp3', 'opus', 'flac'] },
  ],
  hlsVideoCodecs: ['h264', 'hevc'],
  hlsAudioCodecs: ['aac', 'mp3', 'flac', 'opus'],
};

before(async () => {
  await new Promise<void>((r) => jellyfin.listen(0, '127.0.0.1', r));
  const { updateSettings } = await import('../src/settings.js');
  updateSettings({ engineMode: 'jellyfin', jellyfinManaged: false, hwAccel: 'vaapi' });
  const { engineState } = await import('../src/engine/state.js');
  const { setTarget } = await import('../src/engine/jellyfin/client.js');
  Object.assign(engineState, { ready: true, serverId: 'srv1', version: '10.11.11', managed: false });
  setTarget({ url: `http://127.0.0.1:${(jellyfin.address() as AddressInfo).port}`, apiKey: 'jf-key' });
  const { createUser, issueToken, userFromToken, tokenFromRequest } = await import('../src/auth.js');
  const { HttpError } = await import('../src/util/misc.js');
  token = issueToken(createUser('admin', 'passord', true), 'Chrome', 'web');
  const Fastify = (await import('fastify')).default;
  app = Fastify();
  app.decorateRequest('user', null as any);
  app.addHook('onRequest', async (r) => {
    if (r.url.startsWith('/api/engine/s/')) return; // capability URL, no auth
    const u = userFromToken(tokenFromRequest(r));
    if (u) r.user = u;
    else throw new HttpError(401, 'Ikke innlogget');
  });
  app.setErrorHandler((err: any, _r, reply) => {
    reply.code(err instanceof HttpError ? err.statusCode : (err.statusCode ?? 500)).send({ error: err.message });
  });
  const { installInterceptor } = await import('../src/engine/router.js');
  const { registerPlayback } = await import('../src/engine/jellyfin/playback.js');
  installInterceptor(app);
  registerPlayback(app);
  await app.ready();
});

after(async () => {
  await app.close();
  jellyfin.close();
});

const play = (itemId: string, extra: Record<string, unknown> = {}) => req('POST', `/api/items/${itemId}/playback`, { device: CHROME, quality: 'original', ...extra });

test('MKV with AC-3 in Chrome: never «direct» – remux to HLS, no empty (= any) container in the Jellyfin profile', async () => {
  const r = await play(MKV);
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.method, 'remux');
  assert.ok(r.body.url.startsWith('/api/engine/s/') && !/api_key/.test(r.body.url));
  const sent = playbackBodies.at(-1);
  assert.ok(sent.DeviceProfile.DirectPlayProfiles.length === 3);
  assert.ok(sent.DeviceProfile.DirectPlayProfiles.every((d: any) => d.Container && d.VideoCodec && d.AudioCodec));
  assert.ok(sent.DeviceProfile.DirectPlayProfiles.find((d: any) => d.Container === 'mkv').AudioCodec.split(',').includes('ac3') === false);
});

test('old fallback profile without containers no longer means «play anything directly»', async () => {
  const r = await play(MKV, { device: { name: 'web', containers: [], videoCodecs: ['h264'], audioCodecs: ['aac'] } });
  assert.equal(r.status, 200, r.raw);
  assert.notEqual(r.body.method, 'direct');
  assert.deepEqual(playbackBodies.at(-1).DeviceProfile.DirectPlayProfiles, []);
});

test('MP4 with H.264 + AAC plays directly; noDirectPlay → HLS; forceTranscode → no stream copy, H.264/AAC in TS', async () => {
  const d = await play(MP4);
  assert.equal(d.body.method, 'direct');
  assert.equal(d.body.url, `/api/stream/${MP4}`);
  const nd = await play(MP4, { noDirectPlay: true });
  assert.equal(playbackBodies.at(-1).EnableDirectPlay, false);
  assert.equal(nd.body.method, 'remux');
  assert.ok(nd.body.transcodeReasons.includes('direkteavspilling feilet i klienten'));
  const ft = await play(MKV, { forceTranscode: true });
  const b = playbackBodies.at(-1);
  assert.equal(b.EnableDirectPlay, false);
  assert.equal(b.EnableDirectStream, false);
  assert.equal(b.AllowVideoStreamCopy, false);
  assert.equal(b.AllowAudioStreamCopy, false);
  assert.equal(b.DeviceProfile.TranscodingProfiles[0].Container, 'ts');
  assert.equal(b.DeviceProfile.TranscodingProfiles[0].VideoCodec, 'h264');
  assert.equal(b.DeviceProfile.TranscodingProfiles[0].AudioCodec, 'aac');
  assert.equal(ft.body.method, 'transcode');
});

test('loop guard: the third direct request in a row that never started gets HLS; a started session resets it', async () => {
  const { clearDirectTries } = await import('../src/engine/jellyfin/playback.js');
  const { userFromToken } = await import('../src/auth.js');
  clearDirectTries(userFromToken(token)!.id, MP4);
  assert.equal((await play(MP4)).body.method, 'direct');
  const second = await play(MP4);
  assert.equal(second.body.method, 'direct');
  const third = await play(MP4);
  assert.equal(third.body.method, 'remux');
  // A client that actually plays (progress «start») clears it
  await req('POST', '/api/playback/progress', { itemId: MP4, sessionId: second.body.sessionId, position: 1, paused: false, event: 'start' });
  assert.equal((await play(MP4)).body.method, 'direct');
});

test('Jellyfin says direct for a combination the client did not list → asked again without direct play', async () => {
  alwaysDirect = true;
  try {
    const n = playbackBodies.length;
    const r = await play(MKV);
    assert.equal(r.status, 200, r.raw);
    assert.equal(playbackBodies.length, n + 2);
    assert.equal(playbackBodies.at(-1).EnableDirectPlay, false);
  } finally {
    alwaysDirect = false;
  }
});

test('neither direct play nor a stream URL → 409 instead of handing out the raw file', async () => {
  const r = await play(BROKEN);
  assert.equal(r.status, 409, r.raw);
  assert.match(r.body.error, /Jellyfin fant ingen måte/);
});

test('ffmpeg fails with vaapi: error logged from Jellyfin\'s transcode log, software fallback, segment retried', async () => {
  const { hwFallback } = await import('../src/engine/jellyfin/transcode.js');
  const r = await play(MKV, { quality: '720p-3' });
  assert.equal(r.status, 200, r.raw);
  const dir = r.body.url.split('?')[0].replace(/\/[^/]*$/, '');
  const master = await req('GET', r.body.url, undefined, false);
  assert.equal(master.status, 200);
  assert.ok(!/api_key/.test(master.raw));
  const seg = await req('GET', `${dir}/hls1/main/0.ts?x=1`, undefined, false);
  assert.equal(seg.status, 200, seg.raw);
  assert.equal(seg.raw, 'segmentdata');
  assert.equal(segmentCalls, 2, 'first attempt (vaapi) failed, the retry (software) worked');
  assert.equal(encoding.HardwareAccelerationType, 'none');
  assert.equal(hwFallback.active, true);
  assert.match(hwFallback.reason ?? '', /Generic error in an external library/);
  const { all } = await import('../src/db.js');
  const alerts = all<{ message: string }>("SELECT message FROM admin_alerts WHERE source = 'ffmpeg'");
  assert.ok(alerts.some((a) => /Maskinvarekoding \(vaapi\) feilet/.test(a.message)));
  // The settings sync keeps software coding while the fallback is active
  const { encodingPatch } = await import('../src/engine/jellyfin/settingsSync.js');
  const { getSettings, updateSettings } = await import('../src/settings.js');
  assert.equal(encodingPatch(getSettings(), false, hwFallback.active).HardwareAccelerationType, 'none');
  // Changing the hardware settings clears it (the admin may have fixed /dev/dri)
  const { startHwFallbackWatch } = await import('../src/engine/jellyfin/transcode.js');
  startHwFallbackWatch();
  updateSettings({ hwAccel: 'qsv' });
  assert.equal(hwFallback.active, false);
});

test('ffmpeg fails in software too: 502 with ffmpeg\'s error instead of a silent black screen', async () => {
  const { updateSettings } = await import('../src/settings.js');
  updateSettings({ hwAccel: 'none' });
  hwOff = false;
  const r = await play(MKV, { quality: '720p-3' });
  const dir = r.body.url.split('?')[0].replace(/\/[^/]*$/, '');
  const seg = await req('GET', `${dir}/hls1/main/0.ts?x=1`, undefined, false);
  assert.equal(seg.status, 502);
  assert.match(seg.body.error, /Omkodingen feilet på serveren \(ffmpeg: Error opening output files/);
});

test('parseFfmpegLog / missingRenderDevice / deviceCanDirectPlay', async () => {
  const { parseFfmpegLog, missingRenderDevice } = await import('../src/engine/jellyfin/transcode.js');
  const f = parseFfmpegLog('x.log', FFMPEG_LOG);
  assert.match(f.command ?? '', /h264_vaapi/);
  assert.equal(f.hardware, true);
  assert.ok(f.errorLines.some((l) => /Error initializing filters/.test(l)));
  assert.ok(!f.errorLines.some((l) => /ffmpeg version|Stream #/.test(l)));
  const sw = parseFfmpegLog('y.log', '/usr/lib/jellyfin-ffmpeg/ffmpeg -i a.mkv -codec:v:0 libx264 out.m3u8\n[matroska @ 0x1] Invalid data found when processing input\n');
  assert.equal(sw.hardware, false);
  const { getSettings } = await import('../src/settings.js');
  const s = { ...getSettings(), hwAccel: 'vaapi' as const, vaapiDevice: '/dev/dri/renderD128' };
  assert.match(missingRenderDevice(s, true, () => []) ?? '', /\/dev\/dri mangler/);
  assert.equal(missingRenderDevice(s, true, () => ['/dev/dri/renderD128']), null);
  assert.match(missingRenderDevice(s, true, () => ['/dev/dri/renderD129']) ?? '', /renderD128 finnes ikke/);
  assert.equal(missingRenderDevice(s, false, () => []), null, 'external Jellyfin: other machine');
  assert.equal(missingRenderDevice({ ...s, hwAccel: 'nvenc' }, true, () => []), null);

  const { deviceCanDirectPlay } = await import('../src/playback/profiles.js');
  assert.equal(deviceCanDirectPlay(CHROME as any, 'mkv', 'h264', 'ac3'), false);
  assert.equal(deviceCanDirectPlay(CHROME as any, 'mkv', 'h264', 'aac'), true);
  assert.equal(deviceCanDirectPlay(CHROME as any, 'mkv', 'hevc', 'aac'), false);
  assert.equal(deviceCanDirectPlay(CHROME as any, 'mov,mp4,m4a,3gp,3g2,mj2', 'hevc', 'aac'), true);
  assert.equal(deviceCanDirectPlay(CHROME as any, 'webm', 'h264', 'opus'), false);
  const old = { name: 'web', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac'] };
  assert.equal(deviceCanDirectPlay(old, 'mp4', 'h264', 'aac'), true);
  assert.equal(deviceCanDirectPlay(old, 'mkv', 'h264', 'aac'), false);
  assert.equal(deviceCanDirectPlay({ ...old, containers: [] }, 'mkv', 'h264', 'aac'), false);
});

test('Jellyfin profile: HLS codecs from MSE, 720p limits width as well', async () => {
  const { jellyfinProfile } = await import('../src/engine/jellyfin/playback.js');
  const { qualityById } = await import('../src/playback/profiles.js');
  const p = jellyfinProfile({ ...CHROME, hlsVideoCodecs: ['h264'] } as any, qualityById('720p-3'));
  assert.equal(p.TranscodingProfiles[0]!.Container, 'ts', 'no HEVC in HLS → MPEG-TS with H.264');
  const conds = p.CodecProfiles.flatMap((c: any) => c.Conditions);
  assert.ok(conds.some((c: any) => c.Property === 'Width' && c.Value === '1280'));
  assert.ok(conds.some((c: any) => c.Property === 'Height' && c.Value === '720'));
  const mac = jellyfinProfile(CHROME as any, qualityById('original'));
  assert.equal(mac.TranscodingProfiles[0]!.Container, 'mp4');
  assert.equal(mac.TranscodingProfiles[0]!.VideoCodec, 'hevc,h264');
});

test('builtin plan: exact direct-play combinations, noDirect → remux, forceTranscode → transcode', async () => {
  const { plan, qualityById } = await import('../src/playback/profiles.js');
  const video = { codec: 'h264', width: 1920, height: 1080, bitDepth: 8, hdr: 'SDR', level: 40 } as any;
  const audio = [{ codec: 'ac3', channels: 6, default: true, audioIndex: 0, language: 'eng' }] as any;
  const base = { container: 'mkv', bitrate: 5_000_000, video, audio, quality: qualityById('original'), audioIndex: 0, burnSubStream: null };
  const loose = { name: 'web', containers: ['mkv'], videoCodecs: ['h264'], audioCodecs: ['aac', 'ac3'] };
  assert.equal(plan({ ...base, device: loose }).method, 'direct');
  // ac3 is only allowed in MP4 here – MKV with AC-3 is not a combination the browser said it plays
  const exact = { ...loose, directPlay: [{ container: 'mkv', videoCodecs: ['h264'], audioCodecs: ['aac'] }, { container: 'mp4', videoCodecs: ['h264'], audioCodecs: ['ac3'] }] };
  assert.equal(plan({ ...base, device: exact }).method, 'remux');
  assert.equal(plan({ ...base, device: loose, noDirect: true }).method, 'remux');
  assert.equal(plan({ ...base, device: loose, forceTranscode: true }).method, 'transcode');
});
