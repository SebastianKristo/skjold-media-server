import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-admin-test-'));

const { isFinished, filterContinueWatching, filterNextUp, applyHomeRules, cwCutoff } = await import('../src/admin/playRules.js');
const { inWindow, dueTasks, rotateBackups, backupDatabase, nextWindowStart, maintenanceTick, windowOpen } = await import('../src/admin/maintenance.js');
const { validateSettingsPatch } = await import('../src/admin/validate.js');
const { ipInNetworks, parseCidrs } = await import('../src/admin/network.js');
const { capQuality } = await import('../src/admin/hooks.js');
const { throttleDecision, createSession, ensureSegment, throttle, destroySession, SEGMENT_LENGTH } = await import('../src/playback/hls.js');
const { getSettings, updateSettings } = await import('../src/settings.js');
const { mediaDefaults, HOME_SECTIONS } = await import('../src/admin/mediaSettings.js');
const { encodingPatch, triggersFor, systemConfigPatch, libraryOptionsPatch } = await import('../src/engine/jellyfin/settingsSync.js');
const { libraryOptions } = await import('../src/engine/jellyfin/admin.js');
const { decideMissing } = await import('../src/admin/libraryAuto.js');
const { isRemoteRequest } = await import('../src/routes/auth.js');
const { run, get } = await import('../src/db.js');
const { savePosition } = await import('../src/items.js');

const rules = { ...mediaDefaults };
const DAY = 86_400_000;
const NOW = Date.parse('2026-11-29T12:00:00Z');
const ago = (days: number) => new Date(NOW - days * DAY).toISOString();

// ───────────── played threshold / credits completion

test('isFinished: threshold mode only looks at the percentage', () => {
  const s = { playedThresholdPct: 90, playCompletion: 'threshold' as const };
  assert.equal(isFinished(890, 1000, 800, s), false); // credits marker ignored
  assert.equal(isFinished(900, 1000, 800, s), true);
  assert.equal(isFinished(100, 0, null, s), false);
});

test('isFinished: credits mode uses the first credits marker, threshold without one', () => {
  const s = { playedThresholdPct: 90, playCompletion: 'credits' as const };
  assert.equal(isFinished(805, 1000, 800, s), true);
  assert.equal(isFinished(950, 1000, 980, s), false); // marker later than the threshold – credits mode waits for it
  assert.equal(isFinished(920, 1000, null, s), true); // no marker → threshold
  assert.equal(isFinished(920, 1000, 200, s), true); // implausible marker in the first half is ignored → threshold
  assert.equal(isFinished(250, 1000, 200, s), false);
});

test('isFinished: earliest mode takes whichever comes first', () => {
  const s = { playedThresholdPct: 95, playCompletion: 'earliest' as const };
  assert.equal(isFinished(810, 1000, 800, s), true);
  assert.equal(isFinished(960, 1000, 990, s), true);
  assert.equal(isFinished(700, 1000, 800, s), false);
});

test('savePosition (builtin) follows the played threshold setting', () => {
  run("INSERT INTO users (id, username, password_hash, is_admin, preferences, created_at) VALUES ('u1', 'ola', 'x', 1, '{}', '2026-01-01')");
  run("INSERT INTO libraries (id, name, type, paths, created_at) VALUES ('l1', 'Filmer', 'movies', '[]', '2026-01-01')");
  run("INSERT INTO items (id, library_id, type, title, runtime, added_at, updated_at) VALUES ('m1', 'l1', 'movie', 'Film', 1000, '2026-01-01', '2026-01-01')");
  run("INSERT INTO segments (id, item_id, type, start, \"end\", source, created_at) VALUES ('s1', 'm1', 'credits', 700, 1000, 'detected', '2026-01-01')");
  const item = get<any>("SELECT * FROM items WHERE id = 'm1'");
  updateSettings({ playedThresholdPct: 80, playCompletion: 'threshold' });
  assert.equal(savePosition('u1', item, 750), false);
  assert.equal(savePosition('u1', item, 805), true);
  updateSettings({ playCompletion: 'credits' });
  run("DELETE FROM user_data");
  assert.equal(savePosition('u1', item, 710), true);
  updateSettings({ playedThresholdPct: 90, playCompletion: 'earliest' });
});

// ───────────── continue watching rules

