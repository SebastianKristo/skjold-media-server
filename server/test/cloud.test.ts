// Skjold Cloud: pairing (setup + settings), heartbeat, unpairing, remote access (cloudflared) and B3 token exchange,
// against a mock Skjold-hjem (test/helpers/mockHjem.ts).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { FastifyInstance } from 'fastify';
import { startMockHjem, type MockHjem } from './helpers/mockHjem.js';

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-cloud-'));
process.env.SKJOLD_DATA_DIR = tmp;
process.env.SKJOLD_LOCAL_URLS = 'http://192.168.1.50:7979';

// Fake cloudflared: records argv + TUNNEL_TOKEN, reports a connection on stderr and stays alive.
const fakeLog = path.join(tmp, 'cloudflared.json');
const fakeBin = path.join(tmp, 'cloudflared');
fs.writeFileSync(
  fakeBin,
  `#!${process.execPath}
require('fs').writeFileSync(${JSON.stringify(fakeLog)}, JSON.stringify({ argv: process.argv.slice(2), token: process.env.TUNNEL_TOKEN || null, pid: process.pid }));
process.stderr.write('2026-11-29T20:40:00Z INF Starting tunnel tunnelID=tun_1\\n');
setTimeout(() => process.stderr.write('2026-11-29T20:40:01Z INF Registered tunnel connection connIndex=0 location=osl01 protocol=quic\\n'), 50);
setInterval(() => {}, 1000);
`,
  { mode: 0o755 },
);
process.env.CLOUDFLARED_PATH = fakeBin;

let hjem: MockHjem;
let app: FastifyInstance;
let pairing: typeof import('../src/cloud/pairing.js');
let tunnel: typeof import('../src/cloud/tunnel.js');
let settings: typeof import('../src/settings.js');
let db: typeof import('../src/db.js');
let adminToken = '';

async function waitFor<T>(fn: () => Promise<T | undefined | false> | T | undefined | false, ms = 5000): Promise<T> {
  const t0 = Date.now();
  for (;;) {
    const v = await fn();
    if (v) return v as T;
    if (Date.now() - t0 > ms) throw new Error('timeout');
    await new Promise((r) => setTimeout(r, 20));
  }
}

const req = async (method: string, url: string, body?: unknown, token: string | null = adminToken) => {
  const res = await app.inject({ method: method as any, url, payload: body as any, headers: token ? { authorization: `Bearer ${token}` } : {} });
  return { status: res.statusCode, body: res.body ? JSON.parse(res.body) : null, raw: res.body };
};

const waitStatus = (url: string, token: string | null = adminToken) =>
  waitFor(async () => {
    const r = await req('GET', url, undefined, token);
    return r.body?.status !== 'pending' && r;
  });

before(async () => {
  hjem = await startMockHjem();
  process.env.SKJOLD_CLOUD_URL = hjem.url;
  settings = await import('../src/settings.js');
  db = await import('../src/db.js');
  pairing = await import('../src/cloud/pairing.js');
  tunnel = await import('../src/cloud/tunnel.js');
  pairing.cloudTiming.minIntervalMs = 10;
  pairing.cloudTiming.slowDownMs = 150;
  tunnel.tunnelTiming.stopGraceMs = 200;

  const Fastify = (await import('fastify')).default;
  const { userFromToken, tokenFromRequest } = await import('../src/auth.js');
  const { HttpError } = await import('../src/util/misc.js');
  const { default: authRoutes } = await import('../src/routes/auth.js');
  const { default: passwordlessRoutes, PASSWORDLESS_PUBLIC } = await import('../src/routes/passwordless.js');
  const { default: cloudRoutes, CLOUD_PUBLIC } = await import('../src/routes/cloud.js');
  const { default: adminRoutes } = await import('../src/routes/admin.js');
  const PUBLIC = [/^\/api\/system\/info$/, /^\/api\/setup$/, /^\/api\/auth\/login$/, PASSWORDLESS_PUBLIC, CLOUD_PUBLIC];
  app = Fastify();
  app.decorateRequest('user', null as any);
  app.addHook('onRequest', async (r) => {
    const url = r.url.split('?')[0]!;
    const u = userFromToken(tokenFromRequest(r));
    if (u) r.user = u;
    else if (!PUBLIC.some((re) => re.test(url))) throw new HttpError(401, 'Ikke innlogget');
  });
  app.setErrorHandler((err: any, _r, reply) => {
    reply.code(err instanceof HttpError ? err.statusCode : (err.statusCode ?? 500)).send({ error: err.message });
  });
  await app.register(authRoutes);
  await app.register(adminRoutes);
  await app.register(passwordlessRoutes);
  await app.register(cloudRoutes);
  await app.ready();
});

