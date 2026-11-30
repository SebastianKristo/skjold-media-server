/** Sonarr / Radarr endpoints (docs/ARR.md). Served by these handlers in both engine modes. */
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { requireAdmin } from '../auth.js';
import { getSettings } from '../settings.js';
import { badRequest, forbidden, HttpError } from '../util/misc.js';
import { arrConfigured, arrTarget, isArrKind, normalizeArrUrl, testArr, type ArrKind } from '../arr/client.js';
import { arrImage, remoteImage } from '../arr/images.js';
import { fetchQueue, removeFromQueue } from '../arr/queue.js';
import { searchArr, showDetail } from '../arr/search.js';
import { ensureWebhook, registerArrWebhook, webhookStatus } from '../arr/webhook.js';
import { approveRequest, createRequest, declineRequest, deleteRequest, listRequests } from '../arr/requests.js';

/** Image proxy is public like /api/images (ids are not secrets, the API key stays on the server). */
export const ARR_PUBLIC = /^\/api\/arr\/image\//;

const noKids = (req: FastifyRequest) => {
  if ((req.user as any)?.isKid) throw forbidden('Ikke tilgjengelig for barneprofiler');
};
const needArr = () => {
  if (!arrConfigured('sonarr') && !arrConfigured('radarr')) throw new HttpError(409, 'Sonarr/Radarr er ikke satt opp');
};

export default async function arrRoutes(app: FastifyInstance) {
  registerArrWebhook(app);

  // «Varsle Skjold» status per Sonarr/Radarr (Nedlastere) and a manual reconnect
  app.get('/api/admin/arr/webhooks', async (req) => {
    requireAdmin(req);
    return { sonarr: webhookStatus('sonarr'), radarr: webhookStatus('radarr') };
  });
  app.post<{ Body: { kind?: string } }>('/api/admin/arr/webhooks', async (req) => {
    requireAdmin(req);
    const kind = req.body?.kind;
    if (!isArrKind(kind)) throw badRequest('kind må være sonarr eller radarr');
    return ensureWebhook(kind);
  });
  app.post<{ Body: { kind?: string; url?: string; apiKey?: string } }>('/api/admin/arr/test', async (req) => {
    requireAdmin(req);
    const kind = req.body?.kind;
    if (!isArrKind(kind)) throw badRequest("kind må være 'sonarr' eller 'radarr'");
    const url = normalizeArrUrl(String(req.body?.url ?? ''));
    if (!/^https?:\/\/[^\s/]+/i.test(url)) throw badRequest('Adressen må starte med http:// eller https://');
    const typed = String(req.body?.apiKey ?? '').trim();
    // empty / masked → the stored key (the form never receives it)
    const apiKey = typed && !/^•+$/.test(typed) ? typed : arrTarget(kind)?.apiKey ?? (kind === 'sonarr' ? getSettings().sonarrApiKey : getSettings().radarrApiKey);
    if (!apiKey) return { ok: false, error: 'API-nøkkel mangler (Innstillinger › Generelt › Sikkerhet i Sonarr/Radarr)' };
    return testArr(kind, { url, apiKey });
  });

  app.get<{ Querystring: { q?: string; type?: string } }>('/api/arr/search', async (req) => {
    noKids(req);
    needArr();
    const type = req.query.type === 'movie' || req.query.type === 'show' ? req.query.type : 'all';
    return searchArr(req.user.id, String(req.query.q ?? ''), type);
  });

  app.get<{ Params: { id: string } }>('/api/arr/show/:id', async (req) => {
    noKids(req);
    return showDetail(req.user.id, req.params.id);
  });

  app.get<{ Querystring: { mine?: string; status?: string } }>('/api/arr/requests', async (req) => {
    const mine = req.query.mine === '1' || !req.user.isAdmin;
    return listRequests({ userId: mine ? req.user.id : undefined, status: req.query.status });
  });

  app.post<{ Body: Record<string, any> }>('/api/arr/requests', async (req) => createRequest(req.user, req.body ?? {}));

  app.post<{ Params: { id: string } }>('/api/arr/requests/:id/approve', async (req) => {
    requireAdmin(req);
    return approveRequest(req.params.id, req.user);
  });

  app.post<{ Params: { id: string }; Body: { message?: string } }>('/api/arr/requests/:id/decline', async (req) => {
    requireAdmin(req);
    return declineRequest(req.params.id, req.user, req.body?.message);
  });

  app.delete<{ Params: { id: string } }>('/api/arr/requests/:id', async (req) => deleteRequest(req.params.id, req.user));

  app.get('/api/arr/queue', async (req) => {
    noKids(req);
    if (!arrConfigured('sonarr') && !arrConfigured('radarr')) return { items: [], errors: [] };
    return fetchQueue(true);
  });

  app.delete<{ Params: { kind: string; id: string }; Querystring: { blocklist?: string } }>('/api/arr/queue/:kind/:id', async (req) => {
    requireAdmin(req);
    if (!isArrKind(req.params.kind) || !/^\d+$/.test(req.params.id)) throw badRequest('Ugyldig køelement');
    await removeFromQueue(req.params.kind as ArrKind, Number(req.params.id), req.query.blocklist === '1');
    return { ok: true };
  });

  app.get<{ Params: { enc: string } }>('/api/arr/image/remote/:enc', async (req, reply) => remoteImage(req, reply, req.params.enc));
  app.get<{ Params: { kind: string; id: string; file: string } }>('/api/arr/image/:kind/:id/:file', async (req, reply) =>
    arrImage(req, reply, req.params.kind, req.params.id, req.params.file),
  );
}
