/**
 * Sonarr / Radarr → Skjold: a «Webhook» connection that Skjold sets up in Sonarr/Radarr itself (docs/ARR.md §7).
 * When a file is imported, upgraded, renamed, moved or deleted, the library is refreshed right away – Jellyfin does not
 * notice renames through the Docker/Unraid mount, and a stale path means a black picture on playback.
 *
 *   POST /api/arr/webhook/:kind/:secret   (public; the secret is a random token stored on the server)
 *
 * Registration: GET /api/v3/notification → «Skjold Media» with the right URL? done. Otherwise create/update it. Sonarr and
 * Radarr test a new connection by sending a «Test» event, so the first candidate address they can reach wins:
 * SKJOLD_LOCAL_URLS, the Sonarr/Radarr host with Skjold's port, the detected LAN addresses, the remote (cloud) address.
 */
import crypto from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { config } from '../config.js';
import { get, run } from '../db.js';
import { getSettings, onSettingsChange } from '../settings.js';
import { localUrls } from '../cloud/pairing.js';
import { notFound } from '../util/misc.js';
import { arr, arrConfigured, arrTarget, ARR_KINDS, ARR_NAME, isArrKind, type ArrKind } from './client.js';
import { arrHooks } from './queue.js';

export const ARR_WEBHOOK_PUBLIC = /^\/api\/arr\/webhook\//;
const NAME = 'Skjold Media';
const PATH_RE = /\/api\/arr\/webhook\/(sonarr|radarr)\//;

/** Events that change files on disk → library refresh. */
const FILE_EVENTS = new Set(['Download', 'Rename', 'MovieFileDelete', 'EpisodeFileDelete', 'MovieDelete', 'SeriesDelete', 'ImportComplete']);

export interface WebhookStatus {
  ok: boolean;
  url: string | null;
  error: string | null;
  checkedAt: string | null;
  lastEvent: { type: string; at: string; title: string | null } | null;
}
const status: Record<ArrKind, WebhookStatus> = {
  sonarr: { ok: false, url: null, error: null, checkedAt: null, lastEvent: null },
  radarr: { ok: false, url: null, error: null, checkedAt: null, lastEvent: null },
};
export const webhookStatus = (kind: ArrKind) => ({ ...status[kind] });

function secret(): string {
  const row = get<{ value: string }>('SELECT value FROM settings WHERE key = ?', 'arrWebhookSecret');
  if (row?.value) return row.value;
  const s = crypto.randomBytes(24).toString('base64url');
  run('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', 'arrWebhookSecret', s);
  return s;
}

/** Base addresses Sonarr/Radarr might reach Skjold on, best first (pure apart from the env/settings it reads). */
export function candidateBases(kind: ArrKind): string[] {
  const out: string[] = [];
  const env = process.env.SKJOLD_LOCAL_URLS?.trim();
  if (env) out.push(...localUrls());
  const t = arrTarget(kind);
  if (t) {
    try {
      const u = new URL(t.url);
      if (u.hostname && u.hostname !== 'localhost' && u.hostname !== '127.0.0.1') out.push(`http://${u.hostname}:${config.port}`);
    } catch {
      /* ignore */
    }
  }
  if (!env) out.push(...localUrls());
  const remote = getSettings().remoteUrl?.trim().replace(/\/+$/, '');
  if (remote && /^https?:\/\/[^\s/]+$/i.test(remote)) out.push(remote);
  return [...new Set(out.map((b) => b.replace(/\/+$/, '')))];
}

const hookUrl = (kind: ArrKind, base: string) => `${base}/api/arr/webhook/${kind}/${secret()}`;

/** The notification body Sonarr/Radarr expect for a Webhook connection (both v3 and v4 accept extra flags). */
export function notificationBody(kind: ArrKind, url: string, existing?: Record<string, any>) {
  const flags =
    kind === 'radarr'
      ? { onGrab: false, onDownload: true, onUpgrade: true, onRename: true, onMovieAdded: false, onMovieDelete: true, onMovieFileDelete: true, onMovieFileDeleteForUpgrade: false, onHealthIssue: false, onHealthRestored: false, onApplicationUpdate: false, onManualInteractionRequired: false }
      : { onGrab: false, onDownload: true, onImportComplete: true, onUpgrade: true, onRename: true, onSeriesAdd: false, onSeriesDelete: true, onEpisodeFileDelete: true, onEpisodeFileDeleteForUpgrade: false, onHealthIssue: false, onHealthRestored: false, onApplicationUpdate: false, onManualInteractionRequired: false };
  return {
    ...(existing ?? {}),
    ...flags,
    name: NAME,
    implementation: 'Webhook',
    implementationName: 'Webhook',
    configContract: 'WebhookSettings',
    tags: existing?.tags ?? [],
    fields: [
      { name: 'url', value: url },
      { name: 'method', value: 1 }, // POST
      { name: 'username', value: '' },
      { name: 'password', value: '' },
    ],
  };
}

const fieldUrl = (n: Record<string, any>) => String((n.fields ?? []).find((f: any) => f?.name === 'url')?.value ?? '');

