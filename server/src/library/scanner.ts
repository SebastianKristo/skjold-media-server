import fs from 'node:fs';
import path from 'node:path';
import { all, get, run, tx, json } from '../db.js';
import { newId, now, normalizeTitle, sortTitle, pool } from '../util/misc.js';
import { enqueue, type Progress } from '../tasks.js';
import {
  parseMovie, parseEpisode, parseSeasonDir, parseSubtitleName, isExtra, isVideoFile, isSubtitleFile, IMAGE_NAMES,
} from './parser.js';
import { probe } from './probe.js';
import { normalizeLang } from '../util/lang.js';
import { paths } from '../config.js';
import { getSettings } from '../settings.js';
import { decideMissing, markTrashed, removeEmptyItems, rootReadable, unTrash } from '../admin/libraryAuto.js';

export interface LibraryRow {
  id: string;
  name: string;
  type: 'movies' | 'shows';
  paths: string;
  last_scan_at: string | null;
}

const SKIP_DIR = /^(\.|@eaDir|#recycle|\$RECYCLE\.BIN|System Volume Information|lost\+found|\.grab)/i;

async function walk(root: string, out: string[], subs: string[], images: string[]) {
  let entries: fs.Dirent[];
  try {
    entries = await fs.promises.readdir(root, { withFileTypes: true });
  } catch {
    return;
  }
  for (const e of entries) {
    const full = path.join(root, e.name);
    if (e.isDirectory()) {
      if (SKIP_DIR.test(e.name)) continue;
      await walk(full, out, subs, images);
    } else if (e.isFile() || e.isSymbolicLink()) {
      if (e.name.startsWith('.')) continue;
      if (isVideoFile(full)) out.push(full);
      else if (isSubtitleFile(full)) subs.push(full);
      else if (/\.(jpe?g|png|webp)$/i.test(e.name)) images.push(full);
    }
  }
}

export function scanLibraryTask(libraryId: string, full = false) {
  const lib = get<LibraryRow>('SELECT * FROM libraries WHERE id = ?', libraryId);
  if (!lib) throw new Error('Bibliotek finnes ikke');
  return enqueue('scan', 'scan', `Skanner ${lib.name}`, (p) => scanLibrary(lib, full, p), `scan:${libraryId}`);
}

interface ExistingSource {
  id: string;
  item_id: string;
  path: string;
  size: number;
  mtime: number;
}

export async function scanLibrary(lib: LibraryRow, full: boolean, progress: Progress) {
  const roots: string[] = json(lib.paths, []);
  const files: string[] = [];
  const subFiles: string[] = [];
  const imageFiles: string[] = [];
  for (const r of roots) await walk(r, files, subFiles, imageFiles);

  const existing = new Map<string, ExistingSource>();
  for (const s of all<ExistingSource>(
    'SELECT ms.id, ms.item_id, ms.path, ms.size, ms.mtime FROM media_sources ms JOIN items i ON i.id = ms.item_id WHERE i.library_id = ?',
    lib.id,
  ))
    existing.set(s.path, s);

  const seen = new Set<string>();
  const changedItems = new Set<string>();
  const newSeasons = new Set<string>();
  let done = 0;
  const videoFiles = files.filter((f) => {
    const root = roots.find((r) => f.startsWith(path.resolve(r) + path.sep) || f.startsWith(r));
    return root ? !isExtra(f, root) : true;
  });

  await pool(videoFiles, 4, async (file) => {
    const root = roots.find((r) => file.startsWith(r)) ?? roots[0]!;
    seen.add(file);
    try {
      const st = await fs.promises.stat(file);
      const ex = existing.get(file);
      if (ex && !full && ex.size === st.size && ex.mtime === Math.floor(st.mtimeMs)) return;
      const info = await probe(file);
      const itemId = lib.type === 'movies' ? upsertMovie(lib, root, file) : upsertEpisode(lib, root, file, newSeasons);
      if (!itemId) return;
      saveSource(itemId, file, st, info, ex?.id);
      changedItems.add(itemId);
    } catch (e: any) {
      console.warn(`[scan] ${file}: ${e?.message ?? e}`);
    } finally {
      done++;
      progress((done / Math.max(1, videoFiles.length)) * 0.8, `Skanner ${lib.name} (${done}/${videoFiles.length})`);
    }
  });

  // Removed files: deleted right away («Tøm papirkurven automatisk») or kept in the trash; never when the folder is offline
  const missing = [...existing].filter(([p]) => !seen.has(p)).map(([p, s]) => ({ id: s.id, path: p }));
  const decision = decideMissing(missing, roots, getSettings().libraryEmptyTrash !== false, rootReadable);
  tx(() => {
    for (const id of decision.remove) run('DELETE FROM media_sources WHERE id = ?', id);
    markTrashed(lib.id, decision.trash);
    unTrash([...existing].filter(([p]) => seen.has(p)).map(([, s]) => s.id));
    // Remove playable items without sources, then empty seasons/shows
    removeEmptyItems(lib.id);
  });

  scanExternalSubtitles(lib, subFiles);
  applyLocalArtwork(lib, imageFiles);
  run('UPDATE libraries SET last_scan_at = ? WHERE id = ?', now(), lib.id);
  progress(0.9, `Henter metadata for ${lib.name}`);

  // Metadata for new / changed items
  const { refreshLibraryMetadata } = await import('../metadata/matcher.js');
  await refreshLibraryMetadata(lib.id, full, (p) => progress(0.9 + p * 0.1));

  // Segment detection for seasons that changed
  const { queueSegmentDetectionForLibrary } = await import('../segments/detect.js');
  // «… og når media legges til» (Biblioteker › Innstillinger); «som planlagt oppgave» runs in the maintenance window
  queueSegmentDetectionForLibrary(lib.id, [...changedItems]);
  if (getSettings().trickplayMode === 'scheduledAndAdded') {
    const { queueTrickplay } = await import('../trickplay.js');
    queueTrickplay([...changedItems]);
  }
}

function upsertMovie(lib: LibraryRow, root: string, file: string): string {
  const parsed = parseMovie(file, root);
  const key = `movie:${parsed.ids.tmdb ?? ''}:${normalizeTitle(parsed.title)}:${parsed.year ?? ''}`;
  const existing = get<{ id: string }>('SELECT id FROM items WHERE library_id = ? AND match_key = ?', lib.id, key);
  if (existing) return existing.id;
  // Already attached to another item (re-probe of a file whose item was re-identified)?
  const src = get<{ item_id: string }>('SELECT item_id FROM media_sources WHERE path = ?', file);
  if (src) return src.item_id;
  const id = newId();
  const t = now();
  run(
    `INSERT INTO items (id, library_id, type, title, sort_title, year, tmdb_id, imdb_id, path, match_key, added_at, updated_at)
     VALUES (?, ?, 'movie', ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id, lib.id, parsed.title, sortTitle(parsed.title).toLowerCase(), parsed.year, parsed.ids.tmdb ?? null, parsed.ids.imdb ?? null,
    path.dirname(file), key, t, t,
  );
  return id;
}

function showDirFor(root: string, file: string): string {
  const rel = path.relative(root, file).split(path.sep);
  return rel.length > 1 ? path.join(root, rel[0]!) : path.dirname(file);
}

function upsertEpisode(lib: LibraryRow, root: string, file: string, newSeasons: Set<string>): string | null {
  const showDir = showDirFor(root, file);
  const parsed = parseEpisode(file, showDir);
  if (!parsed) {
    console.warn(`[scan] kunne ikke tolke episode: ${file}`);
    return null;
  }
  const t = now();
  const showKey = `show:${showDir}`;
  let show = get<{ id: string }>('SELECT id FROM items WHERE library_id = ? AND match_key = ?', lib.id, showKey);
  if (!show) {
    show = { id: newId() };
    run(
      `INSERT INTO items (id, library_id, type, title, sort_title, year, tmdb_id, imdb_id, tvdb_id, path, match_key, added_at, updated_at)
       VALUES (?, ?, 'show', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      show.id, lib.id, parsed.showTitle, sortTitle(parsed.showTitle).toLowerCase(), parsed.showYear,
      parsed.showIds.tmdb ?? null, parsed.showIds.imdb ?? null, parsed.showIds.tvdb ?? null, showDir, showKey, t, t,
    );
  }
  const seasonKey = `${show.id}:s${parsed.season}`;
  let season = get<{ id: string }>('SELECT id FROM items WHERE library_id = ? AND match_key = ?', lib.id, seasonKey);
  if (!season) {
    season = { id: newId() };
    const title = parsed.season === 0 ? 'Spesialepisoder' : `Sesong ${parsed.season}`;
    const seasonDir = parseSeasonDir(path.basename(path.dirname(file))) !== null ? path.dirname(file) : showDir;
    run(
      `INSERT INTO items (id, library_id, type, parent_id, show_id, title, sort_title, season_number, path, match_key, added_at, updated_at)
       VALUES (?, ?, 'season', ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      season.id, lib.id, show.id, show.id, title, String(parsed.season).padStart(4, '0'), parsed.season, seasonDir, seasonKey, t, t,
    );
  }
  newSeasons.add(season.id);
  run('UPDATE items SET updated_at = ? WHERE id IN (?, ?)', t, show.id, season.id);
  const epKey = `${show.id}:s${parsed.season}e${parsed.episode}`;
  const ep = get<{ id: string }>('SELECT id FROM items WHERE library_id = ? AND match_key = ?', lib.id, epKey);
  if (ep) return ep.id;
  const id = newId();
  run(
    `INSERT INTO items (id, library_id, type, parent_id, show_id, season_id, title, sort_title, season_number, episode_number, episode_end, path, match_key, added_at, updated_at)
     VALUES (?, ?, 'episode', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id, lib.id, season.id, show.id, season.id, parsed.episodeTitle ?? `Episode ${parsed.episode}`,
    String(parsed.episode).padStart(5, '0'), parsed.season, parsed.episode, parsed.episodeEnd, file, epKey, t, t,
  );
  return id;
}

function saveSource(itemId: string, file: string, st: fs.Stats, info: Awaited<ReturnType<typeof probe>>, existingId?: string) {
  tx(() => {
    const id = existingId ?? newId();
    if (existingId) {
      run('DELETE FROM fingerprints WHERE media_source_id = ?', existingId);
      fs.rmSync(path.join(paths.subtitles, `${existingId}.srt`), { force: true });
      run(
        `UPDATE media_sources SET item_id = ?, container = ?, size = ?, mtime = ?, duration = ?, bitrate = ?, video = ?, audio = ?, subs = ?, chapters = ?, probed_at = ? WHERE id = ?`,
        itemId, info.container, st.size, Math.floor(st.mtimeMs), info.duration, info.bitrate, JSON.stringify(info.video),
        JSON.stringify(info.audio), JSON.stringify(info.subs), JSON.stringify(info.chapters), now(), id,
      );
    } else {
      run(
        `INSERT INTO media_sources (id, item_id, path, container, size, mtime, duration, bitrate, video, audio, subs, chapters, probed_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        id, itemId, file, info.container, st.size, Math.floor(st.mtimeMs), info.duration, info.bitrate, JSON.stringify(info.video),
        JSON.stringify(info.audio), JSON.stringify(info.subs), JSON.stringify(info.chapters), now(),
      );
    }
    // Embedded subtitles: replace rows (keep user offset by language/index)
    const old = all<{ stream_index: number; offset_ms: number; edited_path: string | null; id: string }>(
      "SELECT id, stream_index, offset_ms, edited_path FROM subtitles WHERE media_source_id = ? AND source = 'embedded'",
      id,
    );
    const oldByIndex = new Map(old.map((o) => [o.stream_index, o]));
    const keep = new Set<string>();
    for (const s of info.subs) {
      const prev = oldByIndex.get(s.index);
      if (prev) {
        keep.add(prev.id);
        run(
          'UPDATE subtitles SET language = ?, title = ?, format = ?, forced = ?, is_default = ?, hearing_impaired = ? WHERE id = ?',
          s.language, s.title, s.codec, s.forced ? 1 : 0, s.default ? 1 : 0, s.hearingImpaired ? 1 : 0, prev.id,
        );
      } else {
        run(
          `INSERT INTO subtitles (id, item_id, media_source_id, source, stream_index, language, title, format, forced, is_default, hearing_impaired, created_at)
           VALUES (?, ?, ?, 'embedded', ?, ?, ?, ?, ?, ?, ?, ?)`,
          newId(), itemId, id, s.index, s.language, s.title, s.codec, s.forced ? 1 : 0, s.default ? 1 : 0, s.hearingImpaired ? 1 : 0, now(),
        );
      }
    }
    for (const o of old) if (!keep.has(o.id)) run('DELETE FROM subtitles WHERE id = ?', o.id);
    if (info.duration) run('UPDATE items SET runtime = COALESCE(runtime, ?) WHERE id = ?', info.duration, itemId);
  });
}

function scanExternalSubtitles(lib: LibraryRow, subFiles: string[]) {
  const sources = all<{ id: string; item_id: string; path: string }>(
    'SELECT ms.id, ms.item_id, ms.path FROM media_sources ms JOIN items i ON i.id = ms.item_id WHERE i.library_id = ?',
    lib.id,
  );
  const byDir = new Map<string, { id: string; item_id: string; path: string; base: string }[]>();
  for (const s of sources) {
    const d = path.dirname(s.path);
    const arr = byDir.get(d) ?? [];
    arr.push({ ...s, base: path.basename(s.path, path.extname(s.path)) });
    byDir.set(d, arr);
  }
  const existing = new Set(all<{ path: string }>("SELECT path FROM subtitles WHERE source = 'external'").map((r) => r.path));
  const present = new Set(subFiles);
  tx(() => {
    for (const sub of subFiles) {
      if (existing.has(sub)) continue;
      let dir = path.dirname(sub);
      let candidates = byDir.get(dir);
      if (!candidates && /^(subs?|subtitles|undertekster)$/i.test(path.basename(dir))) {
        dir = path.dirname(dir);
        candidates = byDir.get(dir);
      }
      if (!candidates?.length) continue;
      const subBase = path.basename(sub).toLowerCase();
      const match = candidates.find((c) => subBase.startsWith(c.base.toLowerCase())) ?? (candidates.length === 1 ? candidates[0] : undefined);
      if (!match) continue;
      const parsed = parseSubtitleName(sub, match.base);
      const ext = path.extname(sub).slice(1).toLowerCase();
      run(
        `INSERT INTO subtitles (id, item_id, media_source_id, source, language, title, format, forced, is_default, hearing_impaired, path, created_at)
         VALUES (?, ?, ?, 'external', ?, ?, ?, ?, ?, ?, ?, ?)`,
        newId(), match.item_id, match.id, normalizeLang(parsed.language), parsed.title, ext === 'srt' ? 'subrip' : ext,
        parsed.forced ? 1 : 0, parsed.isDefault ? 1 : 0, parsed.hearingImpaired ? 1 : 0, sub, now(),
      );
    }
    // Remove vanished external subtitle files
    for (const p of existing) if (!present.has(p) && !fs.existsSync(p)) run("DELETE FROM subtitles WHERE source = 'external' AND path = ?", p);
  });
}

function applyLocalArtwork(lib: LibraryRow, images: string[]) {
  const byDir = new Map<string, string[]>();
  for (const img of images) {
    const d = path.dirname(img);
    byDir.set(d, [...(byDir.get(d) ?? []), img]);
  }
  const find = (dir: string, names: string[]) => {
    const imgs = byDir.get(dir) ?? [];
    for (const n of names) {
      const hit = imgs.find((i) => path.basename(i, path.extname(i)).toLowerCase() === n);
      if (hit) return hit;
    }
    return null;
  };
  const items = all<{ id: string; type: string; path: string; poster: string | null; backdrop: string | null; logo: string | null; season_number: number | null; locked_fields: string }>(
    "SELECT id, type, path, poster, backdrop, logo, season_number, locked_fields FROM items WHERE library_id = ? AND type IN ('movie','show','season')",
    lib.id,
  );
  for (const it of items) {
    if (!it.path) continue;
    const locked: string[] = json(it.locked_fields, []);
    const names = it.type === 'season'
      ? [`season${String(it.season_number).padStart(2, '0')}-poster`, `season${String(it.season_number).padStart(2, '0')}`, ...IMAGE_NAMES.poster]
      : IMAGE_NAMES.poster;
    const dir = it.type === 'season' ? it.path : it.path;
    const poster = find(dir, names) ?? (it.type === 'season' ? find(path.dirname(dir), [`season${String(it.season_number).padStart(2, '0')}-poster`]) : null);
    const backdrop = it.type !== 'season' ? find(dir, IMAGE_NAMES.backdrop) : null;
    const logo = it.type !== 'season' ? find(dir, IMAGE_NAMES.logo) : null;
    // Local artwork wins over remote artwork (user curated it), unless the user locked the field.
    if (poster && !locked.includes('poster')) run('UPDATE items SET poster = ? WHERE id = ?', `file:${poster}`, it.id);
    if (backdrop && !locked.includes('backdrop')) run('UPDATE items SET backdrop = ? WHERE id = ?', `file:${backdrop}`, it.id);
    if (logo && !locked.includes('logo')) run('UPDATE items SET logo = ? WHERE id = ?', `file:${logo}`, it.id);
  }
}

/** Debounced filesystem watcher that rescans a library when files change. */
export function watchLibraries() {
  const watchers: fs.FSWatcher[] = [];
  const timers = new Map<string, NodeJS.Timeout>();
  for (const lib of all<LibraryRow>('SELECT * FROM libraries')) {
    for (const p of json<string[]>(lib.paths, [])) {
      try {
        const w = fs.watch(p, { recursive: true }, (_evt, name) => {
          if (!name || !(isVideoFile(String(name)) || isSubtitleFile(String(name)))) return;
          clearTimeout(timers.get(lib.id));
          timers.set(lib.id, setTimeout(() => scanLibraryTask(lib.id), 30_000));
        });
        watchers.push(w);
      } catch (e: any) {
        console.warn(`[watch] ${p}: ${e?.message}`);
      }
    }
  }
  return () => watchers.forEach((w) => w.close());
}
