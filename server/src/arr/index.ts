/** Sonarr / Radarr integration (docs/ARR.md). Routes: routes/arr.ts. */
import type { FastifyInstance } from 'fastify';
import { getSettings, onSettingsChange } from '../settings.js';
import { badRequest } from '../util/misc.js';
import { arrConfigured, normalizeArrUrl } from './client.js';
import { forgetCatalog } from './catalog.js';
import { forgetArrCalendar } from './calendar.js';
import { fetchQueue, watcher } from './queue.js';
import { startArrWebhooks } from './webhook.js';

export { mergeArrCalendar } from './calendar.js';

/** `arr` flags for GET /api/system/info – clients show «Søk og last ned», calendar releases and the server queue only when set up. */
export function arrInfo() {
  const sonarr = arrConfigured('sonarr');
  const radarr = arrConfigured('radarr');
  return { sonarr, radarr, requests: (sonarr || radarr) && getSettings().requestsEnabled };
}

const url = (k: string, v: unknown) => {
  if (typeof v !== 'string') throw badRequest(`${k} må være tekst`);
  const u = normalizeArrUrl(v);
  if (u && !/^https?:\/\/[^\s/]+(\/[^\s]*)?$/i.test(u)) throw badRequest('Adressen må starte med http:// eller https://, f.eks. http://nas.local:8989');
  return u;
};
const id = (k: string, v: unknown) => {
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v === null || v === '' ? 0 : v;
  if (typeof n !== 'number' || !Number.isInteger(n) || n < 0) throw badRequest(`${k} må være et heltall`);
  return n;
};
const str = (k: string, v: unknown) => {
  if (typeof v !== 'string') throw badRequest(`${k} må være tekst`);
  return v.trim();
};

const RULES: Record<string, (v: unknown) => unknown> = {
  sonarrUrl: (v) => url('Sonarr-adresse', v),
  radarrUrl: (v) => url('Radarr-adresse', v),
  sonarrApiKey: (v) => str('Sonarr API-nøkkel', v),
  radarrApiKey: (v) => str('Radarr API-nøkkel', v),
  sonarrQualityProfileId: (v) => id('Kvalitetsprofil', v),
  radarrQualityProfileId: (v) => id('Kvalitetsprofil', v),
  sonarrLanguageProfileId: (v) => id('Språkprofil', v),
  sonarrRootFolder: (v) => str('Rotmappe', v),
  radarrRootFolder: (v) => str('Rotmappe', v),
  radarrMinimumAvailability: (v) => {
    if (v !== 'announced' && v !== 'inCinemas' && v !== 'released') throw badRequest('Ugyldig minimum tilgjengelighet');
    return v;
  },
  requestsEnabled: (v) => {
    if (typeof v !== 'boolean') throw badRequest('requestsEnabled må være true eller false');
    return v;
  },
  requestsAutoApprove: (v) => {
    if (v !== 'admins' && v !== 'everyone') throw badRequest('Ugyldig verdi for automatisk godkjenning');
    return v;
  },
};

export function validateArrPatch(patch: Record<string, unknown>) {
  const out = { ...patch };
  for (const [k, v] of Object.entries(patch)) if (v !== undefined && RULES[k]) out[k] = RULES[k]!(v);
  // never accept the "has key" flags as settings
  delete out.sonarrHasKey;
  delete out.radarrHasKey;
  return out;
}

/** Root-level: settings validation for the arr keys + starting the queue watcher. */
async function arrHooksPlugin(app: FastifyInstance) {
  app.addHook('preValidation', async (req) => {
    if (req.method === 'PATCH' && req.url.split('?')[0] === '/api/settings' && req.user?.isAdmin && req.body && typeof req.body === 'object') {
      req.body = validateArrPatch(req.body as Record<string, unknown>);
    }
  });
  onSettingsChange((changed) => {
    if (changed.some((k) => /^(sonarr|radarr)/.test(String(k)))) {
      forgetCatalog();
      forgetArrCalendar();
      watcher.known.clear();
    }
  });
  // Sonarr/Radarr tell Skjold about imports, renames and deletions (webhook.ts)
  startArrWebhooks();
  // one look at the queue shortly after start: the watcher keeps polling while something is downloading
  setTimeout(() => {
    if (arrConfigured('sonarr') || arrConfigured('radarr')) void fetchQueue(true).catch(() => undefined);
  }, 15_000).unref();
}
(arrHooksPlugin as any)[Symbol.for('skip-override')] = true;
export default arrHooksPlugin;