after(async () => {
  pairing.cancelAllPairings();
  tunnel.stopTunnel();
  await app.close();
  await hjem.close();
});

test('setup with Skjold: QR + code, approval creates the admin from the Skjold account and signs in once', async () => {
  const info0 = await req('GET', '/api/system/info', undefined, null);
  assert.equal(info0.body.setupRequired, true);
  assert.equal(info0.body.auth.cloud.paired, false);
  assert.equal(info0.body.auth.skjoldId.appClientId, 'skjold-media-app');

  hjem.scenario = 'approve';
  hjem.pendingPolls = 2;
  const start = await req('POST', '/api/setup/cloud/start', { serverName: 'Hjemme' }, null);
  assert.equal(start.status, 200, start.raw);
  assert.match(start.body.userCode, /^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  assert.match(start.body.qrSvg, /^<svg/);
  assert.equal(start.body.verificationUriComplete, `${hjem.url}/koble?kode=${start.body.userCode}`);
  assert.ok(start.body.pairingId.length >= 40);
  assert.ok(Date.parse(start.body.expiresAt) > Date.now() + 9 * 60_000);

  const a1 = hjem.starts.at(-1);
  assert.equal(a1.kind, 'skjold-media');
  assert.equal(a1.name, 'Hjemme');
  assert.equal(a1.port, 7979);
  assert.equal(a1.server_id, null);
  assert.equal(a1.urls.remote, null);
  assert.ok(a1.urls.local.includes('http://192.168.1.50:7979'));
  assert.ok(a1.redirect_uris.includes('http://192.168.1.50:7979/api/auth/skjold/callback'));
  assert.ok(a1.redirect_uris.every((u: string) => u.endsWith('/api/auth/skjold/callback')));

  // the status endpoint is public but only for the unguessable id
  assert.equal((await req('GET', `/api/setup/cloud/${'x'.repeat(43)}`, undefined, null)).status, 404);

  const done = await waitStatus(`/api/setup/cloud/${start.body.pairingId}`, null);
  assert.equal(done.body.status, 'approved');
  assert.equal(done.body.account.email, 'sebastian@example.no');
  assert.ok(done.body.token);
  assert.equal(done.body.user.username, 'sebastian');
  assert.equal(done.body.user.isAdmin, true);
  assert.equal(done.body.user.hasPassword, false);
  adminToken = done.body.token;
  const again = await req('GET', `/api/setup/cloud/${start.body.pairingId}`, undefined, null);
  assert.equal(again.body.status, 'approved');
  assert.equal(again.body.token, undefined, 'token is delivered once');

  const s = settings.getSettings();
  assert.equal(s.serverName, 'Hjemme');
  assert.equal(s.skjoldIdIssuer, hjem.url);
  assert.match(s.skjoldIdClientId, /^skjold_/);
  assert.match(s.skjoldIdClientSecret, /^skh_/);
  const link = db.get<{ user_id: string }>('SELECT user_id FROM skjold_id_links WHERE issuer = ? AND sub = ?', hjem.url, 'usr_sebastian');
  assert.equal(link?.user_id, done.body.user.id);

  // password sign-in is off until the owner chooses one; then no current password is needed
  assert.equal((await req('POST', '/api/auth/login', { username: 'sebastian', password: '' }, null)).status, 401);
  const pw = await req('POST', '/api/me/password', { newPassword: 'hemmelig1' });
  assert.equal(pw.status, 200, pw.raw);
  assert.equal((await req('POST', '/api/auth/login', { username: 'sebastian', password: 'hemmelig1' }, null)).status, 200);

  // setup is closed now
  assert.equal((await req('POST', '/api/setup/cloud/start', {}, null)).status, 409);
  const info = await req('GET', '/api/system/info', undefined, null);
  assert.equal(info.body.auth.cloud.paired, true);
  assert.equal(info.body.auth.skjoldId.enabled, true);
});

test('secrets are never returned by any GET and cannot be set through PATCH /api/settings', async () => {
  const s = settings.getSettings();
  assert.ok(s.cloudServerSecret.startsWith('sks_'));
  assert.ok(s.cloudTunnelToken.startsWith('eyJ'));
  for (const url of ['/api/settings', '/api/cloud/status', '/api/system/info', '/api/auth/skjold/config']) {
    const r = await req('GET', url);
    assert.equal(r.status, 200, url);
    for (const secret of [s.cloudServerSecret, s.skjoldIdClientSecret, s.cloudTunnelToken]) assert.ok(!r.raw.includes(secret), `${url} leaks a secret`);
  }
  const masked = (await req('GET', '/api/settings')).body;
  assert.ok(!('cloudServerSecret' in masked) && !('cloudTunnelToken' in masked) && !('skjoldIdClientSecret' in masked));
  await req('PATCH', '/api/settings', { cloudServerSecret: 'hacked', cloudServerId: 'srv_x', cloudRemote: null });
  assert.equal(settings.getSettings().cloudServerSecret, s.cloudServerSecret);
  assert.equal(settings.getSettings().cloudServerId, s.cloudServerId);
});

test('remote access: poll result starts cloudflared with TUNNEL_TOKEN in env (not argv) and sets remoteUrl', async () => {
  const s = settings.getSettings();
  assert.equal(s.remoteUrl, 'https://media-hjemme.skjold-lab.com');
  assert.equal(s.remoteUrlManual, false);
  const st = await waitFor(async () => {
    const r = await req('GET', '/api/cloud/status');
    return r.body.remote.status === 'connected' && r.body;
  });
  assert.deepEqual(st.remote, { enabled: true, url: 'https://media-hjemme.skjold-lab.com', hostname: 'media-hjemme.skjold-lab.com', status: 'connected', lastError: null });
  const rec = JSON.parse(fs.readFileSync(fakeLog, 'utf8'));
  assert.deepEqual(rec.argv, ['tunnel', '--no-autoupdate', 'run']);
  assert.equal(rec.token, s.cloudTunnelToken);
  assert.ok(!rec.argv.join(' ').includes(s.cloudTunnelToken));
});

test('remote access: rename, invalid / taken names, manual remoteUrl wins, disable stops the tunnel', async () => {
  assert.equal((await req('PUT', '/api/cloud/remote', { enabled: true, name: 'Ugyldig_navn' })).status, 400);
  assert.equal((await req('PUT', '/api/cloud/remote', { enabled: true, name: 'ab' })).status, 400);
  const taken = await req('PUT', '/api/cloud/remote', { enabled: true, name: 'tatt' });
  assert.equal(taken.status, 409);
  assert.match(taken.body.error, /tatt/);

  const renamed = await req('PUT', '/api/cloud/remote', { enabled: true, name: 'stue' });
  assert.equal(renamed.status, 200, renamed.raw);
  assert.equal(renamed.body.remote.url, 'https://media-stue.skjold-lab.com');
  assert.equal(settings.getSettings().remoteUrl, 'https://media-stue.skjold-lab.com');
  assert.deepEqual(hjem.remotePuts.at(-1)!.body, { enabled: true, name: 'stue' });
  // new token → cloudflared restarted with it
  await waitFor(() => JSON.parse(fs.readFileSync(fakeLog, 'utf8')).token === settings.getSettings().cloudTunnelToken);

  // the admin's own address wins …
  await req('PATCH', '/api/settings', { remoteUrl: 'https://media.eksempel.no' });
  assert.equal(settings.getSettings().remoteUrlManual, true);
  await req('PUT', '/api/cloud/remote', { enabled: true });
  assert.equal(settings.getSettings().remoteUrl, 'https://media.eksempel.no');
  // … and clearing it hands the address back to the Skjold domain
  await req('PATCH', '/api/settings', { remoteUrl: '' });
  assert.equal(settings.getSettings().remoteUrl, 'https://media-stue.skjold-lab.com');
  assert.equal(settings.getSettings().remoteUrlManual, false);

  const pid = JSON.parse(fs.readFileSync(fakeLog, 'utf8')).pid;
  const off = await req('PUT', '/api/cloud/remote', { enabled: false });
  assert.equal(off.body.remote.enabled, false);
  assert.equal(off.body.remote.status, 'disabled');
  assert.equal(settings.getSettings().remoteUrl, '');
  await waitFor(() => {
    try {
      process.kill(pid, 0);
      return false;
    } catch {
      return true;
    }
  });
  // back on for the following tests
  const on = await req('PUT', '/api/cloud/remote', { enabled: true });
  assert.equal(on.body.remote.enabled, true);
  assert.equal(settings.getSettings().remoteUrl, 'https://media-stue.skjold-lab.com');
});

test('heartbeat: PUT with Basic auth and the A1 body; 401 marks the link invalid', async () => {
  const s = settings.getSettings();
  const ok = await req('POST', '/api/cloud/sync');
  assert.equal(ok.status, 200, ok.raw);
  assert.equal(ok.body.lastError, null);
  assert.ok(ok.body.lastSyncAt);
  const hb = hjem.heartbeats.at(-1)!;
  assert.equal(hb.id, s.cloudServerId);
  assert.equal(hb.auth, `Basic ${Buffer.from(`${s.cloudServerId}:${s.cloudServerSecret}`).toString('base64')}`);
  assert.equal(hb.body.server_id, undefined);
  assert.equal(hb.body.urls.remote, 'https://media-stue.skjold-lab.com');
  assert.ok(hb.body.redirect_uris.includes('https://media-stue.skjold-lab.com/api/auth/skjold/callback'));

  hjem.revoke(s.cloudServerId);
  const bad = await req('POST', '/api/cloud/sync');
  assert.equal(bad.body.lastError, 'Koblingen er ugyldig – koble til på nytt');
  hjem.restore(s.cloudServerId);
  assert.equal((await req('POST', '/api/cloud/sync')).body.lastError, null);
});

test('pairing from settings: happy path re-uses server_id and links the admin', async () => {
  const before = settings.getSettings().cloudServerId;
  hjem.scenario = 'approve';
  hjem.pendingPolls = 1;
  hjem.account = { sub: 'usr_sebastian', email: 'sebastian@example.no', name: 'Sebastian Kristo', picture: 'http://insecure.example/a.png' };
  const start = await req('POST', '/api/cloud/pair/start');
  assert.equal(start.status, 200, start.raw);
  assert.equal(hjem.starts.at(-1).server_id, before);
  const done = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(done.body.status, 'approved');
  assert.equal(done.body.token, undefined);
  assert.equal(done.body.account.picture, null, 'only https pictures');
  const st = (await req('GET', '/api/cloud/status')).body;
  assert.equal(st.paired, true);
  assert.equal(st.account.email, 'sebastian@example.no');
  assert.ok(st.pairedAt && st.serverId);
  // the setup pairing id is not valid on the admin endpoint and vice versa
  assert.equal((await req('GET', `/api/setup/cloud/${start.body.pairingId}`, undefined, null)).status, 404);
});

test('pairing: denied, expired and slow_down', async () => {
  hjem.scenario = 'deny';
  let start = await req('POST', '/api/cloud/pair/start');
  let r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'denied');

  hjem.scenario = 'expire';
  start = await req('POST', '/api/cloud/pair/start');
  r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'expired');

  // local expiry without hjem saying so
  hjem.scenario = 'manual';
  hjem.expiresIn = 1;
  start = await req('POST', '/api/cloud/pair/start');
  r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'expired');
  hjem.expiresIn = 600;

  hjem.scenario = 'slow';
  hjem.pendingPolls = 1;
  start = await req('POST', '/api/cloud/pair/start');
  await waitFor(() => (pairing._pairingInterval(start.body.pairingId) ?? 0) >= 150);
  assert.equal(pairing._pairingInterval(start.body.pairingId), 150, 'interval grows by slowDownMs');
  r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'approved');
});

