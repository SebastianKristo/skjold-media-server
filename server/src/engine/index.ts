/**
 * Media engine. "builtin" = Skjold's own scanner/metadata/transcoder (existing code, unchanged).
 * "jellyfin" = Jellyfin does the heavy lifting (scanning, TMDB/OMDb metadata, artwork, matching, transcoding,
 * trickplay, plugins); Skjold keeps its API (docs/API.md), users/login, design and extras on top.
 *
 * installEngine() must be called on the root Fastify instance before the route plugins are registered so the
 * interception hook (router.ts) applies to them.
 */
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { requireAdmin } from '../auth.js';
import { all, get } from '../db.js';
import { getSettings, updateSettings, type Settings } from '../settings.js';
import { HttpError, badRequest } from '../util/misc.js';
import { engineState, engineActive, engineMode } from './state.js';
import { installInterceptor } from './router.js';
import { setTarget, jf, getTarget } from './jellyfin/client.js';
import { managed, bootstrapManaged, waitForJellyfin, MANAGED_URL, MANAGED_BIN } from './jellyfin/managed.js';
import { pruneUsers } from './jellyfin/users.js';
import { itemById } from './jellyfin/items.js';
import { registerBrowse } from './jellyfin/browse.js';
import { registerPlayback } from './jellyfin/playback.js';
import { registerSubtitles } from './jellyfin/subtitles.js';
import { registerDownloads, resumeEngineDownloads } from './jellyfin/downloads.js';
import { registerAdmin, queueMigration } from './jellyfin/admin.js';
import { registerPluginRoutes, OFFICIAL_REPOSITORY } from './jellyfin/plugins.js';
import { debugItem } from './jellyfin/debug.js';
import { hwFallback } from './jellyfin/transcode.js';
import { startJellyfinAnalysis } from './jellyfin/analysis.js';
import type { Dto } from './jellyfin/map.js';
import fs from 'node:fs';

export { engineActive, engineMode, engineInfo, engineState } from './state.js';

let chain: Promise<void> = Promise.resolve();
let log: FastifyInstance['log'] | null = null;

/** Bring the engine in line with the settings (start/stop managed Jellyfin, connect to external). Serialised. */
export function reconcile(): Promise<void> {
  chain = chain.then(doReconcile, doReconcile);
  return chain;
}

async function doReconcile() {
  const s = getSettings();
  if (s.engineMode !== 'jellyfin') {
    const wasRunning = !!getTarget();
    if (wasRunning) {
      // Switched back to builtin at runtime: bring the builtin library up to date
      const { scanLibraryTask } = await import('../library/scanner.js');
      for (const l of all<{ id: string }>('SELECT id FROM libraries')) scanLibraryTask(l.id);
    }
    engineState.ready = false;
    engineState.error = null;
    setTarget(null);
    await managed.stop();
    return;
  }
  engineState.starting = true;
  try {
    let url: string;
    let apiKey: string;
    if (s.jellyfinManaged) {
      engineState.managed = true;
      url = MANAGED_URL;
      managed.start();
      apiKey = await bootstrapManaged(url);
    } else {
      engineState.managed = false;
      await managed.stop();
      if (!s.jellyfinUrl || !s.jellyfinApiKey) throw new Error('Mangler adresse eller API-nøkkel for ekstern Jellyfin');
      url = s.jellyfinUrl.replace(/\/+$/, '');
      apiKey = s.jellyfinApiKey;
      await waitForJellyfin(url, 15_000);
    }
    setTarget({ url, apiKey });
    const info = await jf<Dto>('GET', '/System/Info');
    const firstReady = !engineState.ready;
    Object.assign(engineState, {
      url,
      version: info.Version ?? null,
      serverId: info.Id ?? null,
      serverName: info.ServerName ?? null,
      restartRequired: !!info.HasPendingRestart,
      ready: true,
      error: null,
      startedAt: engineState.startedAt ?? new Date().toISOString(),
      lastCheckAt: new Date().toISOString(),
    });
    if (firstReady) await afterReady();
  } catch (e: any) {
    engineState.ready = false;
    engineState.error = String(e?.message ?? e);
    log?.warn(`Medie-motor: ${engineState.error}`);
  } finally {
    engineState.starting = false;
  }
}

