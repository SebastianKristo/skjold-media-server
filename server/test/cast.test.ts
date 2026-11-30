import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { spawn, spawnSync, type ChildProcess } from 'node:child_process';
import { fileURLToPath } from 'node:url';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-cast-test-'));

const cast = await import('../src/playback/cast.js');
const { plan, qualityById, DEFAULT_PROFILE } = await import('../src/playback/profiles.js');
const { jellyfinProfile } = await import('../src/engine/jellyfin/playback.js');

const h264 = { codec: 'h264', width: 1920, height: 1080, profile: 'High', level: 41, pixFmt: 'yuv420p', bitDepth: 8, hdr: 'SDR' as const, fps: 24, bitrate: 6_000_000 };
const aac = { index: 1, audioIndex: 0, codec: 'aac', channels: 2, language: 'eng', title: null, default: true, bitrate: 192_000 };
const ac3 = { ...aac, codec: 'ac3', channels: 6 };
const ios = { name: 'ios', containers: ['mp4', 'mov', 'm4v'], videoCodecs: ['h264', 'hevc'], audioCodecs: ['aac', 'ac3', 'eac3'] };

function decide(body: Record<string, unknown>, opts: { container?: string; video?: typeof h264; audio?: (typeof aac)[]; burn?: number | null } = {}) {
  const c = cast.castRequest(body as any);
  const device = cast.castDevice(body.device as any, c, DEFAULT_PROFILE);
  const audio = opts.audio ?? [aac];
  const p = plan({
    container: opts.container ?? 'mp4', bitrate: 6_000_000, video: opts.video ?? h264, audio, device, quality: qualityById('original'),
    audioIndex: 0, burnSubStream: opts.burn ?? null,
  });
  return cast.castPlan(p, c, (opts.video ?? h264).codec, audio[0]!.codec);
}

test('cast request: target, subtitle delivery and same network', () => {
  assert.deepEqual(cast.castRequest({ castTarget: 'airplay', subtitleDelivery: 'hls', sameNetwork: true }), { target: 'airplay', hlsSubtitles: true, sameNetwork: true });
  assert.equal(cast.castRequest({ device: { name: 'cast' } }).target, 'chromecast');
  assert.deepEqual(cast.castRequest({ device: { name: 'ios' } }), { target: null, hlsSubtitles: false, sameNetwork: false });
  assert.equal(cast.castRequest({ castTarget: 'roku' }).target, null);
});

test('cast profile: H.264 ≤ 4.1 / 1080p, HEVC only when the client says so', () => {
  const c = cast.castRequest({ castTarget: 'chromecast' });
  const d = cast.castDevice(undefined, c, DEFAULT_PROFILE);
  assert.equal(d.name, 'cast');
  assert.deepEqual(d.videoCodecs, ['h264']);
  assert.deepEqual(d.containers, []);
  assert.equal(d.maxHeight, 1080);
  assert.equal(d.maxH264Level, 41);
  assert.ok(d.audioCodecs.includes('ac3') && d.audioCodecs.includes('eac3') && d.audioCodecs.includes('aac'));
  assert.deepEqual(cast.castDevice({ videoCodecs: ['hevc', 'av1'] } as any, c, DEFAULT_PROFILE).videoCodecs, ['h264', 'hevc']);
  // AirPlay keeps the phone's own profile
  assert.equal(cast.castDevice(ios as any, cast.castRequest({ castTarget: 'airplay' }), DEFAULT_PROFILE).name, 'ios');
});

test('cast decision: never a direct file, remux to HLS instead', () => {
  assert.equal(decide({ device: ios }).method, 'direct');
  const air = decide({ device: ios, castTarget: 'airplay' });
  assert.equal(air.method, 'remux');
  assert.equal(air.videoCopy, true);
  assert.equal(air.audioCopy, true);
  assert.equal(air.segmentType, 'ts');
  assert.ok(air.reason.includes('HLS til AirPlay'));
  const cc = decide({ castTarget: 'chromecast' });
  assert.equal(cc.method, 'remux');
  assert.ok(cc.reason.includes('container mp4 støttes ikke') || cc.reason.includes('HLS til Chromecast'));
});

