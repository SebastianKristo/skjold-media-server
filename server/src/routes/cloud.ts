// Skjold Cloud: pairing with Skjold-hjem (admin + first-run setup), heartbeat, unpairing, remote access via a Skjold
// domain, and B3 token exchange for the apps. See docs/API.md «Skjold Cloud» and docs/SKJOLD-CLOUD.md.
import type { FastifyInstance, FastifyReply } from 'fastify';
import { VIA_SKJOLD, requireAdmin } from '../auth.js';
import { HttpError } from '../util/misc.js';
import { checkLimit, rateLimit, requestOrigin } from '../passwordless/core.js';
import { NOT_LINKED_MESSAGE, skjoldIdEnabled, uniqueUsername } from '../passwordless/skjoldId.js';
import { cancelPairing, cloudPaired, cloudStatus, heartbeat, pairingStatus, setRemote, startPairing, unpair } from '../cloud/pairing.js';
import { userForClaims, verifyIdToken } from '../cloud/tokenExchange.js';
import { membersView, syncMembers } from '../cloud/members.js';
import { setupRequired } from './auth.js';
import { authResponse } from './passwordless.js';

/** Public (no token) endpoints of this module – merged into the PUBLIC list in index.ts. */
export const CLOUD_PUBLIC = /^\/api\/(setup\/cloud\/(start|[A-Za-z0-9_-]{32,})|auth\/skjold\/token-exchange)$/;

const noStore = (reply: FastifyReply) => reply.header('Cache-Control', 'no-store');

export default async function cloudRoutes(app: FastifyInstance) {
  // ───────────── Admin: pair / status / sync / unpair / remote access
  app.post('/api/cloud/pair/start', async (req) => {
    requireAdmin(req);
    rateLimit(`cloud-pair:${req.user.id}`, 20, 10 * 60_000);
    return startPairing({ mode: 'admin', userId: req.user.id, origin: requestOrigin(req) });
  });
  app.get<{ Params: { id: string } }>('/api/cloud/pair/:id', async (req, reply) => {
    requireAdmin(req);
    noStore(reply);
    return pairingStatus(req.params.id, 'admin');
  });
  app.delete<{ Params: { id: string } }>('/api/cloud/pair/:id', async (req) => {
    requireAdmin(req);
    return cancelPairing(req.params.id, 'admin');
  });
  app.get('/api/cloud/status', async (req) => {
    requireAdmin(req);
    return cloudStatus();
  });
  app.post('/api/cloud/sync', async (req) => {
    requireAdmin(req);
    rateLimit(`cloud-sync:${req.user.id}`, 30, 10 * 60_000);
    return heartbeat();
  });
  app.delete('/api/cloud', async (req) => {
    requireAdmin(req);
    return unpair();
  });
  app.get('/api/cloud/members', async (req) => {
    requireAdmin(req);
    return membersView();
  });
  app.post('/api/cloud/members/sync', async (req) => {
    requireAdmin(req);
    rateLimit(`cloud-members:${req.user.id}`, 30, 10 * 60_000);
    const r = await syncMembers((e) => req.log.warn({ err: e }, 'Skjold Cloud member sync'));
    return { ...membersView(), result: r };
  });
  app.put<{ Body: { enabled?: boolean; name?: string } }>('/api/cloud/remote', async (req) => {
    requireAdmin(req);
    rateLimit(`cloud-remote:${req.user.id}`, 20, 10 * 60_000);
    await setRemote(req.body ?? {});
    return cloudStatus();
  });

  // ───────────── First-run setup with Skjold (public while no users exist)
  app.post<{ Body: { serverName?: string } }>('/api/setup/cloud/start', async (req) => {
    if (!setupRequired()) throw new HttpError(409, 'Serveren er allerede satt opp');
    rateLimit(`cloud-setup:${req.ip}`, 10, 10 * 60_000);
    return startPairing({ mode: 'setup', origin: requestOrigin(req), serverName: req.body?.serverName });
  });
  app.get<{ Params: { id: string } }>('/api/setup/cloud/:id', async (req, reply) => {
    noStore(reply);
    rateLimit(`cloud-setup-poll:${req.ip}`, 120, 60_000);
    return pairingStatus(req.params.id, 'setup');
  });
  app.delete<{ Params: { id: string } }>('/api/setup/cloud/:id', async (req) => cancelPairing(req.params.id, 'setup'));

  // ───────────── B3: app id_token (aud skjold-media-app) → Skjold token
  app.post<{ Body: { id_token?: string; deviceName?: string; deviceType?: string } }>('/api/auth/skjold/token-exchange', async (req, reply) => {
    const key = `token-exchange:${req.ip}`;
    checkLimit(key, 20);
    if (!skjoldIdEnabled() && !cloudPaired()) throw new HttpError(400, 'Logg inn med Skjold er ikke satt opp på denne serveren');
    let claims;
    try {
      claims = await verifyIdToken(req.body?.id_token);
    } catch (e) {
      if (e instanceof HttpError && e.statusCode === 401) rateLimit(key, 1e9, 5 * 60_000);
      throw e;
    }
    let userId = userForClaims(claims, uniqueUsername);
    // Shared with this server in Skjold Cloud a minute ago? Fetch the member list once and try again.
    if (!userId && cloudPaired()) {
      await syncMembers((e) => req.log.warn({ err: e }, 'Skjold Cloud member sync'));
      userId = userForClaims(claims, uniqueUsername);
    }
    if (!userId) return reply.code(403).send({ error: 'not_linked', message: NOT_LINKED_MESSAGE });
    return authResponse(userId, req.body?.deviceName, req.body?.deviceType, VIA_SKJOLD);
  });
}