async function afterReady() {
  log?.info(`Medie-motor: Jellyfin ${engineState.version} klar (${engineState.url})`);
  const s = getSettings();
  // Official repository present?
  try {
    const repos = await jf<Dto[]>('GET', '/Repositories');
    if (!repos.length) await jf('POST', '/Repositories', { body: [{ Name: OFFICIAL_REPOSITORY.name, Url: OFFICIAL_REPOSITORY.url, Enabled: true }] });
  } catch {
    /* ignore */
  }
  // Skjold's own TMDB key (if any) → Jellyfin's TMDb plugin (Jellyfin otherwise uses its bundled key)
  if (s.tmdbApiKey) {
    try {
      const plugins = await jf<Dto[]>('GET', '/Plugins');
      const tmdb = plugins.find((p) => p.Name === 'TMDb');
      if (tmdb) {
        const conf = await jf<Dto>('GET', `/Plugins/${tmdb.Id}/Configuration`);
        if (!conf.TmdbApiKey) await jf('POST', `/Plugins/${tmdb.Id}/Configuration`, { body: { ...conf, TmdbApiKey: s.tmdbApiKey } });
      }
    } catch {
      /* ignore */
    }
  }
  // First switch from builtin (or fresh install): libraries with the same paths + watch state import
  if (!s.jellyfinMigratedAt) {
    const hasBuiltinState = !!get("SELECT 1 FROM user_data WHERE played = 1 OR position > 0 OR favorite = 1 LIMIT 1");
    // Libraries are only created automatically for the bundled Jellyfin (same file system); external: use the button.
    queueMigration({ libraries: s.jellyfinManaged, watchState: hasBuiltinState });
  }
  await pruneUsers().catch(() => undefined);
  // Intro/credits detection for Jellyfin items + trickplay for libraries that existed before (analysis.ts)
  startJellyfinAnalysis();
  await resumeEngineDownloads(async (itemId, msId) => {
    const d = await itemById(itemId, 'MediaSources');
    return d?.MediaSources?.find((m: Dto) => m.Id === msId) ?? d?.MediaSources?.[0] ?? null;
  }).catch(() => undefined);
}

async function health() {
  if (!engineActive()) return;
  if (!engineState.ready) {
    if (!engineState.starting) await reconcile();
    return;
  }
  try {
    const info = await jf<Dto>('GET', '/System/Info', { timeoutMs: 10_000 });
    engineState.version = info.Version ?? engineState.version;
    engineState.restartRequired = !!info.HasPendingRestart;
    engineState.lastCheckAt = new Date().toISOString();
    await pruneUsers().catch(() => undefined); // Skjold users deleted since last check
  } catch (e: any) {
    engineState.ready = false;
    engineState.error = String(e?.message ?? e);
  }
}

export async function restartEngine() {
  if (!engineActive()) throw badRequest('Medie-motoren er ikke Jellyfin');
  engineState.ready = false;
  engineState.error = null;
  if (getSettings().jellyfinManaged) {
    await managed.restart();
  } else {
    await jf('POST', '/System/Restart').catch(() => undefined);
    await new Promise((r) => setTimeout(r, 5000));
  }
  engineState.startedAt = null;
  void reconcile();
}

function status() {
  const s = getSettings();
  return {
    mode: engineMode(),
    running: engineActive() && engineState.ready,
    ready: engineState.ready,
    starting: engineState.starting,
    version: engineState.version,
    url: engineActive() ? (s.jellyfinManaged ? MANAGED_URL : s.jellyfinUrl || null) : null,
    managed: s.jellyfinManaged,
    managedAvailable: fs.existsSync(MANAGED_BIN),
    managedPid: managed.pid,
    externalUrl: s.jellyfinUrl || null,
    hasExternalApiKey: !!s.jellyfinApiKey,
    serverName: engineState.serverName,
    restartRequired: engineState.restartRequired,
    error: engineState.error,
    startedAt: engineState.startedAt,
    migratedAt: s.jellyfinMigratedAt || null,
    hasBuiltinLibraries: !!get('SELECT 1 FROM libraries LIMIT 1'),
    // Hardware coding failed (or /dev/dri is missing) – Jellyfin encodes in software until the settings change
    hwFallback: hwFallback.active ? { reason: hwFallback.reason, since: hwFallback.since } : null,
  };
}

const ENGINE_KEYS: (keyof Settings)[] = ['engineMode', 'jellyfinManaged', 'jellyfinUrl', 'jellyfinApiKey'];

