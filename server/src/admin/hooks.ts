/**
 * Root-level hooks for the admin features (registered in index.ts before the route plugins so they apply to all routes,
 * in both engine modes):
 *  - media traffic metering (Dashbord «Utgående trafikk»)
 *  - device last IP / user agent (Enheter)
 *  - PATCH /api/settings validation (admin/validate.ts)
 *  - remote stream bitrate cap (Nettverk «Begrens ekstern strømming»)
 *  - session tracking for Aktivitet / Historikk (playback start, progress, stop) and admin «Stopp»
 *  - /api/home: Hjem-seksjoner + «Fortsett å se»-regler; /api/libraries: library order
 */
import crypto from 'node:crypto';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { db, get, run } from '../db.js';
import { getSettings } from '../settings.js';
import { QUALITIES, qualityById } from '../playback/profiles.js';
import { isRemoteRequest } from '../routes/auth.js';
import { engineActive } from '../engine/state.js';
import { validateSettingsPatch } from './validate.js';
import { trackEnd, trackStart } from './metrics.js';
import { endSession, getLive, reportProgress, startSession, touchSession, wasStopped } from './history.js';
import { applyHomeRules } from './playRules.js';

db.exec(`CREATE TABLE IF NOT EXISTS token_seen (
  token_hash TEXT PRIMARY KEY, ip TEXT, user_agent TEXT, seen_at TEXT NOT NULL
)`);

export const tokenHash = (token: string) => crypto.createHash('sha256').update(token).digest('hex').slice(0, 20);

const seenAt = new Map<string, number>();
function noteDevice(req: FastifyRequest) {
  const token = req.user?.token;
  if (!token) return;
  const h = tokenHash(token);
  const last = seenAt.get(h) ?? 0;
  if (Date.now() - last < 60_000) return;
  seenAt.set(h, Date.now());
  if (seenAt.size > 10_000) seenAt.clear();
  const ip = (req.headers['cf-connecting-ip'] as string | undefined) ?? req.ip;
  run(
    `INSERT INTO token_seen (token_hash, ip, user_agent, seen_at) VALUES (?, ?, ?, ?)
     ON CONFLICT(token_hash) DO UPDATE SET ip = excluded.ip, user_agent = excluded.user_agent, seen_at = excluded.seen_at`,
    h, ip, String(req.headers['user-agent'] ?? '').slice(0, 300), new Date().toISOString(),
  );
}

/** The best quality whose total bitrate fits under `limitMbps` (Original and anything above the limit is capped). */
export function capQuality(requested: string | undefined, limitMbps: number): string {
  const q = qualityById(requested);
  if (!(limitMbps > 0)) return q.id;
  const total = (x: (typeof QUALITIES)[number]) => (x.videoBitrate ?? Infinity) + (x.audioBitrate ?? 0);
  if (total(q) <= limitMbps * 1000) return q.id;
  const fits = QUALITIES.filter((x) => x.videoBitrate && total(x) <= limitMbps * 1000).sort((a, b) => total(b) - total(a) || (b.maxHeight ?? 0) - (a.maxHeight ?? 0));
  return (fits[0] ?? [...QUALITIES].filter((x) => x.videoBitrate).sort((a, b) => total(a) - total(b))[0]!).id;
}

const blockedStreams = new Map<string, number>(); // `${userId}:${sourceId}` → until (direct play stopped by an admin)
export function blockDirectStream(userId: string, sourceId: string) {
  blockedStreams.set(`${userId}:${sourceId}`, Date.now() + 2 * 60_000);
}

const pathOf = (req: FastifyRequest) => req.url.split('?')[0]!;
const PLAYBACK = /^\/api\/items\/([^/]+)\/playback$/;

function parse(payload: unknown): any {
  if (typeof payload !== 'string') return null;
  try {
    return JSON.parse(payload);
  } catch {
    return null;
  }
}

async function titleFor(itemId: string): Promise<string | null> {
  try {
    if (engineActive()) {
      const { jf } = await import('../engine/jellyfin/client.js');
      const d = await jf<any>('GET', `/Items/${itemId}`);
      return d.Type === 'Episode' ? `${d.SeriesName ?? ''} – S${d.ParentIndexNumber ?? 0}E${d.IndexNumber ?? 0} ${d.Name ?? ''}`.trim() : d.Name ?? null;
    }
    const it = get<{ title: string; type: string; show_id: string | null; season_number: number | null; episode_number: number | null }>('SELECT title, type, show_id, season_number, episode_number FROM items WHERE id = ?', itemId);
    if (!it) return null;
    if (it.type !== 'episode') return it.title;
    const show = it.show_id ? get<{ title: string }>('SELECT title FROM items WHERE id = ?', it.show_id)?.title : '';
    return `${show} – S${it.season_number}E${it.episode_number} ${it.title}`;
  } catch {
    return null;
  }
}