test('continue watching: week window and max items', () => {
  const items = [
    { id: 'a', userData: { lastPlayedAt: ago(1) } },
    { id: 'b', userData: { lastPlayedAt: ago(20) } },
    { id: 'c', userData: { lastPlayedAt: ago(200) } },
  ];
  assert.deepEqual(filterContinueWatching(items, { ...rules, cwWeeks: 4 }, NOW).map((i) => i.id), ['a', 'b']);
  assert.deepEqual(filterContinueWatching(items, { ...rules, cwWeeks: 1 }, NOW).map((i) => i.id), ['a']);
  assert.deepEqual(filterContinueWatching(items, { ...rules, cwWeeks: 52, cwMaxItems: 2 }, NOW).map((i) => i.id), ['a', 'b']);
  assert.equal(cwCutoff({ cwWeeks: 1 }, NOW), new Date(NOW - 7 * DAY).toISOString());
});

test('next up: season premieres, week window per show and shared max', () => {
  const eps = [
    { id: 'e1', type: 'episode', showId: 's1', seasonNumber: 1, episodeNumber: 4 },
    { id: 'e2', type: 'episode', showId: 's2', seasonNumber: 2, episodeNumber: 1 }, // season premiere
    { id: 'e3', type: 'episode', showId: 's3', seasonNumber: 1, episodeNumber: 2 },
  ];
  const lastWatched = new Map([['s1', ago(2)], ['s2', ago(2)], ['s3', ago(400)]]);
  assert.deepEqual(filterNextUp(eps, { ...rules, cwSeasonPremieres: true, cwWeeks: 16 }, { lastWatched, nowMs: NOW }).map((e) => e.id), ['e1', 'e2']);
  assert.deepEqual(filterNextUp(eps, { ...rules, cwSeasonPremieres: false, cwWeeks: 16 }, { lastWatched, nowMs: NOW }).map((e) => e.id), ['e1']);
  // continue watching already holds 19 of 20 → room for one
  assert.deepEqual(filterNextUp(eps, { ...rules, cwMaxItems: 20 }, { continueCount: 19, nowMs: NOW }).map((e) => e.id), ['e1']);
});

test('home rules: sections can be switched off and reordered', () => {
  const home = {
    continueWatching: [{ userData: { lastPlayedAt: ago(1) } }],
    nextUp: [],
    recentMovies: [{ id: 1 }],
    recentShows: [{ id: 2 }],
    rows: [{ reason: 'because' }, { reason: 'genre' }, { reason: 'toprated' }, { reason: 'favorites' }],
  };
  const sections = [
    { id: 'toprated' as const, enabled: true },
    { id: 'recentMovies' as const, enabled: false },
    ...HOME_SECTIONS.filter((x) => x !== 'toprated' && x !== 'recentMovies' && x !== 'favorites').map((id) => ({ id, enabled: true })),
    { id: 'favorites' as const, enabled: false },
  ];
  const out = applyHomeRules(home, { ...rules, homeSections: sections }, { nowMs: NOW });
  assert.deepEqual(out.recentMovies, []);
  assert.deepEqual(out.rows!.map((r) => r.reason), ['toprated', 'because', 'genre']);
  assert.equal(out.sectionOrder[0], 'toprated');
  assert.equal(out.continueWatching.length, 1);
});

// ───────────── maintenance window scheduler

test('maintenance window: plain and wrapping past midnight', () => {
  assert.equal(inWindow(2, 2, 5), true);
  assert.equal(inWindow(4, 2, 5), true);
  assert.equal(inWindow(5, 2, 5), false); // stop hour is exclusive
  assert.equal(inWindow(1, 2, 5), false);
  assert.equal(inWindow(23, 23, 4), true);
  assert.equal(inWindow(0, 23, 4), true);
  assert.equal(inWindow(3, 23, 4), true);
  assert.equal(inWindow(4, 23, 4), false);
  assert.equal(inWindow(12, 23, 4), false);
  assert.equal(inWindow(3, 3, 3), false);
});

test('maintenance: due tasks follow intervals and switches', () => {
  const on = { backupEnabled: true, optimizeDbWeekly: true, cleanCacheWeekly: true, refreshMetadataEnabled: true, analyzeMediaEnabled: true };
  assert.deepEqual(dueTasks(NOW, {}, on), ['backup', 'optimize', 'cleanCache', 'refreshMetadata', 'analyze']);
  const runs = {
    backup: { lastRunAt: ago(1) }, // every 3 days → not due
    optimize: { lastRunAt: ago(8) }, // weekly → due
    cleanCache: { lastRunAt: ago(3) },
    refreshMetadata: { lastRunAt: ago(3) }, // 3 days → due
    analyze: { lastRunAt: new Date(NOW - DAY + 10 * 60_000).toISOString() }, // 23h50m ago → due (30 min slack)
  };
  assert.deepEqual(dueTasks(NOW, runs, on), ['optimize', 'refreshMetadata', 'analyze']);
  assert.deepEqual(dueTasks(NOW, runs, { ...on, optimizeDbWeekly: false, analyzeMediaEnabled: false }), ['refreshMetadata']);
});