export async function installEngine(app: FastifyInstance) {
  log = app.log;
  installInterceptor(app);
  registerBrowse();
  registerSubtitles();
  registerDownloads();
  registerAdmin();

  const guard = (req: FastifyRequest) => {
    requireAdmin(req);
    if (!engineActive()) throw new HttpError(409, 'Krever Jellyfin som medie-motor (Innstillinger → Motor)');
    if (!engineState.ready) throw new HttpError(503, engineState.error ? `Medie-motoren er ikke tilgjengelig: ${engineState.error}` : 'Medie-motoren starter – prøv igjen om litt');
  };

  await app.register(async (r) => {
    registerPlayback(r);
    registerPluginRoutes(r, guard);

    r.get('/api/engine/status', async (req) => {
      requireAdmin(req);
      return status();
    });

    r.post('/api/engine/restart', async (req) => {
      requireAdmin(req);
      await restartEngine();
      return status();
    });

    r.post<{ Body: { mode?: 'builtin' | 'jellyfin'; managed?: boolean; url?: string; apiKey?: string } }>('/api/engine/configure', async (req) => {
      requireAdmin(req);
      const b = req.body ?? {};
      const patch: Partial<Settings> = {};
      if (b.mode !== undefined) {
        if (b.mode !== 'builtin' && b.mode !== 'jellyfin') throw badRequest('mode må være builtin eller jellyfin');
        patch.engineMode = b.mode;
      }
      if (b.managed !== undefined) patch.jellyfinManaged = !!b.managed;
      if (b.url !== undefined) {
        const u = String(b.url).trim();
        if (u && !/^https?:\/\/[^\s/]+/i.test(u)) throw badRequest('Ugyldig adresse');
        patch.jellyfinUrl = u.replace(/\/+$/, '');
      }
      if (b.apiKey !== undefined && !/^•+$/.test(b.apiKey)) patch.jellyfinApiKey = String(b.apiKey).trim();
      if (patch.jellyfinManaged === false || (patch.engineMode === 'jellyfin' && getSettings().jellyfinManaged === false)) {
        const url = patch.jellyfinUrl ?? getSettings().jellyfinUrl;
        const key = patch.jellyfinApiKey ?? getSettings().jellyfinApiKey;
        if ((patch.engineMode ?? getSettings().engineMode) === 'jellyfin' && (!url || !key)) throw badRequest('Ekstern Jellyfin krever adresse og API-nøkkel');
      }
      updateSettings(patch);
      engineState.ready = false;
      engineState.startedAt = null;
      await reconcile();
      return status();
    });

    r.post<{ Body: { url: string; apiKey?: string } }>('/api/engine/test', async (req) => {
      requireAdmin(req);
      const url = String(req.body?.url ?? '').trim().replace(/\/+$/, '');
      const key = req.body?.apiKey && !/^•+$/.test(req.body.apiKey) ? req.body.apiKey : getSettings().jellyfinApiKey;
      if (!url) throw badRequest('Adresse mangler');
      const pub = await waitForJellyfin(url, 5000).catch(() => null);
      if (!pub) return { ok: false, error: 'Fikk ikke kontakt med Jellyfin på den adressen' };
      if (!key) return { ok: false, version: pub.Version, error: 'API-nøkkel mangler' };
      try {
        const info = await jf<Dto>('GET', '/System/Info', { url, token: key, timeoutMs: 5000 });
        return { ok: true, version: info.Version, serverName: info.ServerName };
      } catch {
        return { ok: false, version: pub.Version, error: 'Jellyfin avviste API-nøkkelen' };
      }
    });

    r.post<{ Body: { libraries?: boolean; watchState?: boolean } }>('/api/engine/migrate', async (req) => {
      guard(req);
      const t = queueMigration({ libraries: req.body?.libraries !== false, watchState: req.body?.watchState !== false });
      return { taskId: t.id };
    });

    // Raw Jellyfin view of an item (seasons/episodes with and without user, user policy, library options) for debugging
    r.get<{ Params: { id: string } }>('/api/engine/debug/item/:id', async (req) => {
      guard(req);
      return debugItem(req, req.params.id);
    });

    r.get('/api/engine/log', async (req) => {
      requireAdmin(req);
      return { lines: managed.log.slice(-200) };
    });
  });

  // Settings changed through PATCH /api/settings → apply engine changes
  app.addHook('onResponse', async (req, reply) => {
    if (req.method === 'PATCH' && req.url.split('?')[0] === '/api/settings' && reply.statusCode < 300) {
      const body = (req.body ?? {}) as Record<string, unknown>;
      if (ENGINE_KEYS.some((k) => k in body)) {
        engineState.ready = false;
        void reconcile();
      }
    }
  });

  app.addHook('onClose', async () => {
    await managed.stop();
  });

  setInterval(() => void health(), 30_000).unref();
  void reconcile();
}

export { getTarget };
