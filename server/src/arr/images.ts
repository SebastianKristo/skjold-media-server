/**
 * Image proxy for Sonarr/Radarr artwork (public like /api/images, cached in <dataDir>/arr-images):
 *  - GET /api/arr/image/:kind/:id/:type.jpg – the copy Sonarr/Radarr keep (`/api/v3/mediacover/{id}/{type}.jpg`)
 *  - GET /api/arr/image/remote/:b64.jpg    – TMDB/TVDB/fanart posters of lookup results (allow-listed hosts only)
 */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { config } from '../config.js';
import { notFound } from '../util/misc.js';
import { arrFetch, isArrKind, remoteHostAllowed } from './client.js';

const dir = path.join(config.dataDir, 'arr-images');
fs.mkdirSync(dir, { recursive: true });
const TTL = 7 * 86_400_000;
const MAX = 8 * 1024 * 1024;

function fromCache(file: string) {
  try {
    const st = fs.statSync(file);
    if (Date.now() - st.mtimeMs < TTL) return fs.readFileSync(file);
  } catch {
    /* miss */
  }
  return null;
}

async function readLimited(res: Response): Promise<Buffer | null> {
  const ct = res.headers.get('content-type') ?? '';
  if (!res.ok || !/^image\//i.test(ct)) return null;
  const buf = Buffer.from(await res.arrayBuffer());
  return buf.length > MAX ? null : buf;
}

function send(req: FastifyRequest, reply: FastifyReply, buf: Buffer) {
  const etag = `"${crypto.createHash('sha1').update(buf).digest('hex').slice(0, 16)}"`;
  reply.header('Cache-Control', 'public, max-age=86400');
  reply.header('ETag', etag);
  reply.header('Access-Control-Allow-Origin', '*');
  if (req.headers['if-none-match'] === etag) return reply.code(304).send();
  const type = buf[0] === 0x89 ? 'image/png' : buf[0] === 0x52 && buf[8] === 0x57 ? 'image/webp' : 'image/jpeg';
  return reply.type(type).send(buf);
}

const inflight = new Map<string, Promise<Buffer | null>>();
function once(key: string, fn: () => Promise<Buffer | null>) {
  let p = inflight.get(key);
  if (!p) {
    p = fn().finally(() => inflight.delete(key));
    inflight.set(key, p);
  }
  return p;
}

export async function arrImage(req: FastifyRequest, reply: FastifyReply, kind: string, id: string, file: string) {
  const m = file.match(/^(poster|fanart|banner|clearlogo)(-\d+)?\.jpg$/);
  if (!isArrKind(kind) || !/^\d{1,9}$/.test(id) || !m) throw notFound();
  const cacheFile = path.join(dir, `${kind}-${id}-${m[1]}${m[2] ?? ''}.jpg`);
  const hit = fromCache(cacheFile);
  if (hit) return send(req, reply, hit);
  const buf = await once(cacheFile, async () => {
    const res = await arrFetch(kind, 'GET', `/api/v3/mediacover/${id}/${file}`, { timeoutMs: 15_000 }).catch(() => null);
    const b = res ? await readLimited(res) : null;
    if (b) fs.writeFileSync(cacheFile, b);
    return b;
  });
  if (!buf) {
    const stale = fs.existsSync(cacheFile) ? fs.readFileSync(cacheFile) : null;
    if (stale) return send(req, reply, stale);
    throw notFound('Bilde mangler');
  }
  return send(req, reply, buf);
}

export async function remoteImage(req: FastifyRequest, reply: FastifyReply, enc: string) {
  const b64 = enc.replace(/\.jpg$/, '');
  let url: URL;
  try {
    url = new URL(Buffer.from(b64, 'base64url').toString('utf8'));
  } catch {
    throw notFound();
  }
  if (url.protocol !== 'https:' || !remoteHostAllowed(url.hostname)) throw notFound();
  const cacheFile = path.join(dir, `remote-${crypto.createHash('sha1').update(url.toString()).digest('hex')}.jpg`);
  const hit = fromCache(cacheFile);
  if (hit) return send(req, reply, hit);
  const buf = await once(cacheFile, async () => {
    const res = await fetch(url, { signal: AbortSignal.timeout(15_000), redirect: 'error' }).catch(() => null);
    const b = res ? await readLimited(res) : null;
    if (b) fs.writeFileSync(cacheFile, b);
    return b;
  });
  if (!buf) throw notFound('Bilde mangler');
  return send(req, reply, buf);
}