test('maintenance: next window start and tick only inside the window', () => {
  const d = new Date(2026, 10, 29, 14, 30); // local 14:30
  assert.equal(nextWindowStart(d.getTime(), 2).getHours(), 2);
  assert.equal(nextWindowStart(d.getTime(), 2).getDate(), 30);
  assert.equal(nextWindowStart(new Date(2026, 10, 29, 1, 0).getTime(), 2).getDate(), 29);
  updateSettings({ maintenanceStartHour: 3, maintenanceEndHour: 4, backupEnabled: false, optimizeDbWeekly: false, cleanCacheWeekly: false, refreshMetadataEnabled: false, analyzeMediaEnabled: false });
  assert.equal(windowOpen(new Date(2026, 10, 29, 3, 15).getTime()), true);
  assert.equal(maintenanceTick(new Date(2026, 10, 29, 12, 0).getTime()), null); // outside
  assert.equal(maintenanceTick(new Date(2026, 10, 29, 3, 15).getTime()), null); // inside, but nothing enabled
});

// ───────────── DB backup rotation

test('backup rotation keeps the newest N', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-bk-'));
  const names = ['skjold-20261101-020000.db', 'skjold-20261104-020000.db', 'skjold-20261107-020000.db', 'skjold-20261110-020000.db', 'notes.txt'];
  for (const n of names) fs.writeFileSync(path.join(dir, n), 'x');
  const removed = rotateBackups(dir, 2);
  assert.deepEqual(removed.sort(), ['skjold-20261101-020000.db', 'skjold-20261104-020000.db']);
  assert.deepEqual(fs.readdirSync(dir).sort(), ['notes.txt', 'skjold-20261107-020000.db', 'skjold-20261110-020000.db']);
});

test('backupDatabase writes a readable copy with VACUUM INTO and rotates', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-bk2-'));
  for (const n of ['skjold-20200101-000000.db', 'skjold-20200102-000000.db']) fs.writeFileSync(path.join(dir, n), 'old');
  const r = backupDatabase(dir, 2);
  assert.ok(fs.existsSync(r.file));
  assert.ok(r.size > 0);
  assert.deepEqual(r.removed, ['skjold-20200101-000000.db']);
  const { DatabaseSync } = await import('node:sqlite');
  const copy = new DatabaseSync(r.file);
  assert.equal((copy.prepare("SELECT username FROM users WHERE id = 'u1'").get() as any).username, 'ola');
  copy.close();
});

// ───────────── settings validation

test('settings validation: ranges, enums, folders, CIDRs', () => {
  assert.deepEqual(validateSettingsPatch({ cwWeeks: '8', playCompletion: 'credits' }), { cwWeeks: 8, playCompletion: 'credits' });
  assert.throws(() => validateSettingsPatch({ playedThresholdPct: 20 }), /mellom 50 og 100/);
  assert.throws(() => validateSettingsPatch({ maxTranscodes: 9 }), /mellom 0 og 8/);
  assert.throws(() => validateSettingsPatch({ toneMapAlgorithm: 'magic' }), /Ugyldig/);
  assert.throws(() => validateSettingsPatch({ libraryAutoScan: 'yes' }), /true eller false/);
  assert.throws(() => validateSettingsPatch({ backupDir: 'relative/dir' }), /absolutt/);
  assert.throws(() => validateSettingsPatch({ maintenanceStartHour: 4, maintenanceEndHour: 4 }), /minst én time/);
  assert.throws(() => validateSettingsPatch({ maintenanceEndHour: 2 }, { maintenanceStartHour: 2 }), /minst én time/);
  assert.throws(() => validateSettingsPatch({ localNetworks: '192.168.1.0/33' }), /Ugyldig nettverk/);
  assert.equal(validateSettingsPatch({ localNetworks: '10.0.0.0/8 ; 2001:db8::/32' }).localNetworks, '10.0.0.0/8, 2001:db8::/32');
  assert.throws(() => validateSettingsPatch({ vaapiDevice: 'renderD128' }), /\/dev/);
  assert.throws(() => validateSettingsPatch({ remoteUrl: 'ftp://x' }), /https/);
  const dir = path.join(os.tmpdir(), `skjold-val-${Date.now()}`);
  assert.equal(validateSettingsPatch({ backupDir: dir }).backupDir, dir);
  assert.ok(fs.existsSync(dir));
  const hs = validateSettingsPatch({ homeSections: [{ id: 'favorites', enabled: false }] }).homeSections as { id: string; enabled: boolean }[];
  assert.equal(hs[0]!.id, 'favorites');
  assert.equal(hs.length, HOME_SECTIONS.length);
  assert.throws(() => validateSettingsPatch({ homeSections: [{ id: 'nope' }] }), /Ugyldig/);
});