async function adminHooks(app: FastifyInstance) {
  app.addHook('onRequest', async (req, reply) => {
    const p = pathOf(req);
    if (!p.startsWith('/api/')) return;
    trackStart(req);
    noteDevice(req);
    if (p.startsWith('/api/stream/') && req.user && blockedStreams.size) {
      const key = `${req.user.id}:${p.slice('/api/stream/'.length)}`;
      const until = blockedStreams.get(key);
      if (until && until > Date.now()) return reply.code(410).send({ error: 'Avspillingen ble stoppet av administratoren' });
      if (until) blockedStreams.delete(key);
    }
  });

  app.addHook('onResponse', async (req) => {
    trackEnd(req);
  });

  app.addHook('preValidation', async (req) => {
    const p = pathOf(req);
    if (req.method === 'PATCH' && p === '/api/settings' && req.user?.isAdmin) {
      req.body = validateSettingsPatch((req.body ?? {}) as Record<string, unknown>, getSettings());
    }
    if (req.method === 'POST' && PLAYBACK.test(p) && req.user) {
      const limit = getSettings().remoteStreamLimitMbps;
      if (limit > 0 && isRemoteRequest(req.headers['cf-connecting-ip'] as string | undefined, req.ip)) {
        const b = (req.body ?? {}) as { quality?: string };
        req.body = { ...b, quality: capQuality(b.quality, limit) };
      }
    }
  });

  app.addHook('onSend', async (req, reply, payload) => {
    const p = pathOf(req);
    if (!p.startsWith('/api/') || reply.statusCode >= 300) return payload;
    const m = req.method === 'POST' ? PLAYBACK.exec(p) : null;
    if (m && req.user) {
      const info = parse(payload);
      if (info?.sessionId) {
        const body = (req.body ?? {}) as { device?: { name?: string } };
        const sourceId = info.mediaSourceId as string | undefined;
        const sid = info.sessionId as string;
        startSession({
          sessionId: sid, userId: req.user.id, username: req.user.username, device: body.device?.name ?? 'ukjent', itemId: m[1]!, title: null,
          method: info.method, quality: info.quality ?? null, duration: info.duration ?? 0, startPosition: info.startPosition ?? 0,
          remote: isRemoteRequest(req.headers['cf-connecting-ip'] as string | undefined, req.ip),
          ip: (req.headers['cf-connecting-ip'] as string | undefined) ?? req.ip, bitrate: null, reasons: info.transcodeReasons ?? [],
          logPath: null, mediaSourceId: sourceId ?? null,
        });
        void titleFor(m[1]!).then((t) => {
          const s = getLive(sid);
          if (s) s.title = t;
        });
      }
      return payload;
    }
    if (req.method === 'POST' && p === '/api/playback/progress') {
      const b = (req.body ?? {}) as { sessionId?: string; position?: number; paused?: boolean; event?: string };
      const out = parse(payload);
      if (b.sessionId) {
        reportProgress(b.sessionId, Math.max(0, Number(b.position) || 0), !!b.paused, !!out?.played);
        if (b.event === 'stop') endSession(b.sessionId, 'stop');
        if (wasStopped(b.sessionId) && out) return JSON.stringify({ ...out, stopped: true, message: 'Avspillingen ble stoppet av administratoren' });
      }
      return payload;
    }
    if (req.method === 'DELETE' && p.startsWith('/api/hls/')) {
      endSession(decodeURIComponent(p.slice('/api/hls/'.length)), 'closed');
      return payload;
    }
    if (req.method === 'GET' && p.startsWith('/api/hls/')) {
      touchSession(p.split('/')[3] ?? '');
      return payload;
    }
    if (req.method === 'GET' && p === '/api/home') {
      const home = parse(payload);
      // Builtin already applies the week window / max / premieres in SQL (recommend.ts); Jellyfin's lists are filtered here
      if (home) return JSON.stringify(applyHomeRules(home, getSettings(), { alreadyFiltered: !engineActive() }));
      return payload;
    }
    if (req.method === 'GET' && p === '/api/libraries') {
      const libs = parse(payload);
      const order = getSettings().libraryOrder ?? [];
      if (Array.isArray(libs) && order.length) {
        const pos = (id: string) => {
          const i = order.indexOf(id);
          return i === -1 ? 1e6 : i;
        };
        return JSON.stringify(libs.map((l, i) => ({ l, i })).sort((a, b) => pos(a.l.id) - pos(b.l.id) || a.i - b.i).map((x) => x.l));
      }
      return payload;
    }
    return payload;
  });
}

// Root-level (not encapsulated) so the hooks apply to every route registered after it.
(adminHooks as any)[Symbol.for('skip-override')] = true;
export default adminHooks;
