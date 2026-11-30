/**
 * Minimal Jellyfin HTTP client. Auth is always sent as an `Authorization: MediaBrowser Token="…"` header –
 * never as a query parameter – so keys don't end up in logs, playlists or client URLs.
 */
import { config } from '../../config.js';
import { HttpError } from '../../util/misc.js';

export interface JellyfinTarget {
  url: string; // e.g. http://127.0.0.1:8096 (no trailing slash)
  apiKey: string;
}

let target: JellyfinTarget | null = null;

export function setTarget(t: JellyfinTarget | null) {
  target = t ? { url: t.url.replace(/\/+$/, ''), apiKey: t.apiKey } : null;
}
export function getTarget(): JellyfinTarget | null {
  return target;
}
export function baseUrl(): string {
  if (!target) throw new HttpError(503, 'Medie-motoren (Jellyfin) er ikke klar ennå');
  return target.url;
}

export function authHeader(token?: string | null, deviceId = 'skjold-server', device = 'Skjold') {
  const parts = [`Client="Skjold"`, `Device="${device.replace(/"/g, '')}"`, `DeviceId="${deviceId}"`, `Version="${config.version}"`];
  if (token) parts.push(`Token="${token}"`);
  return `MediaBrowser ${parts.join(', ')}`;
}

export type Query = Record<string, string | number | boolean | null | undefined | (string | number)[]>;

export function qs(query?: Query): string {
  if (!query) return '';
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(query)) {
    if (v === undefined || v === null || v === '') continue;
    if (Array.isArray(v)) {
      if (v.length) sp.set(k, v.join(','));
    } else sp.set(k, String(v));
  }
  const s = sp.toString();
  return s ? `?${s}` : '';
}

export interface JfRequest {
  query?: Query;
  body?: unknown;
  /** User access token instead of the API key */
  token?: string | null;
  /** Explicit base URL (used while bootstrapping before a target is set) */
  url?: string;
  /** Send no token at all (startup wizard, public endpoints) */
  anonymous?: boolean;
  deviceId?: string;
  timeoutMs?: number;
  headers?: Record<string, string>;
  /** Aborts the request (e.g. the client hung up) – combined with the timeout. */
  signal?: AbortSignal;
}

/** Low-level request returning the raw Response (for streaming / proxying). */
export async function jfFetch(method: string, path: string, opts: JfRequest = {}): Promise<Response> {
  const base = (opts.url ?? baseUrl()).replace(/\/+$/, '');
  const token = opts.anonymous ? null : opts.token ?? target?.apiKey ?? null;
  const headers: Record<string, string> = {
    Authorization: authHeader(token, opts.deviceId),
    Accept: 'application/json',
    ...(opts.headers ?? {}),
  };
  let body: BodyInit | undefined;
  if (opts.body !== undefined) {
    if (typeof opts.body === 'string' || opts.body instanceof Uint8Array) body = opts.body as BodyInit;
    else {
      body = JSON.stringify(opts.body);
      headers['Content-Type'] = 'application/json';
    }
  }
  try {
    return await fetch(`${base}${path}${qs(opts.query)}`, {
      method,
      headers,
      body,
      signal: opts.signal ? AbortSignal.any([opts.signal, AbortSignal.timeout(opts.timeoutMs ?? 30_000)]) : AbortSignal.timeout(opts.timeoutMs ?? 30_000),
      redirect: 'manual',
    });
  } catch (e: any) {
    if (e?.name === 'TimeoutError') throw new HttpError(504, 'Medie-motoren (Jellyfin) svarte ikke i tide');
    if (opts.signal?.aborted) throw new HttpError(499, 'Forespørselen ble avbrutt');
    throw new HttpError(503, 'Får ikke kontakt med medie-motoren (Jellyfin)');
  }
}

export class JellyfinError extends HttpError {
  constructor(status: number, message: string, public jfStatus: number, public detail: string) {
    super(status, message);
  }
}

/** JSON request. 204 → undefined. Non-2xx → HttpError with a Norwegian message. */
export async function jf<T = any>(method: string, path: string, opts: JfRequest = {}): Promise<T> {
  const res = await jfFetch(method, path, opts);
  if (!res.ok) {
    const text = await res.text().catch(() => '');
    let detail = text.slice(0, 300);
    try {
      const j = JSON.parse(text);
      detail = j.detail ?? j.title ?? j.Message ?? detail;
    } catch {
      /* not json */
    }
    const status = res.status;
    if (status === 404) throw new JellyfinError(404, 'Ikke funnet', status, detail);
    if (status === 400) throw new JellyfinError(400, `Jellyfin avviste forespørselen: ${detail || 'ugyldig'}`.slice(0, 300), status, detail);
    if (status === 401 || status === 403) throw new JellyfinError(502, 'Jellyfin avviste innloggingen (API-nøkkel / bruker)', status, detail);
    throw new JellyfinError(502, `Feil fra Jellyfin (${status})${detail ? `: ${detail}` : ''}`.slice(0, 300), status, detail);
  }
  if (res.status === 204) return undefined as T;
  const ct = res.headers.get('content-type') ?? '';
  if (ct.includes('json')) return (await res.json()) as T;
  return (await res.text()) as unknown as T;
}

export const ticks = (seconds: number) => Math.round(seconds * 10_000_000);
export const seconds = (t: number | null | undefined) => (t ? t / 10_000_000 : 0);