test('local networks count as home; remote stream cap picks a quality under the limit', () => {
  assert.equal(parseCidrs('192.168.1.0/24, fd00::/8').cidrs.length, 2);
  assert.equal(ipInNetworks('203.0.113.7', '203.0.113.0/24'), true);
  assert.equal(ipInNetworks('::ffff:203.0.113.7', '203.0.113.0/24'), true);
  assert.equal(ipInNetworks('203.0.114.7', '203.0.113.0/24'), false);
  assert.equal(ipInNetworks('2001:db8::1', '2001:db8::/32'), true);
  assert.equal(isRemoteRequest('203.0.113.7', '127.0.0.1'), true);
  updateSettings({ localNetworks: '203.0.113.0/24' });
  assert.equal(isRemoteRequest('203.0.113.7', '127.0.0.1'), false);
  updateSettings({ localNetworks: '' });
  assert.equal(capQuality('original', 0), 'original');
  assert.equal(capQuality('original', 5), '1080p-4');
  assert.equal(capQuality('1080p-20', 10), '1080p-8');
  assert.equal(capQuality('720p-2', 10), '720p-2'); // already under the limit
  assert.equal(capQuality('original', 0.2), '360p-0.5'); // nothing fits → lowest
});

test('trash: offline folders are never emptied, emptyTrash off keeps files', () => {
  const missing = [{ id: 'a', path: '/media/disk1/a.mkv' }, { id: 'b', path: '/media/disk2/b.mkv' }];
  const ok = (r: string) => r !== '/media/disk2';
  assert.deepEqual(decideMissing(missing, ['/media/disk1', '/media/disk2'], true, ok), { remove: ['a'], trash: [{ id: 'b', path: '/media/disk2/b.mkv' }] });
  assert.deepEqual(decideMissing(missing, ['/media/disk1', '/media/disk2'], false, () => true).remove, []);
});

// ───────────── Jellyfin mapping

test('jellyfin mapping: encoding, system config and task triggers', () => {
  const s = { ...getSettings(), hwAccel: 'vaapi' as const, hwEncoding: false, transcodeQuality: 'quality' as const, throttleBufferSec: 0, transcodeThreads: 0, playedThresholdPct: 85, maintenanceStartHour: 23, maintenanceEndHour: 3, libraryScanIntervalHours: 6, trickplayMode: 'never' as const };
  const e = encodingPatch(s, true);
  assert.equal(e.HardwareAccelerationType, 'vaapi');
  assert.equal(e.EnableHardwareEncoding, false);
  assert.equal(e.EncoderPreset, 'medium');
  assert.equal(e.EnableThrottling, false);
  assert.equal(e.EncodingThreadCount, -1);
  assert.ok(String(e.TranscodingTempPath).endsWith('/jellyfin'));
  assert.equal(encodingPatch(s, false).TranscodingTempPath, undefined); // external Jellyfin: other file system
  assert.equal(systemConfigPatch(s).MaxResumePct, 85);
  assert.deepEqual(triggersFor({ Key: 'RefreshLibrary' }, s), [{ Type: 'IntervalTrigger', IntervalTicks: 6 * 36_000_000_000 }]);
  assert.deepEqual(triggersFor({ Key: 'RefreshTrickplayImages', Name: 'Generate Trickplay Images' }, s), []);
  const chapter = triggersFor({ Key: 'RefreshChapterImages' }, s)!;
  assert.equal(chapter[0]!.TimeOfDayTicks, 23 * 36_000_000_000);
  assert.equal(chapter[0]!.MaxRuntimeTicks, 4 * 36_000_000_000); // 23 → 03
  assert.equal(triggersFor({ Key: 'SomethingElse' }, s), null);
});

