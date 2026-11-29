import fs from 'node:fs';
import path from 'node:path';
import { get, run } from '../db.js';
import { paths, config } from '../config.js';
import { run as exec } from '../library/probe.js';
import { decodeSubtitle, parseCues, toSrt, type Cue } from './format.js';
import type { SubtitleRow } from '../items.js';
import { isTextSub } from '../items.js';
import { newId, now, HttpError } from '../util/misc.js';
import { normalizeLang } from '../util/lang.js';

const inflight = new Map<string, Promise<Cue[]>>();

export function getSubtitle(id: string) {
  return get<SubtitleRow>('SELECT * FROM subtitles WHERE id = ?', id);
}

async function ffmpegToSrt(args: string[]): Promise<string> {
  const { stdout, code, stderr } = await exec(config.ffmpeg, ['-v', 'error', ...args, '-f', 'srt', '-'], { timeoutMs: 10 * 60_000 });
  if (code !== 0) throw new Error(`Undertekstkonvertering feilet: ${stderr.slice(0, 200)}`);
  return stdout.toString('utf8');
}

/** Load the cues for a subtitle, extracting / converting and caching as needed. */
export async function loadCues(sub: SubtitleRow, original = false): Promise<Cue[]> {
  if (!isTextSub(sub.format)) throw new HttpError(415, 'Bildebaserte undertekster kan ikke vises som tekst');
  if (!original && sub.edited_path && fs.existsSync(sub.edited_path)) {
    return parseCues(fs.readFileSync(sub.edited_path, 'utf8'));
  }
  const key = `${sub.id}:${original}`;
  const existing = inflight.get(key);
  if (existing) return existing;
  const p = (async () => {
    const cache = path.join(paths.subtitles, `${sub.id}.srt`);
    if (fs.existsSync(cache)) return parseCues(fs.readFileSync(cache, 'utf8'));
    let text: string;
    if (sub.source === 'embedded') {
      const src = get<{ path: string }>('SELECT path FROM media_sources WHERE id = ?', sub.media_source_id!);
      if (!src) throw new HttpError(404, 'Mediefil mangler');
      text = await ffmpegToSrt(['-i', src.path, '-map', `0:${sub.stream_index}`]);
    } else {
      if (!sub.path || !fs.existsSync(sub.path)) throw new HttpError(404, 'Undertekstfil mangler');
      const ext = path.extname(sub.path).toLowerCase();
      if (ext === '.srt' || ext === '.vtt') {
        text = decodeSubtitle(fs.readFileSync(sub.path));
      } else {
        // .ass/.ssa/.smi/.sub → let ffmpeg convert (re-encode to UTF-8 first)
        const decoded = decodeSubtitle(fs.readFileSync(sub.path));
        const tmp = path.join(paths.subtitles, `${sub.id}.src${ext}`);
        fs.writeFileSync(tmp, decoded, 'utf8');
        try {
          text = await ffmpegToSrt(['-sub_charenc', 'UTF-8', '-i', tmp]);
        } finally {
          fs.rmSync(tmp, { force: true });
        }
      }
    }
    const cues = parseCues(text);
    fs.writeFileSync(cache, toSrt(cues), 'utf8');
    return cues;
  })();
  inflight.set(key, p);
  try {
    return await p;
  } finally {
    inflight.delete(key);
  }
}

export function saveEditedCues(sub: SubtitleRow, cues: Cue[]) {
  const file = path.join(paths.subtitles, `${sub.id}.edited.srt`);
  fs.writeFileSync(file, toSrt(cues), 'utf8');
  run('UPDATE subtitles SET edited_path = ? WHERE id = ?', file, sub.id);
}

export function revertEdits(sub: SubtitleRow) {
  if (sub.edited_path) fs.rmSync(sub.edited_path, { force: true });
  run('UPDATE subtitles SET edited_path = NULL WHERE id = ?', sub.id);
}

/** Store a subtitle (downloaded from a provider or uploaded by the user). */
export function addSubtitleFile(opts: {
  itemId: string;
  mediaSourceId: string | null;
  source: 'downloaded' | 'uploaded';
  content: string | Buffer;
  fileName: string;
  language: string | null;
  title?: string | null;
  forced?: boolean;
  hearingImpaired?: boolean;
  provider?: string;
  providerId?: string;
}) {
  const id = newId();
  const ext = (path.extname(opts.fileName).toLowerCase() || '.srt').replace(/[^.a-z0-9]/g, '');
  const text = typeof opts.content === 'string' ? opts.content : decodeSubtitle(opts.content);
  const file = path.join(paths.subtitles, `${id}.orig${ext}`);
  fs.writeFileSync(file, text, 'utf8');
  const format = ext === '.srt' ? 'subrip' : ext === '.vtt' ? 'webvtt' : ext.slice(1);
  if ((ext === '.srt' || ext === '.vtt') && parseCues(text).length === 0) {
    fs.rmSync(file, { force: true });
    throw new HttpError(400, 'Fant ingen gyldige undertekster i filen');
  }
  run(
    `INSERT INTO subtitles (id, item_id, media_source_id, source, language, title, format, forced, hearing_impaired, path, provider, provider_id, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id, opts.itemId, opts.mediaSourceId, opts.source, normalizeLang(opts.language), opts.title ?? null, format,
    opts.forced ? 1 : 0, opts.hearingImpaired ? 1 : 0, file, opts.provider ?? null, opts.providerId ?? null, now(),
  );
  return getSubtitle(id)!;
}

export function deleteSubtitle(sub: SubtitleRow) {
  if (sub.source === 'embedded' || sub.source === 'external') throw new HttpError(400, 'Kan bare slette nedlastede eller opplastede undertekster');
  for (const p of [sub.path, sub.edited_path, path.join(paths.subtitles, `${sub.id}.srt`)]) if (p) fs.rmSync(p, { force: true });
  run('DELETE FROM subtitles WHERE id = ?', sub.id);
}
