/**
 * Minimal Sonarr / Radarr v3 HTTP client (docs/ARR.md). The API key is sent as the `X-Api-Key` header only – never in a
 * query string – so it doesn't end up in logs. 10 s timeout and Norwegian error messages.
 */
import { getSettings } from '../settings.js';
import { HttpError } from '../util/misc.js';

export type ArrKind = 'sonarr' | 'radarr';
export const ARR_KINDS: ArrKind[] = ['sonarr', 'radarr'];
export const ARR_NAME: Record<ArrKind, string> = { sonarr: 'Sonarr', radarr: 'Radarr' };
export const isArrKind = (k: unknown): k is ArrKind => k === 'sonarr' || k === 'radarr';

export interface ArrTarget {
  url: string; // base URL incl. an optional URL base, no trailing slash, e.g. http://nas:8989 or http://nas/sonarr
  apiKey: string;
}

export const normalizeArrUrl = (u: string) => u.trim().replace(/\/+$/, '').replace(/\/api(\/v3)?$/i, '');

export function arrTarget(kind: ArrKind): ArrTarget | null {
  const s = getSettings();
  const url = kind === 'sonarr' ? s.sonarrUrl : s.radarrUrl;
  const apiKey = kind === 'sonarr' ? s.sonarrApiKey : s.radarrApiKey;
  return url && apiKey ? { url: normalizeArrUrl(url), apiKey } : null;
}
export const arrConfigured = (kind: ArrKind) => !!arrTarget(kind);

export class ArrError extends HttpError {
  constructor(status: number, message: string, public arrStatus: number | null = null) {
    super(status, message);
  }
}

export const arrTiming = { timeoutMs: 10_000 };

export interface ArrRequest {
  query?: Record<string, string | number | boolean | undefined | null>;
  body?: unknown;
  target?: ArrTarget;
  timeoutMs?: number;
}

function qs(q?: ArrRequest['query']) {
  if (!q) return '';
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(q)) if (v !== undefined && v !== null && v !== '') sp.set(k, String(v));
  const s = sp.toString();
  return s ? `?${s}` : '';
}

/** Raw request (used by the image proxy). */
export async function arrFetch(kind: ArrKind, method: string, path: string, opts: ArrRequest = {}): Promise<Response> {
  const t = opts.target ?? arrTarget(kind);
  const name = ARR_NAME[kind];
  if (!t) throw new ArrError(409, `${name} er ikke satt opp (Administrer › Integrasjoner › Nedlastere)`);
  const headers: Record<string, string> = { 'X-Api-Key': t.apiKey, Accept: 'application/json' };
  let body: string | undefined;
  if (opts.body !== undefined) {
    body = JSON.stringify(opts.body);
    headers['Content-Type'] = 'application/json';
  }
  const timeout = opts.timeoutMs ?? arrTiming.timeoutMs;
  try {
    return await fetch(`${t.url}${path}${qs(opts.query)}`, { method, headers, body, signal: AbortSignal.timeout(timeout), redirect: 'manual' });
  } catch (e: any) {
    if (e?.name === 'TimeoutError' || e?.name === 'AbortError') throw new ArrError(504, `${name} svarte ikke på ${Math.round(timeout / 1000)} sekunder (${t.url})`);
    throw new ArrError(502, `Får ikke kontakt med ${name} på ${t.url}`);
  }
}

/** JSON request. Non-2xx → ArrError with a Norwegian message. */
export async function arr<T = any>(kind: ArrKind, method: string, path: string, opts: ArrRequest = {}): Promise<T> {
  const name = ARR_NAME[kind];
  const res = await arrFetch(kind, method, path, opts);
  const text = await res.text().catch(() => '');
  if (!res.ok) {
    let detail = '';
    try {
      const j = JSON.parse(text);
      if (Array.isArray(j)) detail = j.map((x) => x?.errorMessage ?? x?.message).filter(Boolean).join(' · ');
      else detail = j?.message ?? j?.error ?? j?.title ?? '';
    } catch {
      detail = '';
    }
    if (res.status === 401 || res.status === 403) throw new ArrError(502, `${name} avviste API-nøkkelen`, res.status);
    if (res.status >= 300 && res.status < 400) throw new ArrError(502, `${name} svarte med en omdirigering – sjekk adressen (URL-base?)`, res.status);
    if (res.status === 404) throw new ArrError(404, `${name}: ikke funnet${detail ? ` (${detail})` : ''}`, res.status);
    if (res.status === 400 || res.status === 409) throw new ArrError(400, `${name} avviste forespørselen${detail ? `: ${detail}` : ''}`.slice(0, 300), res.status);
    throw new ArrError(502, `Feil fra ${name} (${res.status})${detail ? `: ${detail}` : ''}`.slice(0, 300), res.status);
  }
  if (!text) return undefined as T;
  try {
    return JSON.parse(text) as T;
  } catch {
    throw new ArrError(502, `${name} svarte ikke med JSON – er adressen riktig?`);
  }
}