test('jellyfin libraries: no automatic series grouping (keeps seasons/episodes visible after the first scan)', () => {
  // Grouping makes Jellyfin 10.11 switch the series key to the TVDB id after its children were saved → empty shows
  assert.equal(libraryOptions('shows', ['/media/tv']).EnableAutomaticSeriesGrouping, false);
  assert.equal(libraryOptions('movies', ['/media/movies']).EnableAutomaticSeriesGrouping, false);
  const s = { ...getSettings(), libraryAutoScan: true, trickplayMode: 'scheduledAndAdded' as const, autoCollections: false };
  const old = { EnableAutomaticSeriesGrouping: true, EnableRealtimeMonitor: false, SeasonZeroDisplayName: 'Spesialepisoder' };
  const managed = libraryOptionsPatch(old, s, true);
  assert.equal(managed.EnableAutomaticSeriesGrouping, false);
  assert.equal(managed.EnableRealtimeMonitor, true);
  assert.equal(managed.ExtractTrickplayImagesDuringLibraryScan, true);
  assert.equal(managed.SeasonZeroDisplayName, 'Spesialepisoder'); // other options are kept
  assert.equal(libraryOptionsPatch(old, s, false).EnableAutomaticSeriesGrouping, true); // external Jellyfin: owner's choice
});

// ───────────── throttling with a real ffmpeg encoder

const hasFfmpeg = spawnSync('ffmpeg', ['-version']).status === 0;

test('throttling: encoder is paused when far ahead and resumed on request', { skip: !hasFfmpeg && 'ffmpeg mangler', timeout: 120_000 }, async () => {
  const file = path.join(process.env.SKJOLD_DATA_DIR!, 'clip.mp4');
  const gen = spawnSync('ffmpeg', ['-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=160x90:rate=24', '-f', 'lavfi', '-i', 'sine=frequency=440', '-t', '120',
    '-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac', '-shortest', file]);
  assert.equal(gen.status, 0, gen.stderr?.toString());
  updateSettings({ throttleBufferSec: 2 * SEGMENT_LENGTH });
  const s = createSession({
    userId: 'u1', itemId: 'm1', sourceId: 'src', sourcePath: file, duration: 120, deviceName: 'test', audioCodec: 'aac', video: { codec: 'h264', width: 160, height: 90, bitrate: 200000, hdr: 'SDR', bitDepth: 8 } as any,
    plan: { method: 'transcode', videoCopy: false, audioCopy: false, audioIndex: 0, targetHeight: 90, videoBitrate: 300, audioBitrate: 64, audioChannels: 2, tonemap: false, burnSubStream: null, segmentType: 'ts', reason: [] },
  });
  try {
    assert.ok(await ensureSegment(s, 0));
    // let the encoder run ahead of the client (which only asked for segment 0)
    const deadline = Date.now() + 30_000;
    while (!fs.existsSync(path.join(s.dir, 'seg-6.ts')) && Date.now() < deadline) await new Promise((r) => setTimeout(r, 100));
    throttle(s);
    assert.equal(s.paused, true, 'encoder should be paused (SIGSTOP)');
    // signal delivery is asynchronous – poll /proc for the stopped state (T)
    let state = '';
    for (let i = 0; i < 40 && state !== 'T'; i++) {
      state = fs.readFileSync(`/proc/${s.proc!.pid}/stat`, 'utf8').split(') ')[1]![0]!;
      if (state !== 'T') await new Promise((r) => setTimeout(r, 25));
    }
    assert.equal(state, 'T', 'process state should be stopped');
    // stays paused while the client is still near segment 0
    await new Promise((r) => setTimeout(r, 300));
    throttle(s);
    assert.equal(s.paused, true);
    // Playing on: the client requests a segment that isn't produced yet → resumed
    const produced = fs.readdirSync(s.dir).filter((f) => /^seg-\d+\.ts$/.test(f)).map((f) => Number(f.match(/\d+/)![0]));
    const next = Math.max(...produced) + 1;
    const seg = await ensureSegment(s, next);
    assert.ok(seg, 'requested segment produced after resume');
    assert.equal(s.paused, false);
    assert.ok(s.throttledMs > 0);
    // seeking far ahead still works (encoder restarts there)
    assert.ok(await ensureSegment(s, 15));
    // buffer 0 = throttling off
    assert.equal(throttleDecision(500, false, 0), 'keep');
    assert.equal(throttleDecision(500, true, 0), 'resume');
    assert.equal(throttleDecision(13, false, 12), 'pause');
    assert.equal(throttleDecision(7, true, 12), 'keep');
    assert.equal(throttleDecision(5, true, 12), 'resume');
  } finally {
    destroySession(s.id);
  }
});
