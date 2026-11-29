import path from 'node:path';
import { isLangToken, normalizeLang } from '../util/lang.js';

export const VIDEO_EXTS = new Set([
  '.mkv', '.mp4', '.m4v', '.avi', '.mov', '.wmv', '.ts', '.m2ts', '.mts', '.webm', '.flv', '.mpg', '.mpeg',
  '.ogv', '.3gp', '.vob', '.divx', '.iso_skip',
]);
export const SUBTITLE_EXTS = new Set(['.srt', '.vtt', '.ass', '.ssa', '.sub', '.sup', '.smi']);
export const IMAGE_NAMES = {
  poster: ['poster', 'folder', 'cover', 'default', 'movie'],
  backdrop: ['fanart', 'backdrop', 'background', 'art'],
  logo: ['logo', 'clearlogo'],
};

const EXTRA_DIRS = /^(extras?|featurettes?|behind the scenes|deleted scenes|interviews?|scenes|shorts|trailers?|samples?|other|bonus)$/i;
const EXTRA_SUFFIX = /[-_. ](trailer|sample|featurette|behindthescenes|deleted|extra|interview|scene|short)$/i;

/** Tokens that mark the end of the title in scene-style names. */
const JUNK = new RegExp(
  '\\b(' +
    [
      '2160p', '1080p', '1080i', '720p', '576p', '480p', '4k', 'uhd', 'hdr', 'hdr10', 'hdr10plus', 'dv', 'dovi',
      'bluray', 'blu-ray', 'bdrip', 'brrip', 'bdremux', 'remux', 'web-dl', 'webdl', 'webrip', 'web', 'hdtv', 'dvdrip',
      'dvd', 'dvdscr', 'hdrip', 'hdcam', 'cam', 'ts', 'x264', 'x265', 'h264', 'h265', 'h.264', 'h.265', 'hevc', 'avc',
      'xvid', 'divx', 'aac', 'ac3', 'eac3', 'dts', 'dts-hd', 'truehd', 'atmos', 'ddp5', 'dd5', 'flac', '10bit',
      'proper', 'repack', 'extended', 'unrated', 'directors cut', "director's cut", 'remastered', 'imax', 'internal',
      'limited', 'multi', 'dual', 'nordic', 'norsk', 'subs', 'nf', 'amzn', 'dsnp', 'hmax', 'atvp', 'max',
    ]
      .map((t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
      .join('|') +
    ')\\b',
  'i',
);

export interface ProviderIds {
  tmdb?: number;
  imdb?: string;
  tvdb?: number;
}

/** Jellyfin / Plex style id tags: "{tmdb-123}", "[tmdbid-123]", "{imdb-tt0123}", "[tvdbid=1234]" */
export function extractIds(s: string): { ids: ProviderIds; rest: string } {
  const ids: ProviderIds = {};
  const rest = s.replace(/[[{(]\s*(tmdb|tmdbid|imdb|imdbid|tvdb|tvdbid)\s*[-=: ]\s*([a-z0-9]+)\s*[\]})]/gi, (_m, k: string, v: string) => {
    const key = k.toLowerCase().replace('id', '');
    if (key === 'tmdb' && /^\d+$/.test(v)) ids.tmdb = Number(v);
    else if (key === 'imdb' && /^tt\d+$/i.test(v)) ids.imdb = v.toLowerCase();
    else if (key === 'tvdb' && /^\d+$/.test(v)) ids.tvdb = Number(v);
    return ' ';
  });
  const imdbBare = rest.match(/\b(tt\d{7,9})\b/i);
  if (imdbBare && !ids.imdb) ids.imdb = imdbBare[1]!.toLowerCase();
  return { ids, rest };
}

function cleanTitle(raw: string): string {
  let s = raw;
  s = s.replace(/\[[^\]]*\]/g, ' '); // [group] tags
  // dots/underscores as separators (keep dots inside abbreviations like "S.W.A.T" roughly)
  if (!/\s/.test(s) || (s.match(/\./g)?.length ?? 0) >= 2) s = s.replace(/[._]/g, ' ');
  s = s.replace(/_/g, ' ');
  const junk = s.match(JUNK);
  if (junk && junk.index !== undefined && junk.index > 0) s = s.slice(0, junk.index);
  s = s.replace(/\(\s*\)/g, ' ');
  s = s.replace(/\s+-\s*$/, '');
  s = s.replace(/[-\s]+$/g, '').replace(/^[-\s]+/g, '');
  return s.replace(/\s+/g, ' ').trim();
}

export interface ParsedMovie {
  title: string;
  year: number | null;
  ids: ProviderIds;
  edition: string | null;
}

function parseTitleYear(name: string): { title: string; year: number | null; ids: ProviderIds } {
  const { ids, rest } = extractIds(name);
  // Find the last plausible year token that is not at the very start (e.g. "2001 A Space Odyssey 1968")
  const re = /(?:^|[\s.([_-])((?:19|20)\d{2})(?=$|[\s.)\]_-])/g;
  let m: RegExpExecArray | null;
  let best: { idx: number; year: number } | null = null;
  const maxYear = new Date().getFullYear() + 2;
  while ((m = re.exec(rest))) {
    const y = Number(m[1]);
    const idx = m.index + m[0].indexOf(m[1]!);
    if (y >= 1888 && y <= maxYear && idx > 0) best = { idx, year: y };
  }
  if (best) {
    const title = cleanTitle(rest.slice(0, best.idx).replace(/[([]\s*$/, ''));
    if (title) return { title, year: best.year, ids };
  }
  return { title: cleanTitle(rest), year: null, ids };
}

export function parseMovie(filePath: string, libraryRoot?: string): ParsedMovie {
  const ext = path.extname(filePath);
  const base = path.basename(filePath, ext);
  const dir = path.dirname(filePath);
  const dirName = path.basename(dir);
  const edition = base.match(/\{edition-([^}]+)\}/i)?.[1] ?? null;
  const fromFile = parseTitleYear(base.replace(/\{edition-[^}]+\}/i, '').replace(/\s-\s(cd|part|disc|pt)\s*\d+$/i, ''));
  const isRoot = libraryRoot ? path.resolve(dir) === path.resolve(libraryRoot) : false;
  if (!isRoot && dirName && !/^(movies|filmer|film|video|videos|media)$/i.test(dirName)) {
    const fromDir = parseTitleYear(dirName);
    // Folder "Title (Year)" is the most reliable source (Plex/Jellyfin convention)
    if (fromDir.year && fromDir.title) {
      return {
        title: fromDir.title,
        year: fromDir.year,
        ids: { ...fromDir.ids, ...fromFile.ids },
        edition,
      };
    }
    if (!fromFile.year && Object.keys(fromDir.ids).length) {
      return { ...fromFile, ids: { ...fromDir.ids, ...fromFile.ids }, edition };
    }
  }
  return { ...fromFile, edition };
}

export interface ParsedEpisode {
  showTitle: string;
  showYear: number | null;
  showIds: ProviderIds;
  season: number;
  episode: number;
  episodeEnd: number | null;
  episodeTitle: string | null;
}

const SEASON_DIR = /^(?:season|sesong|series|staffel|saison|temporada|s)[\s._-]*(\d{1,4})$/i;
const SPECIALS_DIR = /^(specials?|spesial|extras? ?episodes?|season 0+)$/i;

export function parseSeasonDir(name: string): number | null {
  if (SPECIALS_DIR.test(name)) return 0;
  const m = name.match(SEASON_DIR);
  return m ? Number(m[1]) : null;
}

/**
 * Parse an episode path. `showDir` is the top folder of the show (directly under the library root).
 */
export function parseEpisode(filePath: string, showDir: string): ParsedEpisode | null {
  const ext = path.extname(filePath);
  const base = path.basename(filePath, ext);
  const showFolder = path.basename(showDir);
  const show = parseTitleYear(showFolder);
  const parentDir = path.basename(path.dirname(filePath));
  const dirSeason = path.resolve(path.dirname(filePath)) !== path.resolve(showDir) ? parseSeasonDir(parentDir) : null;

  let season: number | null = null;
  let episode: number | null = null;
  let episodeEnd: number | null = null;
  let titleStart = -1;

  const patterns: RegExp[] = [
    /\bS(\d{1,4})[\s._-]*E(\d{1,4})(?:[\s._-]*(?:E|-E?)(\d{1,4}))?/i, // S01E02, S01E02E03, S01E02-03
    /\b(\d{1,2})x(\d{1,3})(?:[-x](\d{1,3}))?\b/i, // 1x02
    /\bSeason[\s._-]*(\d{1,3})[\s._-]*Episode[\s._-]*(\d{1,4})/i,
    /\bSesong[\s._-]*(\d{1,3})[\s._-]*Episode[\s._-]*(\d{1,4})/i,
  ];
  for (const re of patterns) {
    const m = base.match(re);
    if (m) {
      season = Number(m[1]);
      episode = Number(m[2]);
      episodeEnd = m[3] ? Number(m[3]) : null;
      titleStart = (m.index ?? 0) + m[0].length;
      break;
    }
  }
  if (episode === null) {
    // "E02", "Ep 2", "Episode 2", "Episode.02" with season from folder
    const m = base.match(/(?:^|[\s._-])(?:E|Ep|Episode|Episode\.)[\s._-]*(\d{1,4})\b/i) ?? base.match(/^(\d{1,3})(?=[\s._-]|$)/);
    if (m) {
      episode = Number(m[1]);
      season = dirSeason ?? 1;
      titleStart = (m.index ?? 0) + m[0].length;
    }
  }
  if (episode === null || season === null) return null;
  if (dirSeason !== null && dirSeason !== season && dirSeason !== 0) {
    // trust the filename but if season dir says 0 (specials) keep 0
  }
  if (dirSeason === 0) season = 0;

  let episodeTitle: string | null = null;
  if (titleStart >= 0) {
    let t = base.slice(titleStart);
    t = t.replace(/^[\s._-]+/, '');
    t = cleanTitle(t);
    if (t && !/^\d+$/.test(t) && t.length > 1 && !isLangToken(t)) episodeTitle = t;
  }
  if (episodeTitle && normalizeShow(episodeTitle) === normalizeShow(show.title)) episodeTitle = null;

  return {
    showTitle: show.title || showFolder,
    showYear: show.year,
    showIds: show.ids,
    season,
    episode,
    episodeEnd,
    episodeTitle,
  };
}

function normalizeShow(s: string) {
  return s.toLowerCase().replace(/[^a-z0-9]/g, '');
}

export function isExtra(filePath: string, root: string): boolean {
  const rel = path.relative(root, filePath).split(path.sep);
  if (rel.slice(0, -1).some((d) => EXTRA_DIRS.test(d))) return true;
  const base = path.basename(filePath, path.extname(filePath));
  if (EXTRA_SUFFIX.test(base)) return true;
  if (/^sample$/i.test(base) || /\bsample\b/i.test(base) && base.length < 40) return true;
  return false;
}

export interface ParsedSubtitleName {
  language: string | null;
  forced: boolean;
  hearingImpaired: boolean;
  isDefault: boolean;
  title: string | null;
}

/** "Movie.nb.forced.srt" → { language: 'nor', forced: true } – videoBase is the video file name without extension. */
export function parseSubtitleName(subPath: string, videoBase: string): ParsedSubtitleName {
  const ext = path.extname(subPath);
  let base = path.basename(subPath, ext);
  if (base.toLowerCase().startsWith(videoBase.toLowerCase())) base = base.slice(videoBase.length);
  const tokens = base.split(/[._\s-]+/).filter(Boolean);
  const res: ParsedSubtitleName = { language: null, forced: false, hearingImpaired: false, isDefault: false, title: null };
  const leftovers: string[] = [];
  for (const t of tokens) {
    const l = t.toLowerCase();
    if (l === 'forced' || l === 'foreign') res.forced = true;
    else if (l === 'sdh' || l === 'hi' || l === 'cc') res.hearingImpaired = true;
    else if (l === 'default') res.isDefault = true;
    else if (!res.language && isLangToken(l)) res.language = normalizeLang(l);
    else leftovers.push(t);
  }
  if (leftovers.length) res.title = leftovers.join(' ');
  return res;
}

export function isVideoFile(p: string) {
  return VIDEO_EXTS.has(path.extname(p).toLowerCase());
}
export function isSubtitleFile(p: string) {
  return SUBTITLE_EXTS.has(path.extname(p).toLowerCase());
}