test('cast decision: Chromecast limits force a transcode', () => {
  const level51 = decide({ castTarget: 'chromecast' }, { video: { ...h264, level: 51 } });
  assert.equal(level51.method, 'transcode');
  assert.ok(level51.reason.includes('H.264-nivå 5.1 støttes ikke'));
  const uhd = decide({ castTarget: 'chromecast' }, { video: { ...h264, width: 3840, height: 2160, level: 41 } });
  assert.equal(uhd.method, 'transcode');
  assert.equal(uhd.targetHeight, 1080);
  const hevc = { ...h264, codec: 'hevc', level: 120 };
  assert.equal(decide({ castTarget: 'chromecast' }, { video: hevc }).method, 'transcode');
  const hevcOk = decide({ castTarget: 'chromecast', device: { videoCodecs: ['h264', 'hevc'] } }, { video: hevc, container: 'mkv' });
  assert.equal(hevcOk.method, 'remux');
  assert.equal(hevcOk.segmentType, 'fmp4');
  // Level limit is Chromecast only – the iPhone plays 5.1 directly
  assert.equal(decide({ device: ios }, { video: { ...h264, level: 51 } }).method, 'direct');
});

test('cast decision: AC-3 passthrough goes into fMP4 for Chromecast, TS for AirPlay', () => {
  const cc = decide({ castTarget: 'chromecast' }, { container: 'mkv', audio: [ac3] });
  assert.equal(cc.method, 'remux');
  assert.equal(cc.audioCopy, true);
  assert.equal(cc.segmentType, 'fmp4');
  const air = decide({ device: ios, castTarget: 'airplay' }, { container: 'mkv', audio: [ac3] });
  assert.equal(air.audioCopy, true);
  assert.equal(air.segmentType, 'ts');
});

test('cast decision: an image subtitle (PGS/VobSub) is burned in → transcode', () => {
  const p = decide({ castTarget: 'chromecast', subtitleDelivery: 'hls' }, { container: 'mkv', burn: 3 });
  assert.equal(p.method, 'transcode');
  assert.equal(p.burnSubStream, 3);
  assert.ok(p.reason.includes('brenner inn undertekst'));
  const air = decide({ device: ios, castTarget: 'airplay' }, { burn: 4 });
  assert.equal(air.method, 'transcode');
});