test('pairing: non-admins are refused, cancel stops polling', async () => {
  const { createUser, issueToken } = await import('../src/auth.js');
  const uid = createUser('vanlig', 'passord1', false);
  const userToken = issueToken(uid);
  assert.equal((await req('POST', '/api/cloud/pair/start', {}, userToken)).status, 403);
  assert.equal((await req('GET', '/api/cloud/status', undefined, userToken)).status, 403);

  hjem.scenario = 'manual';
  const start = await req('POST', '/api/cloud/pair/start');
  await req('DELETE', `/api/cloud/pair/${start.body.pairingId}`);
  const n = hjem.polls.length;
  await new Promise((r) => setTimeout(r, 100));
  assert.ok(hjem.polls.length <= n + 1);
  assert.equal((await req('GET', `/api/cloud/pair/${start.body.pairingId}`)).body.status, 'expired');
});

test('token exchange (B3): ok / wrong aud / old iat / bad signature / not linked', async () => {
  const ex = (id_token: string) => req('POST', '/api/auth/skjold/token-exchange', { id_token, deviceName: 'iPhone', deviceType: 'ios' }, null);
  const ok = await ex(hjem.sign({ sub: 'usr_sebastian', email: 'sebastian@example.no' }));
  assert.equal(ok.status, 200, ok.raw);
  assert.ok(ok.body.token);
  assert.equal(ok.body.user.username, 'sebastian');

  const own = await ex(hjem.sign({ sub: 'usr_sebastian', aud: settings.getSettings().skjoldIdClientId }));
  assert.equal(own.status, 200, 'the server’s own client_id is accepted too');

  const wrongAud = await ex(hjem.sign({ sub: 'usr_sebastian', aud: 'some-other-app' }));
  assert.equal(wrongAud.status, 401);
  assert.match(wrongAud.body.error, /aud/);

  const nowS = Math.floor(Date.now() / 1000);
  const old = await ex(hjem.sign({ sub: 'usr_sebastian', iat: nowS - 15 * 60, exp: nowS + 600 }));
  assert.equal(old.status, 401);
  const expired = await ex(hjem.sign({ sub: 'usr_sebastian', iat: nowS - 300, exp: nowS - 120 }));
  assert.equal(expired.status, 401);

  const other = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey;
  const forged = await ex(hjem.sign({ sub: 'usr_sebastian' }, { key: other }));
  assert.equal(forged.status, 401);
  assert.match(forged.body.error, /signatur/);
  assert.equal((await ex(hjem.sign({ sub: 'usr_sebastian' }, { alg: 'HS256' }))).status, 401);

  const unknown = await ex(hjem.sign({ sub: 'usr_ukjent' }));
  assert.equal(unknown.status, 403);
  assert.equal(unknown.body.error, 'not_linked');
  assert.ok(unknown.body.message);

  settings.updateSettings({ skjoldIdAutoCreateUsers: true });
  const created = await ex(hjem.sign({ sub: 'usr_ny', email: 'kari@example.no' }));
  assert.equal(created.status, 200, created.raw);
  assert.equal(created.body.user.username, 'kari');
  assert.equal(created.body.user.isAdmin, false);
  settings.updateSettings({ skjoldIdAutoCreateUsers: false });
});

