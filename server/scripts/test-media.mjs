#!/usr/bin/env node
// Test media for intro/credits detection and seeking (CI e2e and local repro). Needs ffmpeg on PATH.
//
//   node server/scripts/test-media.mjs episodes <dir> <name prefix> [seconds=240] [count=2]
//     → <dir>/<prefix>01.mkv, <prefix>02.mkv … : H.264 + AAC, the same 30 s intro at a different offset in every episode
//       (8 s, 25 s, 42 s …) and the same 40 s credits at the end. Prints the expected intros as JSON.
//   node server/scripts/test-media.mjs movie <file> [seconds=600]
//
// The audio is "music" (random notes with harmonics, seeded) – noise would fingerprint alike everywhere.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';

const SR = 48000;

function tones(file, seconds, seed) {
  let s = seed >>> 0;
  const rnd = () => (s = (Math.imul(s, 1664525) + 1013904223) >>> 0) / 2 ** 32;
  const n = Math.round(seconds * SR);
  const buf = Buffer.alloc(44 + n * 4);
  buf.write('RIFF', 0); buf.writeUInt32LE(36 + n * 4, 4); buf.write('WAVEfmt ', 8); buf.writeUInt32LE(16, 16); buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(2, 22); buf.writeUInt32LE(SR, 24); buf.writeUInt32LE(SR * 4, 28); buf.writeUInt16LE(4, 32); buf.writeUInt16LE(16, 34);
  buf.write('data', 36); buf.writeUInt32LE(n * 4, 40);
  let i = 0;
  while (i < n) {
    const len = Math.round((0.2 + rnd() * 0.4) * SR);
    const f = [110 * 2 ** (Math.floor(rnd() * 36) / 12), 110 * 2 ** (Math.floor(rnd() * 36) / 12)];
    for (let k = 0; k < len && i < n; k++, i++) {
      const t = k / SR;
      const env = Math.min(1, k / 400, (len - k) / 400);
      let v = 0;
      for (const fr of f) v += 0.25 * Math.sin(2 * Math.PI * fr * t) + 0.08 * Math.sin(4 * Math.PI * fr * t);
      const x = Math.max(-32767, Math.min(32767, Math.round((v * env + (rnd() - 0.5) * 0.02) * 20000)));
      buf.writeInt16LE(x, 44 + i * 4);
      buf.writeInt16LE(x, 46 + i * 4);
    }
  }
  fs.writeFileSync(file, buf);
}

function ffmpeg(args) {
  const r = spawnSync('ffmpeg', ['-v', 'error', '-y', ...args], { stdio: 'inherit' });
  if (r.status !== 0) throw new Error(`ffmpeg feilet (${r.status})`);
}

function video(out, seconds, audioParts, tmp) {
  const inputs = audioParts.flatMap((p) => ['-i', p]);
  const concat = `${audioParts.map((_, i) => `[${i + 1}:a]`).join('')}concat=n=${audioParts.length}:v=0:a=1[a]`;
  fs.mkdirSync(path.dirname(out), { recursive: true });
  const part = path.join(tmp, `out${path.extname(out)}`);
  ffmpeg([
    '-f', 'lavfi', '-i', `testsrc2=size=640x360:rate=24:duration=${seconds}`, ...inputs, '-filter_complex', concat,
    '-map', '0:v', '-map', '[a]', '-c:v', 'libx264', '-preset', 'ultrafast', '-g', '48', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-b:a', '128k',
    ...(out.endsWith('.mp4') ? ['-movflags', '+faststart'] : []), part,
  ]);
  fs.renameSync(part, out); // appear complete in the library folder (no half-written files for the scanner)
}

const [mode, target, ...rest] = process.argv.slice(2);
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-media-'));
try {
  if (mode === 'episodes') {
    const [prefix = 'Episode - S01E', secs = '240', count = '2'] = rest;
    const seconds = Number(secs);
    const intro = path.join(tmp, 'intro.wav');
    const credits = path.join(tmp, 'credits.wav');
    tones(intro, 30, 777);
    tones(credits, 40, 999);
    const expected = [];
    for (let e = 1; e <= Number(count); e++) {
      const offset = 8 + (e - 1) * 17;
      const pre = path.join(tmp, `pre${e}.wav`);
      const mid = path.join(tmp, `mid${e}.wav`);
      tones(pre, offset, 100 + e);
      tones(mid, seconds - offset - 30 - 40, 200 + e);
      const file = path.join(target, `${prefix}${String(e).padStart(2, '0')}.mkv`);
      video(file, seconds, [pre, intro, mid, credits], tmp);
      expected.push({ file, intro: [offset, offset + 30], credits: [seconds - 40, seconds] });
    }
    console.log(JSON.stringify(expected));
  } else if (mode === 'movie') {
    const seconds = Number(rest[0] ?? 600);
    const a = path.join(tmp, 'a.wav');
    tones(a, seconds, 31);
    video(target, seconds, [a], tmp);
    console.log(JSON.stringify({ file: target }));
  } else {
    console.error('Bruk: test-media.mjs episodes <mappe> <prefiks> [sekunder] [antall] | movie <fil> [sekunder]');
    process.exit(2);
  }
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
