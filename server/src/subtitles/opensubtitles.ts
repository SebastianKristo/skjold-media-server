import fs from 'node:fs';
import { getSettings } from '../settings.js';
import { config } from '../config.js';
import { langTo2, normalizeLang } from '../util/lang.js';
import { HttpError } from '../util/misc.js';

const API = 'https://api.opensubtitles.com/api/v1';
const UA = `Skjold v${config.version}`;

let session: { token: string; baseUrl: string; at: number } | null = null;

function headers(extra: Record<string, string> = {}) {
  const key = getSettings().openSubtitlesApiKey;
  if (!key) throw new HttpError(400, 'OpenSubtitles API-nøkkel er ikke satt (Innstillinger → Server)');
  return { 'Api-Key': key, 'User-Agent': UA, 'Content-Type': 'application/json', Accept: 'application/json', ...extra };
}

async function login() {
  const s = getSettings();
  if (!s.openSubtitlesUsername || !s.openSubtitlesPassword) return null;
  if (session && Date.now() - session.at < 12 * 3600_000) return session;
  const res = await fetch(`${API}/login`, {
    method: 'POST',
    headers: headers(),
    body: JSON.stringify({ username: s.openSubtitlesUsername, password: s.openSubtitlesPassword }),
  });
  if (!res.ok) throw new HttpError(502, `OpenSubtitles innlogging feilet (${res.status})`);
  const j: any = await res.json();
  session = { token: j.token, baseUrl: j.base_url ? `https://${j.base_url}/api/v1` : API, at: Date.now() };
  return session;
}

/** OpenSubtitles "moviehash": file size + 64-bit sums of the first and last 64 KiB. */
export function movieHash(file: string): string | null {
  try {
    const size = fs.statSync(file).size;
    if (size < 131072) return null;
    const fd = fs.openSync(file, 'r');
    const buf = Buffer.alloc(65536 * 2);
    fs.readSync(fd, buf, 0, 65536, 0);
    fs.readSync(fd, buf, 65536, 65536, size - 65536);
    fs.closeSync(fd);
    let hash = BigInt(size);
    for (let i = 0; i < buf.length; i += 8) hash = (hash + buf.readBigUInt64LE(i)) & 0xffffffffffffffffn;
    return hash.toString(16).padStart(16, '0');
  } catch {
    return null;
  }
}

export interface SubtitleSearchResult {
  provider: string;
  id: string;
  language: string | null;
  release: string;
  fileName: string;
  downloads: number;
  rating: number;
  hearingImpaired: boolean;
  forced: boolean;
  hashMatch: boolean;
  fps: number | null;
}

export async function searchOpenSubtitles(q: {
  languages: string[];
  tmdbId?: number | null;
  parentTmdbId?: number | null;
  imdbId?: string | null;
  season?: number | null;
  episode?: number | null;
  query?: string;
  file?: string;
}): Promise<SubtitleSearchResult[]> {
  const params = new URLSearchParams();
  const langs = q.languages.map((l) => {
    const two = langTo2(normalizeLang(l));
    return two === 'pt' ? 'pt-pt' : two;
  }).filter(Boolean) as string[];
  if (langs.length) params.set('languages', [...new Set(langs)].sort().join(','));
  if (q.parentTmdbId && q.season != null && q.episode != null) {
    params.set('parent_tmdb_id', String(q.parentTmdbId));
    params.set('season_number', String(q.season));
    params.set('episode_number', String(q.episode));
  } else if (q.tmdbId) params.set('tmdb_id', String(q.tmdbId));
  else if (q.imdbId) params.set('imdb_id', q.imdbId.replace(/^tt/, ''));
  else if (q.query) params.set('query', q.query);
  const hash = q.file ? movieHash(q.file) : null;
  if (hash) params.set('moviehash', hash);
  // OpenSubtitles requires sorted params to avoid redirects
  const sorted = new URLSearchParams([...params.entries()].sort(([a], [b]) => a.localeCompare(b)));
  const res = await fetch(`${API}/subtitles?${sorted}`, { headers: headers(), signal: AbortSignal.timeout(20_000) });
  if (!res.ok) throw new HttpError(502, `OpenSubtitles-søk feilet (${res.status})`);
  const j: any = await res.json();
  const out: SubtitleSearchResult[] = [];
  for (const d of j.data ?? []) {
    const a = d.attributes ?? {};
    const f = a.files?.[0];
    if (!f) continue;
    out.push({
      provider: 'opensubtitles',
      id: String(f.file_id),
      language: normalizeLang(a.language),
      release: a.release ?? f.file_name ?? '',
      fileName: f.file_name ?? `${f.file_id}.srt`,
      downloads: a.download_count ?? 0,
      rating: a.ratings ?? 0,
      hearingImpaired: !!a.hearing_impaired,
      forced: !!a.foreign_parts_only,
      hashMatch: !!a.moviehash_match,
      fps: a.fps || null,
    });
  }
  return out.sort((x, y) => Number(y.hashMatch) - Number(x.hashMatch) || y.downloads - x.downloads);
}

export async function downloadOpenSubtitles(fileId: string): Promise<{ content: Buffer; fileName: string }> {
  const s = await login();
  const h = headers(s ? { Authorization: `Bearer ${s.token}` } : {});
  const res = await fetch(`${s?.baseUrl ?? API}/download`, {
    method: 'POST',
    headers: h,
    body: JSON.stringify({ file_id: Number(fileId), sub_format: 'srt' }),
  });
  if (!res.ok) {
    const msg = res.status === 406 ? 'Nedlastingskvoten hos OpenSubtitles er brukt opp for i dag' : `OpenSubtitles-nedlasting feilet (${res.status})`;
    throw new HttpError(502, msg);
  }
  const j: any = await res.json();
  const file = await fetch(j.link);
  if (!file.ok) throw new HttpError(502, 'Kunne ikke hente undertekstfilen');
  return { content: Buffer.from(await file.arrayBuffer()), fileName: j.file_name ?? `${fileId}.srt` };
}