export interface ArrTestResult {
  ok: boolean;
  version?: string;
  appName?: string;
  error?: string;
  qualityProfiles?: { id: number; name: string }[];
  rootFolders?: { path: string; freeSpace: number | null }[];
  languageProfiles?: { id: number; name: string }[];
}

/** POST /api/admin/arr/test – system status + the lists that fill the setup form. */
export async function testArr(kind: ArrKind, target: ArrTarget): Promise<ArrTestResult> {
  const name = ARR_NAME[kind];
  try {
    const status = await arr<any>(kind, 'GET', '/api/v3/system/status', { target });
    if (status?.appName && String(status.appName).toLowerCase() !== kind) {
      return { ok: false, version: status.version, appName: status.appName, error: `Adressen går til ${status.appName}, ikke ${name}` };
    }
    const [profiles, roots, langs] = await Promise.all([
      arr<any[]>(kind, 'GET', '/api/v3/qualityprofile', { target }),
      arr<any[]>(kind, 'GET', '/api/v3/rootfolder', { target }),
      // Sonarr v3 only (v4 removed language profiles)
      kind === 'sonarr' ? arr<any[]>(kind, 'GET', '/api/v3/languageprofile', { target }).catch(() => null) : Promise.resolve(null),
    ]);
    return {
      ok: true,
      version: status?.version ?? undefined,
      appName: status?.appName ?? name,
      qualityProfiles: (profiles ?? []).map((p) => ({ id: Number(p.id), name: String(p.name) })),
      rootFolders: (roots ?? []).map((r) => ({ path: String(r.path), freeSpace: typeof r.freeSpace === 'number' ? r.freeSpace : null })),
      ...(langs ? { languageProfiles: langs.map((l) => ({ id: Number(l.id), name: String(l.name) })) } : {}),
    };
  } catch (e: any) {
    return { ok: false, error: String(e?.message ?? e) };
  }
}

// ---------- small shared helpers ----------

export interface ArrImage {
  coverType?: string;
  url?: string;
  remoteUrl?: string;
}

const REMOTE_HOSTS = /^(image\.tmdb\.org|artworks\.thetvdb\.com|thetvdb\.com|www\.thetvdb\.com|assets\.fanart\.tv|m\.media-amazon\.com)$/i;

/** Proxy URL for an absolute TMDB/TVDB/fanart image (posters of lookup results that are not in Sonarr/Radarr yet). */
export function remoteImageUrl(u: string | null | undefined): string | null {
  if (!u) return null;
  try {
    const url = new URL(u);
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
    if (!REMOTE_HOSTS.test(url.hostname)) return null;
    url.protocol = 'https:';
    return `/api/arr/image/remote/${Buffer.from(url.toString()).toString('base64url')}.jpg`;
  } catch {
    return null;
  }
}
export const remoteHostAllowed = (host: string) => REMOTE_HOSTS.test(host);

/** Poster/fanart URL for an item: the proxied Sonarr/Radarr copy when it is added (has an id), else the remote one. */
export function arrImageUrl(kind: ArrKind, arrId: number | null | undefined, images: ArrImage[] | undefined, type: 'poster' | 'fanart' = 'poster', remote?: string | null) {
  const img = (images ?? []).find((i) => i.coverType === type);
  if (arrId && arrId > 0 && img) return `/api/arr/image/${kind}/${arrId}/${type}.jpg`;
  return remoteImageUrl(img?.remoteUrl ?? remote ?? (img?.url && /^https?:/.test(img.url) ? img.url : null));
}

/** "1.02:03:04" / "02:03:04" → seconds */
export function parseTimeLeft(s: unknown): number | null {
  if (typeof s !== 'string' || !s) return null;
  const m = s.match(/^(?:(\d+)\.)?(\d+):(\d+):(\d+)/);
  if (!m) return null;
  return Number(m[1] ?? 0) * 86400 + Number(m[2]) * 3600 + Number(m[3]) * 60 + Number(m[4]);
}

/** Short-lived promise cache (arr lists are fetched by several endpoints at once). */
export function cached<T>(ttlMs: number) {
  const map = new Map<string, { at: number; p: Promise<T> }>();
  const fn = (key: string, load: () => Promise<T>): Promise<T> => {
    const c = map.get(key);
    if (c && Date.now() - c.at < ttlMs) return c.p;
    const p = load();
    map.set(key, { at: Date.now(), p });
    p.catch(() => map.delete(key));
    if (map.size > 500) map.clear();
    return p;
  };
  fn.clear = () => map.clear();
  return fn;
}