test('unpair: A4 DELETE, then credentials, the auto-filled Skjold-ID client and the Skjold domain are cleared', async () => {
  const id = settings.getSettings().cloudServerId;
  const pid = JSON.parse(fs.readFileSync(fakeLog, 'utf8')).pid;
  const r = await req('DELETE', '/api/cloud');
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.warning, undefined);
  assert.deepEqual(hjem.deletes, [id]);
  const s = settings.getSettings();
  assert.equal(s.cloudServerId, '');
  assert.equal(s.cloudServerSecret, '');
  assert.equal(s.cloudTunnelToken, '');
  assert.equal(s.cloudRemote, null);
  assert.equal(s.skjoldIdClientId, '');
  assert.equal(s.skjoldIdClientSecret, '');
  assert.equal(s.remoteUrl, '');
  const st = (await req('GET', '/api/cloud/status')).body;
  assert.equal(st.paired, false);
  assert.equal(st.remote.status, 'disabled');
  assert.equal(tunnel.tunnelStatus().status, 'disabled');
  await waitFor(() => {
    try {
      process.kill(pid, 0);
      return false;
    } catch {
      return true;
    }
  });
  assert.equal((await req('POST', '/api/cloud/sync')).status, 400);
  assert.equal((await req('POST', '/api/auth/skjold/token-exchange', { id_token: hjem.sign({ sub: 'usr_sebastian' }) }, null)).status, 400);
});

