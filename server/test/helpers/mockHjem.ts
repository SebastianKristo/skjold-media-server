// Mock Skjold-hjem for tests and local UI checks: Skjold Cloud A1/A3/A4 (+ D remote), OIDC discovery and an ES256 JWKS.
// Run standalone: `npx tsx test/helpers/mockHjem.ts [port]` – then approve with POST /mock/approve { "user_code": "…" }.
import crypto from 'node:crypto';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { pathToFileURL } from 'node:url';

export type Scenario = 'approve' | 'deny' | 'expire' | 'slow' | 'manual';

interface PairRow {
  userCode: string;
  body: any;
  scenario: Scenario;
  polls: number;
  decision: 'approve' | 'deny' | null;
  delivered: boolean;
}

const ALPHA = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const rnd = (n: number) => crypto.randomBytes(n).toString('base64url');
const userCode = () => {
  let s = '';
  for (let i = 0; i < 8; i++) s += ALPHA[crypto.randomInt(ALPHA.length)];
  return `${s.slice(0, 4)}-${s.slice(4)}`;
};

export async function startMockHjem(port = 0) {
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const jwk = { ...publicKey.export({ format: 'jwk' }), kid: 'k1', alg: 'ES256', use: 'sig' };
  const pairs = new Map<string, PairRow>();
  const servers = new Map<string, { secret: string; revoked: boolean; remote: any; lastName?: string }>();

  const mock = {
    url: '',
    scenario: 'approve' as Scenario,
    pendingPolls: 1,
    interval: 0,
    expiresIn: 600,
    /** poll `remote`: true → tunnel, false → { enabled: false, error: remoteError }, 'absent' → no remote (hjem before D) */
    remoteOnPoll: true as boolean | 'absent',
    remoteError: 'Cloudflare-nøkkelen mangler' as string | null,
    /** status for PUT …/remote (null = ok) */
    remotePutError: null as null | 400 | 403 | 503,
    /** oidc: null in the poll result (hjem got no usable redirect_uris) */
    oidcNull: false,
    /** F members list; null = endpoint not built yet (404) */
    members: null as null | Record<string, unknown>[],
    memberCalls: 0,
    account: { sub: 'usr_sebastian', email: 'sebastian@example.no', name: 'Sebastian Kristo', picture: 'https://example.no/avatar.png' } as Record<string, string>,
    starts: [] as any[],
    polls: [] as string[],
    heartbeats: [] as { id: string; auth: string | undefined; body: any }[],
    remotePuts: [] as { id: string; body: any }[],
    deletes: [] as string[],
    servers,
    pairs,
    revoke(id: string) {
      const s = servers.get(id);
      if (s) s.revoked = true;
    },
    restore(id: string) {
      const s = servers.get(id);
      if (s) s.revoked = false;
    },
    decide(code: string, decision: 'approve' | 'deny') {
      for (const p of pairs.values()) if (p.userCode === code.toUpperCase()) p.decision = decision;
    },
    /** Sign an id_token like Skjold-hjem would. */
    sign(claims: Record<string, unknown>, opts: { key?: crypto.KeyObject; kid?: string; alg?: string } = {}) {
      const nowS = Math.floor(Date.now() / 1000);
      const header = { alg: opts.alg ?? 'ES256', typ: 'JWT', kid: opts.kid ?? 'k1' };
      const payload = { iss: mock.url, aud: 'skjold-media-app', iat: nowS, exp: nowS + 300, ...claims };
      const enc = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url');
      const data = `${enc(header)}.${enc(payload)}`;
      const sig = crypto.sign('sha256', Buffer.from(data), { key: opts.key ?? privateKey, dsaEncoding: 'ieee-p1363' });
      return `${data}.${sig.toString('base64url')}`;
    },
    close: async () => {},
  };

  const remoteFor = (name: string, enabled: boolean, withToken: boolean) => ({
    enabled,
    hostname: `media-${name}.skjold-lab.com`,
    url: `https://media-${name}.skjold-lab.com`,
    tunnel_id: 'tun_1',
    ...(withToken ? { tunnel_token: `eyJ${rnd(24)}` } : {}),
  });

  const server = http.createServer(async (req, res) => {
    const chunks: Buffer[] = [];
    for await (const c of req) chunks.push(c as Buffer);
    let body: any = {};
    try {
      body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : {};
    } catch {
      /* not JSON */
    }
    const send = (status: number, data?: unknown) => {
      if (data === undefined) {
        res.writeHead(status);
        return res.end();
      }
      res.writeHead(status, { 'content-type': 'application/json', 'access-control-allow-origin': '*' });
      res.end(JSON.stringify(data));
    };
    const url = new URL(req.url ?? '/', 'http://x');
    const p = url.pathname;
    const basic = () => {
      const h = req.headers.authorization ?? '';
      if (!h.startsWith('Basic ')) return null;
      const [id, secret] = Buffer.from(h.slice(6), 'base64').toString('utf8').split(':');
      const s = id ? servers.get(id) : undefined;
      return s && !s.revoked && s.secret === secret ? id! : null;
    };

    if (p === '/.well-known/openid-configuration')
      return send(200, {
        issuer: mock.url,
        authorization_endpoint: `${mock.url}/oauth/authorize`,
        token_endpoint: `${mock.url}/oauth/token`,
        jwks_uri: `${mock.url}/.well-known/jwks.json`,
        id_token_signing_alg_values_supported: ['ES256'],
        code_challenge_methods_supported: ['S256'],
        response_types_supported: ['code'],
      });
    if (p === '/.well-known/jwks.json') return send(200, { keys: [jwk] });

    if (req.method === 'POST' && p === '/api/cloud/pair/start') {
      mock.starts.push(body);
      const device = rnd(32);
      const code = userCode();
      pairs.set(device, { userCode: code, body, scenario: mock.scenario, polls: 0, decision: null, delivered: false });
      return send(200, {
        device_code: device,
        user_code: code,
        verification_uri: `${mock.url}/koble`,
        verification_uri_complete: `${mock.url}/koble?kode=${code}`,
        expires_in: mock.expiresIn,
        interval: mock.interval,
      });
    }
    if (req.method === 'POST' && p === '/api/cloud/pair/poll') {
      const row = pairs.get(body.device_code);
      mock.polls.push(body.device_code);
      if (!row || row.delivered) return send(400, { error: 'expired_token' });
      row.polls++;
      const pending = () => send(428, { error: 'authorization_pending' });
      const approve = () => {
        row.delivered = true;
        const id = `srv_${rnd(8)}`;
        const secret = `sks_${rnd(24)}`;
        const remote =
          mock.remoteOnPoll === 'absent' ? undefined : mock.remoteOnPoll ? remoteFor('hjemme', true, true) : { enabled: false, ...(mock.remoteError ? { error: mock.remoteError } : {}) };
        servers.set(id, { secret, revoked: false, remote });
        return send(200, {
          server_id: id,
          server_secret: secret,
          oidc: mock.oidcNull ? null : { issuer: mock.url, client_id: `skjold_${rnd(8)}`, client_secret: `skh_${rnd(24)}` },
          account: mock.account,
          ...(remote ? { remote } : {}),
        });
      };
      switch (row.scenario) {
        case 'expire':
          return send(400, { error: 'expired_token' });
        case 'deny':
          return row.polls <= mock.pendingPolls ? pending() : send(400, { error: 'access_denied' });
        case 'slow':
          return row.polls === 1 ? send(429, { error: 'slow_down' }) : row.polls <= 1 + mock.pendingPolls ? pending() : approve();
        case 'manual':
          return row.decision === 'approve' ? approve() : row.decision === 'deny' ? send(400, { error: 'access_denied' }) : pending();
        default:
          return row.polls <= mock.pendingPolls ? pending() : approve();
      }
    }
    const m = p.match(/^\/api\/cloud\/servers\/([^/]+)(\/remote|\/members)?$/);
    if (m) {
      const id = basic();
      if (!id || id !== decodeURIComponent(m[1]!)) return send(401, { error: 'invalid_client' });
      if (m[2] === '/members' && req.method === 'GET') {
        mock.memberCalls++;
        return mock.members ? send(200, mock.members) : send(404, { error: 'not_found' });
      }
      if (m[2] && req.method === 'PUT') {
        mock.remotePuts.push({ id, body });
        if (mock.remotePutError === 403) return send(403, { error: 'forbidden' });
        if (mock.remotePutError === 503) return send(503, { error: 'not_configured' });
        if (mock.remotePutError === 400) return send(400, { error: 'remote_failed', message: 'Cloudflare svarte 500' });
        if (body.name === 'tatt') return send(400, { error: 'remote_failed', message: 'Navnet media-tatt er tatt' });
        const s = servers.get(id)!;
        const name = body.name ?? s.lastName ?? 'hjemme';
        s.lastName = name;
        // tunnel_token whenever enabled (a rename makes a new tunnel; the same name gives a new token for the same tunnel)
        s.remote = body.enabled ? remoteFor(name, true, true) : { enabled: false };
        return send(200, { remote: s.remote });
      }
      if (req.method === 'PUT') {
        mock.heartbeats.push({ id, auth: req.headers.authorization, body });
        return send(200, { ok: true, server_id: id });
      }
      if (req.method === 'DELETE') {
        mock.deletes.push(id);
        servers.delete(id);
        return send(204);
      }
    }
    // Manual control (UI checks)
    if (req.method === 'POST' && p === '/mock/approve') {
      mock.decide(String(body.user_code ?? ''), 'approve');
      return send(200, { ok: true });
    }
    if (req.method === 'POST' && p === '/mock/deny') {
      mock.decide(String(body.user_code ?? ''), 'deny');
      return send(200, { ok: true });
    }
    if (req.method === 'POST' && p === '/mock/scenario') {
      mock.scenario = body.scenario;
      return send(200, { ok: true });
    }
    if (req.method === 'POST' && p === '/mock/members') {
      mock.members = Array.isArray(body) ? body : null;
      return send(200, { ok: true });
    }
    if (req.method === 'POST' && p === '/mock/account') {
      mock.account = body;
      return send(200, { ok: true });
    }
    if (p === '/mock/pending') return send(200, [...pairs.values()].filter((r) => !r.delivered && !r.decision).map((r) => r.userCode));
    if (p === '/koble') {
      res.writeHead(200, { 'content-type': 'text/html' });
      return res.end('<h1>Skjold-hjem (mock)</h1>');
    }
    send(404, { error: 'not_found' });
  });
  await new Promise<void>((resolve) => server.listen(port, '127.0.0.1', resolve));
  mock.url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  mock.close = () => new Promise<void>((resolve) => server.close(() => resolve()));
  return mock;
}

export type MockHjem = Awaited<ReturnType<typeof startMockHjem>>;

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const m = await startMockHjem(Number(process.argv[2] ?? 0));
  m.scenario = (process.argv[3] as Scenario) || 'manual';
  console.log(`mock Skjold-hjem på ${m.url} (scenario ${m.scenario})`);
}
