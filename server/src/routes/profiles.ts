/** Household profiles (docs/PROFILES.md). Same handlers in both engine modes. */
import type { FastifyInstance } from 'fastify';
import { createProfile, deleteProfile, deviceInfo, listProfiles, setHouseholdDevice, switchProfile, updateProfile, type ProfileBody } from '../profiles/index.js';

export default async function profileRoutes(app: FastifyInstance) {
  app.get('/api/profiles', async (req) => listProfiles(req));

  app.post<{ Params: { id: string }; Body: { pin?: string } }>('/api/profiles/:id/switch', async (req, reply) => {
    try {
      return switchProfile(req, req.params.id, req.body?.pin);
    } catch (e: any) {
      if (e?.body) return reply.code(e.statusCode).send(e.body); // { error: "pin" | "locked", message, attemptsLeft?, retryAfter? }
      throw e;
    }
  });

  app.post<{ Body: ProfileBody }>('/api/profiles', async (req) => createProfile(req, req.body ?? {}));
  app.patch<{ Params: { id: string }; Body: ProfileBody }>('/api/profiles/:id', async (req) => updateProfile(req, req.params.id, req.body ?? {}));
  app.delete<{ Params: { id: string } }>('/api/profiles/:id', async (req) => deleteProfile(req, req.params.id));

  app.get('/api/me/device', async (req) => deviceInfo(req));
  app.patch<{ Body: { householdDevice?: boolean } }>('/api/me/device', async (req) => setHouseholdDevice(req, req.body?.householdDevice));
}
