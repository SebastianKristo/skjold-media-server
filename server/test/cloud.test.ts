// Skjold Cloud: pairing (setup + settings), heartbeat, unpairing, remote access (cloudflared) and B3 token exchange,
// against a mock Skjold-hjem (test/helpers/mockHjem.ts).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import https from 'node:https';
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

// Picture host over https (self-signed, trusted for this test process only).
execFileSync('openssl', ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-keyout', path.join(tmp, 'k.pem'), '-out', path.join(tmp, 'c.pem'), '-days', '1', '-subj', '/CN=127.0.0.1'], { stdio: 'ignore' });
process.env.NODE_TLS_REJECT_UNAUTHORIZED = '0';
process.removeAllListeners('warning');
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');
let pics = '';
const picHits: string[] = [];
const picServer = https.createServer({ key: fs.readFileSync(path.join(tmp, 'k.pem')), cert: fs.readFileSync(path.join(tmp, 'c.pem')) }, (rq, rs) => {
  picHits.push(rq.url ?? '');
  if (rq.url?.startsWith('/ok')) return rs.writeHead(200, { 'content-type': 'image/png' }).end(PNG);
  if (rq.url === '/big-declared.png') return rs.writeHead(200, { 'content-type': 'image/png', 'content-length': String(3 * 1024 * 1024) }).end();
  if (rq.url === '/big.png') {
    rs.writeHead(200, { 'content-type': 'image/png' }); // chunked, no Content-Length
    for (let i = 0; i < 3; i++) rs.write(Buffer.alloc(1024 * 1024));
    return rs.end();
  }
  if (rq.url === '/page.html') return rs.writeHead(200, { 'content-type': 'text/html' }).end('<h1>nei</h1>');
  if (rq.url === '/to-http') return rs.writeHead(302, { location: 'http://127.0.0.1:9/x.png' }).end();
  rs.writeHead(404).end();
});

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
  await new Promise<void>((r) => picServer.listen(0, '127.0.0.1', r));
  pics = `https://127.0.0.1:${(picServer.address() as import('node:net').AddressInfo).port}`;
  hjem = await startMockHjem();
  hjem.account = { ...hjem.account, picture: `${pics}/ok-owner.png` };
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
  const { default: avatarRoutes, AVATARS_PUBLIC } = await import('../src/routes/avatars.js');
  const PUBLIC = [/^\/api\/system\/info$/, /^\/api\/setup$/, /^\/api\/auth\/login$/, PASSWORDLESS_PUBLIC, CLOUD_PUBLIC, AVATARS_PUBLIC];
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
  await app.register(avatarRoutes);
  await app.ready();
});

after(async () => {
  pairing.cancelAllPairings();
  tunnel.stopTunnel();
  await app.close();
  await hjem.close();
  picServer.close();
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
  assert.equal(done.body.user.skjoldSession, true, 'setup with Skjold is a Skjold session (ring)');
  adminToken = done.body.token;
  assert.equal((await req('GET', '/api/me')).body.skjoldSession, true);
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
  assert.deepEqual(st.remote, { available: true, enabled: true, url: 'https://media-hjemme.skjold-lab.com', hostname: 'media-hjemme.skjold-lab.com', status: 'connected', lastError: null });
  const rec = JSON.parse(fs.readFileSync(fakeLog, 'utf8'));
  assert.deepEqual(rec.argv, ['tunnel', '--no-autoupdate', 'run']);
  assert.equal(rec.token, s.cloudTunnelToken);
  assert.ok(!rec.argv.join(' ').includes(s.cloudTunnelToken));
});