/** Make sure Sonarr/Radarr has a working «Skjold Media» webhook. */
export async function ensureWebhook(kind: ArrKind): Promise<WebhookStatus> {
  const st = status[kind];
  st.checkedAt = new Date().toISOString();
  if (!arrConfigured(kind)) {
    Object.assign(st, { ok: false, url: null, error: null });
    return { ...st };
  }
  try {
    const list = await arr<Record<string, any>[]>(kind, 'GET', '/api/v3/notification');
    const mine = list.filter((n) => n.name === NAME || PATH_RE.test(fieldUrl(n)));
    const current = mine.find((n) => fieldUrl(n).endsWith(`/api/arr/webhook/${kind}/${secret()}`));
    // Extra copies (another Skjold address, old secret) would send events nowhere – remove them
    for (const n of mine) if (n !== current) await arr(kind, 'DELETE', `/api/v3/notification/${n.id}`).catch(() => undefined);
    if (current) {
      // Keep the flags up to date; Sonarr/Radarr re-test the URL on update – an address that stopped working is replaced
      try {
        await arr(kind, 'PUT', `/api/v3/notification/${current.id}`, { body: notificationBody(kind, fieldUrl(current), current), timeoutMs: 30_000 });
        Object.assign(st, { ok: true, url: fieldUrl(current).replace(/\/[^/]+$/, '/…'), error: null });
        return { ...st };
      } catch {
        await arr(kind, 'DELETE', `/api/v3/notification/${current.id}`).catch(() => undefined);
      }
    }
    let lastError = '';
    for (const base of candidateBases(kind)) {
      try {
        // Without forceSave Sonarr/Radarr send a «Test» event first and refuse an address they cannot reach
        await arr(kind, 'POST', '/api/v3/notification', { body: notificationBody(kind, hookUrl(kind, base)), timeoutMs: 30_000 });
        Object.assign(st, { ok: true, url: `${base}/api/arr/webhook/${kind}/…`, error: null });
        return { ...st };
      } catch (e: any) {
        lastError = String(e?.message ?? e);
      }
    }
    Object.assign(st, { ok: false, url: null, error: `${ARR_NAME[kind]} når ikke Skjold på noen av adressene (${candidateBases(kind).join(', ') || 'ingen'}). Sett «Lokal adresse» (SKJOLD_LOCAL_URLS) til adressen ${ARR_NAME[kind]} kan bruke. ${lastError}`.trim() });
  } catch (e: any) {
    Object.assign(st, { ok: false, error: String(e?.message ?? e) });
  }
  return { ...st };
}

// ---------- receiving ----------

let pending = new Set<ArrKind>();
let timer: NodeJS.Timeout | null = null;
/** Debounce: Sonarr/Radarr send one event per file (a rename of a whole library is hundreds) – refresh once. */
export const webhookTiming = { debounceMs: 20_000 };

function scheduleRefresh(kind: ArrKind) {
  pending.add(kind);
  if (timer) return;
  timer = setTimeout(() => {
    const kinds = [...pending];
    pending = new Set();
    timer = null;
    void arrHooks.refreshLibrary(kinds).catch(() => undefined);
  }, webhookTiming.debounceMs);
  timer.unref();
}

function titleOf(b: Record<string, any>): string | null {
  const t = b.movie?.title ?? b.series?.title ?? null;
  return typeof t === 'string' ? t : null;
}

export function registerArrWebhook(app: FastifyInstance) {
  app.post<{ Params: { kind: string; secret: string }; Body: Record<string, any> }>('/api/arr/webhook/:kind/:secret', async (req) => {
    const { kind } = req.params;
    if (!isArrKind(kind)) throw notFound();
    const a = Buffer.from(req.params.secret);
    const b = Buffer.from(secret());
    if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) throw notFound();
    const body = (req.body ?? {}) as Record<string, any>;
    const type = String(body.eventType ?? '');
    status[kind].lastEvent = { type, at: new Date().toISOString(), title: titleOf(body) };
    if (FILE_EVENTS.has(type)) {
      req.log.info({ kind, event: type, title: titleOf(body) }, `${ARR_NAME[kind]}: ${type} – biblioteket oppdateres`);
      scheduleRefresh(kind);
    }
    return { ok: true };
  });
}

/** Set up the webhooks after start, when the Sonarr/Radarr settings change and every 6 hours. */
export function startArrWebhooks() {
  const all = () => {
    for (const k of ARR_KINDS) if (arrConfigured(k)) void ensureWebhook(k).catch(() => undefined);
  };
  setTimeout(all, 20_000).unref();
  setInterval(all, 6 * 3600_000).unref();
  let t: NodeJS.Timeout | null = null;
  onSettingsChange((changed) => {
    const kinds = ARR_KINDS.filter((k) => changed.some((c) => String(c).startsWith(k) && /(Url|ApiKey)$/.test(String(c))));
    if (!kinds.length && !changed.includes('remoteUrl' as any)) return;
    if (t) clearTimeout(t);
    t = setTimeout(() => {
      for (const k of kinds.length ? kinds : ARR_KINDS) if (arrConfigured(k)) void ensureWebhook(k).catch(() => undefined);
    }, 2_000);
    t.unref();
  });
}