test('subtitle renditions in the master playlist', () => {
  const master = '#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-STREAM-INF:BANDWIDTH=8192000,RESOLUTION=1280x720,CODECS="avc1.640029,mp4a.40.2"\nindex.m3u8\n';
  const out = cast.addSubtitleRenditions(master, [
    { id: 'a', language: 'nor', title: null, forced: false, isDefault: true, uri: 'sub-a.m3u8' },
    { id: 'b', language: 'eng', title: 'SDH "full"', forced: false, isDefault: false, uri: 'sub-b.m3u8' },
    { id: 'c', language: 'nor', title: null, forced: true, isDefault: false, uri: 'sub-c.m3u8' },
    { id: 'd', language: 'nor', title: null, forced: false, isDefault: false, uri: 'sub-d.m3u8' },
  ]);
  const lines = out.split('\n');
  const media = lines.filter((l) => l.startsWith('#EXT-X-MEDIA:'));
  assert.equal(media.length, 4);
  assert.equal(media[0], '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Norsk",LANGUAGE="no",DEFAULT=YES,AUTOSELECT=YES,FORCED=NO,URI="sub-a.m3u8"');
  assert.match(media[1]!, /NAME="Engelsk – SDH 'full'",LANGUAGE="en",DEFAULT=NO/);
  assert.match(media[2]!, /NAME="Norsk \(tvungen\)".*FORCED=YES/);
  assert.match(media[3]!, /NAME="Norsk 2"/);
  // renditions come before the variant, which references the group
  assert.ok(lines.indexOf(media[3]!) < lines.findIndex((l) => l.startsWith('#EXT-X-STREAM-INF')));
  assert.match(out, /#EXT-X-STREAM-INF:.*,SUBTITLES="subs"\nindex\.m3u8/);
  assert.equal(cast.addSubtitleRenditions(master, []), master);
});

test('WebVTT media playlist: one segment covering the whole duration', () => {
  const pl = cast.subtitleMediaPlaylist(2643.52, 'sub-a.hls.vtt');
  assert.equal(pl, '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2644\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:2643.520,\nsub-a.hls.vtt\n#EXT-X-ENDLIST\n');
  const vtt = cast.withTimestampMap('WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHei\n', cast.TS_TIMESTAMP_ORIGIN);
  assert.equal(vtt, 'WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:126000,LOCAL:00:00:00.000\n\n00:00:01.000 --> 00:00:02.000\nHei\n');
});

test('cast base URL: LAN when the phone is home, never localhost', () => {
  const lan = ['http://192.168.1.10:7979'];
  assert.equal(cast.chooseCastBase('https://media.example.com', { sameNetwork: true, lan, remote: null }), 'http://192.168.1.10:7979');
  assert.equal(cast.chooseCastBase('https://media.example.com', { sameNetwork: false, lan, remote: null }), 'https://media.example.com');
  assert.equal(cast.chooseCastBase('http://192.168.1.20:7979', { sameNetwork: true, lan, remote: null }), 'http://192.168.1.20:7979');
  assert.equal(cast.chooseCastBase('http://nas.local:7979', { sameNetwork: true, lan, remote: null }), 'http://nas.local:7979');
  assert.equal(cast.chooseCastBase('http://127.0.0.1:7979', { sameNetwork: false, lan, remote: 'https://x.example' }), 'http://192.168.1.10:7979');
  assert.equal(cast.chooseCastBase('http://localhost:7979', { sameNetwork: false, lan: [], remote: 'https://x.example' }), 'https://x.example');
  assert.deepEqual(cast.rankLanUrls(['http://172.17.0.2:7979', 'http://10.0.0.5:7979', 'http://192.168.0.9:7979'], true), ['http://192.168.0.9:7979', 'http://10.0.0.5:7979']);
  assert.equal(cast.absoluteUrl('http://h:1', '/api/hls/x/master.m3u8'), 'http://h:1/api/hls/x/master.m3u8');
  assert.equal(cast.absoluteUrl('http://h:1', 'https://cdn/x'), 'https://cdn/x');
});

test('Jellyfin engine: SubtitleMethod Hls for text, Encode for image subtitles', () => {
  const q = qualityById('original');
  const plain = jellyfinProfile(cast.CAST_PROFILE, q);
  assert.equal(plain.TranscodingProfiles[0]!.EnableSubtitlesInManifest, false);
  assert.ok(!plain.SubtitleProfiles.some((s) => s.Method === 'Hls'));
  const hls = jellyfinProfile(cast.CAST_PROFILE, q, { hlsSubtitles: true });
  assert.equal(hls.TranscodingProfiles[0]!.EnableSubtitlesInManifest, true);
  assert.deepEqual(hls.SubtitleProfiles.find((s) => s.Format === 'srt'), { Format: 'srt', Method: 'Hls' });
  assert.deepEqual(hls.SubtitleProfiles.find((s) => s.Format === 'pgssub'), { Format: 'pgssub', Method: 'Encode' });
  // No containers → no direct-play profile at all (an empty Container means «any» to Jellyfin)
  assert.deepEqual(hls.DirectPlayProfiles, []);
});

// ───────────────────────── Real server + real ffmpeg media (skipped without ffmpeg)

const hasFfmpeg = spawnSync('ffmpeg', ['-version']).status === 0;
const serverDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
let proc: ChildProcess | null = null;
after(() => proc?.kill('SIGKILL'));

async function freePort() {
  return new Promise<number>((resolve) => {
    const srv = net.createServer();
    srv.listen(0, '127.0.0.1', () => {
      const p = (srv.address() as net.AddressInfo).port;
      srv.close(() => resolve(p));
    });
  });
}

test('casting end to end: HLS subtitle renditions, CORS for the receiver, progress from the phone', { skip: !hasFfmpeg && 'ffmpeg mangler', timeout: 120_000 }, async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-cast-e2e-'));
  const movieDir = path.join(root, 'media', 'Castfilmen (2021)');
  fs.mkdirSync(movieDir, { recursive: true });
  fs.writeFileSync(path.join(root, 'nor.srt'), '1\n00:00:01,000 --> 00:00:03,000\nHei fra Skjold\n\n2\n00:00:20,000 --> 00:00:22,000\nAndre linje\n');
  const file = path.join(movieDir, 'Castfilmen (2021).mkv');
  const mk = spawnSync('ffmpeg', [
    '-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=24', '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
    '-i', path.join(root, 'nor.srt'), '-t', '30', '-map', '0:v', '-map', '1:a', '-map', '2:s', '-c:v', 'libx264', '-preset', 'ultrafast',
    '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-c:s', 'srt', '-metadata:s:s:0', 'language=nor', file,
  ]);
  assert.equal(mk.status, 0, mk.stderr?.toString());

  const port = await freePort();
  const base = `http://127.0.0.1:${port}`;
  proc = spawn(process.execPath, ['--disable-warning=ExperimentalWarning', '--import', 'tsx', 'src/index.ts'], {
    cwd: serverDir,
    env: {
      ...process.env, SKJOLD_PORT: String(port), SKJOLD_HOST: '127.0.0.1', SKJOLD_DATA_DIR: path.join(root, 'data'), SKJOLD_WATCH_FS: '0', SKJOLD_ENGINE: 'builtin',
      SKJOLD_LIBRARIES: `movies:Filmer:${path.join(root, 'media')}`, SKJOLD_LOCAL_URLS: 'http://192.168.1.50:7979', LOG_LEVEL: 'warn',
    },
    stdio: 'ignore',
  });
  const call = async (method: string, url: string, body?: unknown, headers: Record<string, string> = {}) => {
    const res = await fetch(`${base}${url}`, { method, headers: { ...(body ? { 'content-type': 'application/json' } : {}), ...headers }, body: body ? JSON.stringify(body) : undefined });
    return res;
  };
  for (let i = 0; i < 100; i++) {
    try {
      if ((await fetch(`${base}/api/health`)).ok) break;
    } catch {
      /* not up yet */
    }
    await new Promise((r) => setTimeout(r, 200));
  }
  const auth = await (await call('POST', '/api/setup', { username: 'cast', password: 'cast-passord-1' })).json() as { token: string };
  const H = { authorization: `Bearer ${auth.token}` };
  let itemId = '';
  for (let i = 0; i < 150 && !itemId; i++) {
    const r = await (await call('GET', '/api/items?type=movie', undefined, H)).json() as { items: { id: string }[] };
    itemId = r.items?.[0]?.id ?? '';
    if (!itemId) await new Promise((r2) => setTimeout(r2, 200));
  }
  assert.ok(itemId, 'filmen ble ikke skannet');

  const pb = await (await call('POST', `/api/items/${itemId}/playback`, {
    device: { name: 'cast' }, castTarget: 'chromecast', subtitleDelivery: 'hls', subtitleId: undefined, startPosition: 0,
  }, H)).json() as any;
  assert.equal(pb.method, 'remux');
  assert.equal(pb.isHls, true);
  assert.equal(pb.castTarget, 'chromecast');
  assert.equal(pb.subtitleDelivery, 'hls');
  // the phone talks to 127.0.0.1 – the TV gets the LAN address
  assert.equal(pb.castUrl, `http://192.168.1.50:7979/api/hls/${pb.sessionId}/master.m3u8`);
  assert.equal(pb.castSubtitles.length, 1);
  const subId = pb.castSubtitles[0].id as string;
  assert.equal(pb.castSubtitles[0].url, `http://192.168.1.50:7979/api/hls/${pb.sessionId}/sub-${subId}.vtt`);

  const hls = `/api/hls/${pb.sessionId}`;
  const masterRes = await call('GET', `${hls}/master.m3u8`, undefined, { origin: 'https://www.gstatic.com' });
  assert.equal(masterRes.headers.get('access-control-allow-origin'), '*');
  const master = await masterRes.text();
  assert.match(master, new RegExp(`#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Norsk",LANGUAGE="no",DEFAULT=(YES|NO),AUTOSELECT=YES,FORCED=NO,URI="sub-${subId}.m3u8"`));
  assert.match(master, /SUBTITLES="subs"\nindex\.m3u8/);
  const subPl = await (await call('GET', `${hls}/sub-${subId}.m3u8`)).text();
  assert.match(subPl, /#EXTINF:30\.\d+,\nsub-.*\.hls\.vtt\n#EXT-X-ENDLIST/);
  const vttRes = await call('GET', `${hls}/sub-${subId}.hls.vtt`, undefined, { origin: 'https://www.gstatic.com' });
  assert.equal(vttRes.headers.get('access-control-allow-origin'), '*');
  assert.match(vttRes.headers.get('content-type') ?? '', /text\/vtt/);
  const vtt = await vttRes.text();
  assert.match(vtt, /^WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:126000,LOCAL:00:00:00\.000\n/);
  assert.match(vtt, /00:00:01\.0\d\d --> 00:00:03\.0\d\d\nHei fra Skjold/);
  const sidecar = await (await call('GET', `${hls}/sub-${subId}.vtt`)).text();
  assert.match(sidecar, /^WEBVTT\n\n00:00:01\.0\d\d/);
  assert.equal((await call('GET', `${hls}/sub-ukjent.vtt`)).status, 404);

  // The real TS timeline starts where X-TIMESTAMP-MAP says (ffmpeg's 1.4 s mpegts offset)
  const segRes = await call('GET', `${hls}/seg-0.ts`, undefined, { origin: 'https://www.gstatic.com' });
  assert.equal(segRes.status, 200);
  assert.equal(segRes.headers.get('access-control-allow-origin'), '*');
  const segFile = path.join(root, 'seg0.ts');
  fs.writeFileSync(segFile, Buffer.from(await segRes.arrayBuffer()));
  const pts = Number(spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', 'packet=pts', '-of', 'csv=p=0', '-read_intervals', '%+#1', segFile]).stdout.toString().split(/[,\n]/)[0]);
  assert.ok(Math.abs(pts - cast.TS_TIMESTAMP_ORIGIN) < 0.2 * 90_000, `pts ${pts}`);

  // CORS preflight from the receiver (Range header) on playlists, segments, subtitles, trickplay and images
  for (const url of [`${hls}/master.m3u8`, `${hls}/seg-1.ts`, `${hls}/sub-${subId}.vtt`, `/api/trickplay/${itemId}/320/0.jpg`, `/api/images/items/${itemId}/poster`]) {
    const pre = await call('OPTIONS', url, undefined, { origin: 'https://www.gstatic.com', 'access-control-request-method': 'GET', 'access-control-request-headers': 'range' });
    assert.equal(pre.status, 204, url);
    assert.equal(pre.headers.get('access-control-allow-origin'), '*', url);
    assert.match(pre.headers.get('access-control-allow-headers') ?? '', /Range/i, url);
  }
  const tp = await call('GET', `/api/trickplay/${itemId}/320/0.jpg`, undefined, { origin: 'https://www.gstatic.com' });
  assert.equal(tp.headers.get('access-control-allow-origin'), '*');

  // Progress: the phone reports for the receiver (segments came from the TV's IP) → session + «Fortsett å se»
  const prog = await call('POST', '/api/playback/progress', { itemId, sessionId: pb.sessionId, position: 18, paused: false, event: 'progress' }, { ...H, 'x-forwarded-for': '192.168.1.77' });
  assert.equal(prog.status, 200);
  const sessions = await (await call('GET', '/api/sessions', undefined, H)).json() as { id: string; position: number }[];
  assert.equal(sessions.find((s) => s.id === pb.sessionId)?.position, 18);
  const detail = await (await call('GET', `/api/items/${itemId}`, undefined, H)).json() as { userData: { position: number } };
  assert.equal(detail.userData.position, 18);

  // A queued cast episode isn't an active transcode and the receiver can fetch it later
  const queued = await (await call('POST', `/api/items/${itemId}/playback`, { castTarget: 'chromecast', castQueued: true, subtitleId: null }, H)).json() as any;
  assert.equal(queued.isHls, true);
  assert.equal(queued.castSubtitles.length, 1);
  assert.equal((await call('GET', `/api/hls/${queued.sessionId}/master.m3u8`)).status, 200);
  // Authenticated API stays authenticated
  assert.equal((await call('POST', `/api/items/${itemId}/playback`, { castTarget: 'chromecast' })).status, 401);
});