test('remote access: rename, invalid / taken names, manual remoteUrl wins, disable stops the tunnel', async () => {
  assert.equal((await req('PUT', '/api/cloud/remote', { enabled: true, name: 'Ugyldig_navn' })).status, 400);
  assert.equal((await req('PUT', '/api/cloud/remote', { enabled: true, name: 'ab' })).status, 400);
  const taken = await req('PUT', '/api/cloud/remote', { enabled: true, name: 'tatt' });
  assert.equal(taken.status, 400);
  assert.match(taken.body.error, /tatt/);
  assert.equal((await req('PUT', '/api/cloud/remote', { enabled: true, name: 'to--streker' })).status, 400);
  assert.equal((await req('PUT', '/api/cloud/remote', { enabled: true, name: '-stue' })).status, 400);
  for (const [code, text] of [[403, /Bare administratorer/], [503, /ikke satt opp i Skjold Cloud/], [400, /Cloudflare svarte 500/]] as const) {
    hjem.remotePutError = code;
    const e = await req('PUT', '/api/cloud/remote', { enabled: true });
    assert.equal(e.status, code);
    assert.match(e.body.error, text);
  }
  hjem.remotePutError = null;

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

test('pairing from settings: happy path replaces the credentials (new server at hjem) and links the admin', async () => {
  const before = settings.getSettings().cloudServerId;
  hjem.scenario = 'approve';
  hjem.pendingPolls = 1;
  const savedAccount = hjem.account;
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
  hjem.account = savedAccount;
  // re-pairing creates a new server at hjem: the old entry is retired
  assert.notEqual(st.serverId, before);
  await waitFor(() => hjem.deletes.includes(before));
  hjem.deletes.length = 0;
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

test('remote not turned on ({enabled:false, error}), hjem without D (no remote) and oidc: null degrade gracefully', async () => {
  hjem.scenario = 'approve';
  hjem.remoteOnPoll = false;
  let start = await req('POST', '/api/cloud/pair/start');
  let r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'approved');
  let st = (await req('GET', '/api/cloud/status')).body;
  assert.deepEqual(st.remote, { available: true, enabled: false, url: null, hostname: null, status: 'disabled', lastError: 'Fjerntilgang ble ikke slått på: Cloudflare-nøkkelen mangler' });
  assert.equal(settings.getSettings().remoteUrl, '', 'the old Skjold domain is gone with the old server');

  hjem.remoteOnPoll = 'absent';
  hjem.oidcNull = true;
  start = await req('POST', '/api/cloud/pair/start');
  r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'approved');
  assert.match(r.body.message, /ingen innloggingsklient/);
  st = (await req('GET', '/api/cloud/status')).body;
  assert.equal(st.paired, true);
  assert.deepEqual(st.remote, { available: false, enabled: false, url: null, hostname: null, status: 'disabled', lastError: null });
  assert.equal(settings.getSettings().skjoldIdClientId, '', 'the old auto-filled client belonged to the old server');
  assert.equal(tunnel.tunnelStatus().status, 'disabled');
  // back to a full pairing for the following tests
  hjem.remoteOnPoll = true;
  hjem.oidcNull = false;
  start = await req('POST', '/api/cloud/pair/start');
  r = await waitStatus(`/api/cloud/pair/${start.body.pairingId}`);
  assert.equal(r.body.status, 'approved');
  st = (await req('GET', '/api/cloud/status')).body;
  assert.equal(st.remote.available, true);
  assert.match(settings.getSettings().skjoldIdClientId, /^skjold_/);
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

test('skjoldSession (Skjold ring): only tokens from a Skjold sign-in, kept through exchange codes', async () => {
  const ok = await req('POST', '/api/auth/skjold/token-exchange', { id_token: hjem.sign({ sub: 'usr_sebastian' }), deviceType: 'ios' }, null);
  assert.equal(ok.status, 200, ok.raw);
  assert.equal(ok.body.user.skjoldSession, true);
  const me = await req('GET', '/api/me', undefined, ok.body.token);
  assert.equal(me.body.skjoldSession, true);
  assert.equal((await req('PATCH', '/api/me/preferences', { autoPlayNext: true }, ok.body.token)).body.skjoldSession, true);

  // browser → app («Fortsett som …») keeps the kind of session
  const code = await req('POST', '/api/auth/exchange/new', {}, ok.body.token);
  const viaCode = await req('POST', '/api/auth/exchange', { code: code.body.code, deviceType: 'ios' }, null);
  assert.equal(viaCode.status, 200, viaCode.raw);
  assert.equal(viaCode.body.user.skjoldSession, true);

  // password sign-in → no ring, also not for codes minted from it
  const pw = await req('POST', '/api/auth/login', { username: 'sebastian', password: 'hemmelig1' }, null);
  assert.equal(pw.status, 200, pw.raw);
  assert.equal(pw.body.user.skjoldSession, false);
  assert.equal((await req('GET', '/api/me', undefined, pw.body.token)).body.skjoldSession, false);
  const code2 = await req('POST', '/api/auth/exchange/new', {}, pw.body.token);
  const viaCode2 = await req('POST', '/api/auth/exchange', { code: code2.body.code }, null);
  assert.equal(viaCode2.body.user.skjoldSession, false);
  const row = db.get<{ via: string | null }>('SELECT via FROM tokens WHERE token = ?', pw.body.token);
  assert.equal(row?.via, null);
});

test('owner profile from the pairing account; member sync is skipped silently while hjem has no /members (404)', async () => {
  const me = await waitFor(async () => {
    const r = await req('GET', '/api/me');
    return r.body.avatarUrl && r.body;
  });
  assert.equal(me.displayName, 'Sebastian Kristo');
  assert.match(me.avatarUrl, /^\/api\/users\/[^/]+\/avatar\?v=/);
  hjem.members = null;
  const calls = hjem.memberCalls;
  const r = await req('POST', '/api/cloud/members/sync');
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.result.skipped, 'unsupported');
  assert.equal(r.body.error, null);
  assert.equal(hjem.memberCalls, calls + 1);
});

test('members (F): create, update, disable on removal, re-enable; avatars cached and served with ETag', async () => {
  const owner = { sub: 'usr_sebastian', name: 'Sebastian Kristo', email: 'sebastian@example.no', picture: `${pics}/ok-owner.png`, role: 'owner', added_at: '2026-11-29T10:00:00Z' };
  const kari = { sub: 'usr_kari', name: 'Kari Nordmann', email: 'kari.n@example.no', picture: `${pics}/ok-kari.png`, role: 'member', added_at: '2026-11-29T11:00:00Z' };
  const ola = { sub: 'usr_ola', name: 'Ola', email: 'ola@example.no', picture: `${pics}/big.png`, role: 'member', added_at: '2026-11-29T12:00:00Z' };
  hjem.members = [owner, kari, ola];
  let r = await req('POST', '/api/cloud/members/sync');
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.result.created.length, 2);
  assert.match(r.body.error, /2 MB/, 'a too large picture is reported, not fatal');
  const view = (await req('GET', '/api/cloud/members')).body;
  assert.ok(view.syncedAt);
  const byName = Object.fromEntries(view.members.map((m: any) => [m.sub, m]));
  assert.equal(byName.usr_sebastian.role, 'owner');
  assert.equal(byName.usr_sebastian.isAdmin, true);
  assert.equal(byName.usr_kari.username, 'kari.n');
  assert.ok(byName.usr_kari.avatarUrl);
  assert.equal(byName.usr_ola.avatarUrl, null);
  assert.equal(byName.usr_ola.active, true);

  const users = (await req('GET', '/api/users')).body;
  const k = users.find((u: any) => u.username === 'kari.n');
  assert.equal(k.source, 'skjold');
  assert.equal(k.hasPassword, false);
  assert.equal(k.displayName, 'Kari Nordmann');
  assert.equal(k.skjoldLinked, true);
  assert.equal(users.find((u: any) => u.username === 'vanlig').skjoldLinked, false);
  // the user auto-created by token exchange earlier is not shared with this server → disabled
  assert.equal(users.find((u: any) => u.username === 'kari').active, false);

  // avatar: public, JPEG 256 px, ETag / 304, not re-fetched within 24 h
  const av = await app.inject({ method: 'GET', url: k.avatarUrl });
  assert.equal(av.statusCode, 200);
  // resized to JPEG when ffmpeg is available (always in the image); without ffmpeg the original PNG is kept
  const ffmpegOk = (await import('node:child_process')).spawnSync('ffmpeg', ['-version']).status === 0;
  assert.equal(av.headers['content-type'], ffmpegOk ? 'image/jpeg' : 'image/png');
  assert.ok(av.headers.etag);
  assert.equal((await app.inject({ method: 'GET', url: k.avatarUrl, headers: { 'if-none-match': String(av.headers.etag) } })).statusCode, 304);
  const hits = picHits.filter((h) => h === '/ok-kari.png').length;
  await req('POST', '/api/cloud/members/sync');
  assert.equal(picHits.filter((h) => h === '/ok-kari.png').length, hits);

  // update name + picture URL
  hjem.members = [owner, { ...kari, name: 'Kari N.', picture: `${pics}/ok-kari2.png` }, ola];
  r = await req('POST', '/api/cloud/members/sync');
  assert.ok(r.body.result.updated.includes(k.id));
  const k2 = (await req('GET', '/api/users')).body.find((u: any) => u.id === k.id);
  assert.equal(k2.displayName, 'Kari N.');
  assert.ok(picHits.includes('/ok-kari2.png'));

  // roles follow Skjold Cloud for Skjold users; the owner who paired is never demoted
  hjem.members = [{ ...owner, role: 'member' }, { ...kari, role: 'admin', picture: null }, ola];
  await req('POST', '/api/cloud/members/sync');
  let list = (await req('GET', '/api/users')).body;
  assert.equal(list.find((u: any) => u.id === k.id).isAdmin, true);
  assert.equal(list.find((u: any) => u.id === k.id).avatarUrl, null, 'picture null → initials');
  assert.equal(list.find((u: any) => u.username === 'sebastian').isAdmin, true);
  hjem.members = [owner, { ...kari, role: 'member' }, ola];
  await req('POST', '/api/cloud/members/sync');
  list = (await req('GET', '/api/users')).body;
  assert.equal(list.find((u: any) => u.id === k.id).isAdmin, false);

  // removal → disabled (not deleted), tokens revoked, sign-in refused
  const { issueToken } = await import('../src/auth.js');
  const olaId = byName.usr_ola.userId;
  const olaToken = issueToken(olaId, 'TV', 'tvos');
  hjem.members = [owner, kari];
  r = await req('POST', '/api/cloud/members/sync');
  assert.deepEqual(r.body.result.disabled, [olaId]);
  assert.equal((await req('GET', '/api/me', undefined, olaToken)).status, 401);
  assert.ok(db.get('SELECT id FROM users WHERE id = ?', olaId), 'user is kept');
  const olaView = (await req('GET', '/api/cloud/members')).body.members.find((m: any) => m.sub === 'usr_ola');
  assert.equal(olaView.active, false);
  const denied = await req('POST', '/api/auth/skjold/token-exchange', { id_token: hjem.sign({ sub: 'usr_ola' }) }, null);
  assert.equal(denied.status, 403);
  assert.match(denied.body.error, /deaktivert/);

  // added again → re-enabled
  hjem.members = [owner, kari, ola];
  r = await req('POST', '/api/cloud/members/sync');
  assert.deepEqual(r.body.result.reactivated, [olaId]);

  // shared a moment ago: token exchange syncs members once before answering not_linked
  hjem.members = [owner, kari, ola, { sub: 'usr_per', name: 'Per', email: 'per@example.no', picture: null, role: 'member' }];
  const per = await req('POST', '/api/auth/skjold/token-exchange', { id_token: hjem.sign({ sub: 'usr_per', name: 'Per Hansen' }), deviceType: 'ios' }, null);
  assert.equal(per.status, 200, per.raw);
  assert.equal(per.body.user.username, 'per');
  await waitFor(async () => (await req('GET', '/api/users')).body.find((u: any) => u.username === 'per').displayName === 'Per Hansen');
});

test('avatars: https only, image/* only, max 2 MB; own upload (raw + multipart)', async () => {
  const { downloadPicture } = await import('../src/avatars.js');
  await assert.rejects(downloadPicture('http://127.0.0.1:9/x.png'), /https/);
  await assert.rejects(downloadPicture(`${pics}/to-http`), /https|fetch failed/);
  await assert.rejects(downloadPicture(`${pics}/big-declared.png`), /2 MB/);
  await assert.rejects(downloadPicture(`${pics}/big.png`), /2 MB/);
  await assert.rejects(downloadPicture(`${pics}/page.html`), /ikke et bilde/);
  assert.ok((await downloadPicture(`${pics}/ok.png`)).equals(PNG));

  const raw = await app.inject({ method: 'PUT', url: '/api/me/avatar', payload: PNG, headers: { authorization: `Bearer ${adminToken}`, 'content-type': 'image/png' } });
  assert.equal(raw.statusCode, 200, raw.body);
  const url1 = JSON.parse(raw.body).avatarUrl;
  assert.ok(url1);
  const boundary = 'xyzBOUNDARY';
  const multipart = Buffer.concat([
    Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="avatar"; filename="me.png"\r\nContent-Type: image/png\r\n\r\n`),
    PNG,
    Buffer.from(`\r\n--${boundary}--\r\n`),
  ]);
  const mp = await app.inject({ method: 'PUT', url: '/api/me/avatar', payload: multipart, headers: { authorization: `Bearer ${adminToken}`, 'content-type': `multipart/form-data; boundary=${boundary}` } });
  assert.equal(mp.statusCode, 200, mp.body);
  const bad = await app.inject({ method: 'PUT', url: '/api/me/avatar', payload: Buffer.from('ikke et bilde'), headers: { authorization: `Bearer ${adminToken}`, 'content-type': 'image/png' } });
  assert.equal(bad.statusCode, 415);
  const big = await app.inject({ method: 'PUT', url: '/api/me/avatar', payload: Buffer.alloc(3 * 1024 * 1024), headers: { authorization: `Bearer ${adminToken}`, 'content-type': 'image/png' } });
  assert.equal(big.statusCode, 413);
  // an uploaded avatar is not overwritten by the Skjold picture
  const n = picHits.length;
  await req('POST', '/api/cloud/members/sync');
  assert.equal(picHits.filter((h, i) => i >= n && h === '/ok-owner.png').length, 0);
  assert.equal((await req('DELETE', '/api/me/avatar')).status, 200);
  assert.equal((await req('GET', '/api/me')).body.avatarUrl, null);
});

test('unpair: A4 DELETE, then credentials, the auto-filled Skjold-ID client and the Skjold domain are cleared', async () => {
  const id = settings.getSettings().cloudServerId;
  const pid = JSON.parse(fs.readFileSync(fakeLog, 'utf8')).pid;
  const r = await req('DELETE', '/api/cloud');
  assert.equal(r.status, 200, r.raw);
  assert.equal(r.body.warning, undefined);
  assert.ok(hjem.deletes.includes(id));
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
