/** What the local ffmpeg can do (filters / encoders / hwaccels) – read once at start, used to disable options that can't work. */
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import { config } from '../config.js';

interface Caps {
  ready: boolean;
  version: string | null;
  filters: Set<string>;
  encoders: Set<string>;
  hwaccels: Set<string>;
}

const caps: Caps = { ready: false, version: null, filters: new Set(), encoders: new Set(), hwaccels: new Set() };

function out(args: string[]): Promise<string> {
  return new Promise((resolve) => {
    try {
      const p = spawn(config.ffmpeg, ['-hide_banner', ...args], { stdio: ['ignore', 'pipe', 'pipe'] });
      let s = '';
      p.stdout.on('data', (d) => (s += d));
      p.stderr.on('data', (d) => (s += d));
      p.on('error', () => resolve(''));
      p.on('close', () => resolve(s));
      setTimeout(() => p.kill('SIGKILL'), 10_000).unref();
    } catch {
      resolve('');
    }
  });
}

let started: Promise<void> | null = null;
export function detectCapabilities(): Promise<void> {
  if (started) return started;
  started = (async () => {
    const [filters, encoders, hw, ver] = await Promise.all([out(['-filters']), out(['-encoders']), out(['-hwaccels']), out(['-version'])]);
    for (const l of filters.split('\n')) {
      const m = l.match(/^\s*[.TSC]{3}\s+(\S+)/);
      if (m) caps.filters.add(m[1]!);
    }
    for (const l of encoders.split('\n')) {
      const m = l.match(/^\s*V[.FSXBD]{5}\s+(\S+)/);
      if (m) caps.encoders.add(m[1]!);
    }
    for (const l of hw.split('\n').slice(1)) if (/^\w+$/.test(l.trim())) caps.hwaccels.add(l.trim());
    caps.version = ver.match(/ffmpeg version (\S+)/)?.[1] ?? null;
    caps.ready = true;
  })();
  return started;
}

export const hasFilter = (name: string) => caps.filters.has(name);

export function capabilities() {
  const dri = (() => {
    try {
      return fs.readdirSync('/dev/dri').filter((d) => d.startsWith('render')).map((d) => `/dev/dri/${d}`);
    } catch {
      return [] as string[];
    }
  })();
  return {
    ready: caps.ready,
    ffmpegVersion: caps.version,
    toneMap: { zscale: caps.filters.has('zscale') && caps.filters.has('tonemap'), bt2390: caps.filters.has('tonemapx') },
    encoders: {
      vaapi: caps.encoders.has('h264_vaapi'),
      qsv: caps.encoders.has('h264_qsv'),
      nvenc: caps.encoders.has('h264_nvenc'),
      videotoolbox: caps.encoders.has('h264_videotoolbox'),
      libx264: caps.encoders.has('libx264'),
    },
    hwaccels: [...caps.hwaccels],
    renderDevices: dri,
  };
}
