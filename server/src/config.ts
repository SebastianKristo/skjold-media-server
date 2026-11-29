import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));

function env(name: string, fallback: string): string {
  const v = process.env[name];
  return v && v.length > 0 ? v : fallback;
}

function packageVersion(): string {
  // dev: server/src → server/package.json · prod: /app/server/dist → /app/server/package.json
  for (const p of [path.join(here, '..', 'package.json'), path.join(here, '..', '..', 'package.json')]) {
    try {
      const v = JSON.parse(fs.readFileSync(p, 'utf8')).version;
      if (typeof v === 'string') return v;
    } catch { /* try next */ }
  }
  return '0.0.0';
}

export const config = {
  version: env('SKJOLD_VERSION', packageVersion()),
  port: Number(env('SKJOLD_PORT', '7979')),
  host: env('SKJOLD_HOST', '0.0.0.0'),
  dataDir: path.resolve(env('SKJOLD_DATA_DIR', path.join(process.cwd(), 'data'))),
  webDir: path.resolve(env('SKJOLD_WEB_DIR', path.join(here, '..', '..', 'web', 'dist'))),
  ffmpeg: env('SKJOLD_FFMPEG', 'ffmpeg'),
  ffprobe: env('SKJOLD_FFPROBE', 'ffprobe'),
  /** Initial library folders created on first start, e.g. "movies:/media/movies;shows:/media/tv" */
  initialLibraries: env('SKJOLD_LIBRARIES', ''),
  tmdbApiKey: env('TMDB_API_KEY', ''),
  scanIntervalHours: Number(env('SKJOLD_SCAN_INTERVAL_HOURS', '6')),
  watchFs: env('SKJOLD_WATCH_FS', '1') === '1',
};

export const paths = {
  db: path.join(config.dataDir, 'skjold.db'),
  images: path.join(config.dataDir, 'cache', 'images'),
  transcode: path.join(config.dataDir, 'transcode'),
  subtitles: path.join(config.dataDir, 'subtitles'),
  downloads: path.join(config.dataDir, 'downloads'),
};

for (const p of Object.values(paths)) {
  if (!p.endsWith('.db')) fs.mkdirSync(p, { recursive: true });
}
fs.mkdirSync(config.dataDir, { recursive: true });
