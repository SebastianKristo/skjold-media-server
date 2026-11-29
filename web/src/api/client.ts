// Thin fetch wrapper: base URL, Bearer token, JSON in/out, typed errors.

const TOKEN_KEY = 'skjold.token';

/** Base URL of the server. Empty = same origin (served by the server or proxied by Vite). */
export const API_BASE: string = (import.meta.env.VITE_API_BASE as string | undefined)?.replace(/\/$/, '') ?? '';

let token: string | null = readToken();

function readToken(): string | null {
  try {
    return localStorage.getItem(TOKEN_KEY);
  } catch {
    return null;
  }
}

export function getToken(): string | null {
  return token;
}

export function setToken(next: string | null): void {
  token = next;
  try {
    if (next) localStorage.setItem(TOKEN_KEY, next);
    else localStorage.removeItem(TOKEN_KEY);
  } catch {
    /* storage unavailable (private mode) – keep in memory */
  }
}

export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
    public body?: unknown,
  ) {
    super(message);
    this.name = 'ApiError';
  }
}

type UnauthorizedListener = () => void;
const unauthorizedListeners = new Set<UnauthorizedListener>();
/** Called when an authenticated request returns 401 (expired / revoked token). */
export function onUnauthorized(fn: UnauthorizedListener): () => void {
  unauthorizedListeners.add(fn);
  return () => unauthorizedListeners.delete(fn);
}

export type QueryValue = string | number | boolean | null | undefined | (string | number)[];

export function buildQuery(params?: Record<string, QueryValue>): string {
  if (!params) return '';
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v === undefined || v === null || v === '' || v === false) continue;
    if (Array.isArray(v)) {
      if (v.length) sp.set(k, v.join(','));
    } else if (v === true) sp.set(k, '1');
    else sp.set(k, String(v));
  }
  const s = sp.toString();
  return s ? `?${s}` : '';
}

export interface RequestOptions {
  method?: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
  body?: unknown;
  query?: Record<string, QueryValue>;
  signal?: AbortSignal;
  /** Skip auth header (public endpoints). */
  anonymous?: boolean;
  /** Use fetch keepalive (for unload-time progress reports). */
  keepalive?: boolean;
  /** A 401 here is an answer (e.g. wrong profile PIN), not an expired token – don't sign out. */
  expect401?: boolean;
}

export async function request<T>(path: string, opts: RequestOptions = {}): Promise<T> {
  const headers: Record<string, string> = { Accept: 'application/json' };
  if (opts.body !== undefined) headers['Content-Type'] = 'application/json';
  if (!opts.anonymous && token) headers.Authorization = `Bearer ${token}`;

  let res: Response;
  try {
    res = await fetch(`${API_BASE}${path}${buildQuery(opts.query)}`, {
      method: opts.method ?? 'GET',
      headers,
      body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
      signal: opts.signal,
      keepalive: opts.keepalive,
    });
  } catch (e) {
    if ((e as Error).name === 'AbortError') throw e;
    throw new ApiError(0, 'Får ikke kontakt med serveren');
  }

  if (res.status === 401 && !opts.anonymous && !opts.expect401) {
    unauthorizedListeners.forEach((fn) => fn());
  }

  const text = await res.text();
  let data: unknown = undefined;
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      data = text;
    }
  }
  if (!res.ok) {
    const msg =
      (data && typeof data === 'object' && ('error' in data || 'message' in data)
        ? String((data as Record<string, unknown>).error ?? (data as Record<string, unknown>).message)
        : null) ?? `${res.status} ${res.statusText}`;
    throw new ApiError(res.status, msg, data);
  }
  return data as T;
}

/**
 * Turn a server-relative URL (`/api/...`) into an absolute, token-bearing URL usable by
 * <img>, <video>, <track>, download links. Absolute http(s) URLs from third parties
 * (e.g. TMDB posters in identify results) are returned untouched.
 */
export function mediaUrl(path: string | null | undefined, params?: Record<string, QueryValue>): string | null {
  if (!path) return null;
  if (/^(https?:|data:|blob:)/i.test(path)) return path;
  const [base, existing] = path.split('?', 2);
  const sp = new URLSearchParams(existing ?? '');
  if (params) {
    for (const [k, v] of Object.entries(params)) {
      if (v === undefined || v === null || v === '') continue;
      sp.set(k, Array.isArray(v) ? v.join(',') : String(v));
    }
  }
  // Images and HLS playlists/segments are public (see API.md) – keep those URLs token-free and cacheable.
  if (token && !/^\/api\/(images|hls)\//.test(base) && !/^\/api\/users\/[^/]+\/avatar$/.test(base)) sp.set('token', token);
  const qs = sp.toString();
  return `${API_BASE}${base}${qs ? `?${qs}` : ''}`;
}

/** Image URL with a width hint (`?w=`). */
export function imageUrl(path: string | null | undefined, width?: number): string | null {
  if (!path) return null;
  if (/^https?:/i.test(path)) return path;
  return mediaUrl(path, width ? { w: width } : undefined);
}
