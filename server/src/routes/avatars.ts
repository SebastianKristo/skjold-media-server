// Profile pictures: GET /api/users/:id/avatar (public, like /api/images), PUT/DELETE /api/me/avatar.
import type { FastifyInstance } from 'fastify';
import { AVATAR_MAX_BYTES, readAvatar, removeAvatar, saveAvatar } from '../avatars.js';
import { rateLimit } from '../passwordless/core.js';
import { HttpError } from '../util/misc.js';

export const AVATARS_PUBLIC = /^\/api\/users\/[A-Za-z0-9_-]+\/avatar$/;

/** First file part of a multipart/form-data body (enough for a single avatar upload). */
function firstMultipartFile(body: Buffer, contentType: string): Buffer | null {
  const m = contentType.match(/boundary=(?:"([^"]+)"|([^;]+))/i);
  const boundary = m?.[1] ?? m?.[2];
  if (!boundary) return null;
  const delim = Buffer.from(`--${boundary}`);
  let pos = body.indexOf(delim);
  while (pos >= 0) {
    const start = pos + delim.length;
    const next = body.indexOf(delim, start);
    if (next < 0) break;
    const part = body.subarray(start, next);
    const headEnd = part.indexOf('\r\n\r\n');
    if (headEnd >= 0) {
      const head = part.subarray(0, headEnd).toString('utf8');
      if (/filename=|content-type:\s*image\//i.test(head)) {
        let data = part.subarray(headEnd + 4);
        if (data.subarray(-2).toString() === '\r\n') data = data.subarray(0, -2);
        return data;
      }
    }
    pos = next;
  }
  return null;
}

export default async function avatarRoutes(app: FastifyInstance) {
  const limit = AVATAR_MAX_BYTES + 64 * 1024;
  app.addContentTypeParser(/^image\//i, { parseAs: 'buffer', bodyLimit: limit }, (_req, body, done) => done(null, body));
  app.addContentTypeParser(/^multipart\/form-data/i, { parseAs: 'buffer', bodyLimit: limit }, (_req, body, done) => done(null, body));
  app.addContentTypeParser('application/octet-stream', { parseAs: 'buffer', bodyLimit: limit }, (_req, body, done) => done(null, body));

  app.get<{ Params: { id: string } }>('/api/users/:id/avatar', async (req, reply) => {
    const a = readAvatar(req.params.id);
    if (!a) throw new HttpError(404, 'Ingen profilbilde');
    reply.header('ETag', a.etag).header('Cache-Control', 'public, max-age=86400');
    if (req.headers['if-none-match'] === a.etag) return reply.code(304).send();
    return reply.type(a.type).send(a.bytes);
  });

  app.put('/api/me/avatar', async (req) => {
    rateLimit(`avatar:${req.user.id}`, 20, 10 * 60_000);
    const type = String(req.headers['content-type'] ?? '');
    const body = req.body;
    if (!Buffer.isBuffer(body)) throw new HttpError(415, 'Send bildet som image/* eller multipart/form-data');
    const file = /^multipart\//i.test(type) ? firstMultipartFile(body, type) : body;
    if (!file) throw new HttpError(400, 'Fant ikke noe bilde i opplastingen');
    return saveAvatar(req.user.id, file, 'upload');
  });

  app.delete('/api/me/avatar', async (req) => removeAvatar(req.user.id));
}