test('tunnel manager: restarts with backoff, missing binary → error', async () => {
  tunnel.tunnelTiming.initialBackoffMs = 30;
  // a binary that exits right away → error + restart
  const crash = path.join(tmp, 'crash');
  fs.writeFileSync(crash, `#!${process.execPath}\nprocess.stderr.write('2026-11-29T20:40:00Z ERR Unauthorized: Invalid tunnel secret\\n'); process.exit(1);\n`, { mode: 0o755 });
  process.env.CLOUDFLARED_PATH = crash;
  tunnel.startTunnel('tok-1');
  const st = await waitFor(() => tunnel.tunnelStatus().status === 'error' && tunnel.tunnelStatus());
  assert.equal(st.lastError, 'Unauthorized: Invalid tunnel secret');
  tunnel.stopTunnel();

  process.env.CLOUDFLARED_PATH = path.join(tmp, 'finnes-ikke');
  const oldPath = process.env.PATH;
  process.env.PATH = '';
  try {
    assert.equal(tunnel.findCloudflared(), null);
    tunnel.startTunnel('tok-2');
    assert.deepEqual([tunnel.tunnelStatus().status, tunnel.tunnelStatus().lastError], ['error', 'cloudflared finnes ikke i imaget']);
  } finally {
    process.env.PATH = oldPath;
    tunnel.stopTunnel();
  }
  assert.equal(tunnel.tunnelStatus().status, 'disabled');
});
