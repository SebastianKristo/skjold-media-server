/**
 * Request interception for the Jellyfin engine. Engine handlers are registered with the same paths as the builtin
 * routes (docs/API.md); a root preHandler hook runs them instead of the builtin handlers while engine mode is
 * active. Builtin route files therefore stay untouched and builtin mode keeps working unchanged.
 */
import type { FastifyInstance, FastifyReply, FastifyRequest } from 'fastify';
import { requireAdmin } from '../auth.js';
import { HttpError } from '../util/misc.js';
import { engineActive, engineState } from './state.js';

/** Return this from a handler to fall through to the builtin route. */
export const PASS = Symbol('pass');

export type EngineHandler = (req: FastifyRequest<any>, reply: FastifyReply, params: Record<string, string>) => Promise<unknown>;

interface Route {
  method: string;
  re: RegExp;
  keys: string[];
  handler: EngineHandler;
  admin: boolean;
  public: boolean;
}

const routes: Route[] = [];

function compile(pattern: string) {
  const keys: string[] = [];
  const src = pattern
    .split(/(:\w+)/)
    .map((part) => {
      if (part.startsWith(':')) {
        keys.push(part.slice(1));
        return '([^/]+?)';
      }
      return part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    })
    .join('');
  return { re: new RegExp(`^${src}$`), keys };
}

export function on(method: string | string[], pattern: string, handler: EngineHandler, opts: { admin?: boolean } = {}) {
  const { re, keys } = compile(pattern);
  for (const m of Array.isArray(method) ? method : [method]) routes.push({ method: m.toUpperCase(), re, keys, handler, admin: !!opts.admin, public: false });
}

export function match(method: string, url: string) {
  const m = method === 'HEAD' ? 'GET' : method;
  for (const r of routes) {
    if (r.method !== m) continue;
    const hit = r.re.exec(url);
    if (!hit) continue;
    const params: Record<string, string> = {};
    r.keys.forEach((k, i) => {
      try {
        params[k] = decodeURIComponent(hit[i + 1]!);
      } catch {
        params[k] = hit[i + 1]!;
      }
    });
    return { route: r, params };
  }
  return null;
}

export function installInterceptor(app: FastifyInstance) {
  app.addHook('preHandler', async (req, reply) => {
    if (!engineActive()) return;
    const url = req.url.split('?')[0]!;
    if (!url.startsWith('/api/')) return;
    const m = match(req.method, url);
    if (!m) return;
    if (m.route.admin) requireAdmin(req);
    if (!engineState.ready) {
      throw new HttpError(503, engineState.error ? `Medie-motoren er ikke tilgjengelig: ${engineState.error}` : 'Medie-motoren (Jellyfin) starter – prøv igjen om litt');
    }
    const out = await m.route.handler(req, reply, m.params);
    if (out === PASS) return;
    if (out === reply || reply.sent) return reply;
    reply.send(out);
    return reply;
  });
}
