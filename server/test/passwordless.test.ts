import { test, before } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

// Own throwaway database – must be set before db.ts is imported.
process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-pwless-'));

type Core = typeof import('../src/passwordless/core.js');
let core: Core;
let userId: string;

before(async () => {
  core = await import('../src/passwordless/core.js');
  const auth = await import('../src/auth.js');
  userId = auth.createUser('ola', 'hemmelig', false);
});

test('device codes use the unambiguous alphabet and display as XXX-XXX', () => {
  for (let i = 0; i < 200; i++) {
    const c = core.generateDeviceCode();
    assert.match(c, /^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$/);
  }
  assert.equal(core.displayCode('K7Q4MX'), 'K7Q-4MX');
  assert.equal(core.normalizeDeviceCode(' k7q-4mx '), 'K7Q4MX');
  assert.equal(core.normalizeDeviceCode('K7Q4M0'), null); // 0 not in alphabet
  assert.equal(core.normalizeDeviceCode('K7Q4'), null);
});

test('device flow: start → approve → poll returns approval exactly once', () => {
  const s = core.startDeviceLogin({ deviceName: 'Stue-TV', deviceType: 'tvos', ip: '10.0.0.2', baseUrl: 'https://skjold.example.no/' });
  assert.equal(s.displayCode, `${s.code.slice(0, 3)}-${s.code.slice(3)}`);
  assert.equal(s.qrUrl, `https://skjold.example.no/link?code=${s.code}`);
  assert.equal(s.interval, 2);
  assert.ok(Date.parse(s.expiresAt) - Date.now() > 9 * 60_000);

  assert.deepEqual(core.pollDeviceLogin(s.pollToken), { status: 'pending' });
  const info = core.lookupDeviceLogin(s.displayCode.toLowerCase());
  assert.equal(info.deviceName, 'Stue-TV');
  assert.equal(info.deviceType, 'tvos');
  assert.equal(info.ip, '10.0.0.2');

  core.approveDeviceLogin(s.code, userId);
  const first = core.pollDeviceLogin(s.pollToken);
  assert.equal(first.status, 'approved');
  assert.equal(first.status === 'approved' && first.userId, userId);
  assert.deepEqual(core.pollDeviceLogin(s.pollToken), { status: 'expired' }); // token handed out once
  assert.throws(() => core.lookupDeviceLogin(s.code), /utløpt/);
  assert.throws(() => core.approveDeviceLogin(s.code, userId), /utløpt/);
});

test('device flow: deny', () => {
  const s = core.startDeviceLogin({ deviceName: 'Mobil', deviceType: 'android', baseUrl: 'http://x' });
  core.denyDeviceLogin(s.code);
  assert.deepEqual(core.pollDeviceLogin(s.pollToken), { status: 'denied' });
  assert.throws(() => core.approveDeviceLogin(s.code, userId), /avvist/);
});

test('device flow: expiry after 10 minutes', () => {
  const t0 = Date.now();
  const s = core.startDeviceLogin({ baseUrl: 'http://x', nowMs: t0 });
  const later = t0 + core.DEVICE_CODE_TTL_MS + 1;
  assert.deepEqual(core.pollDeviceLogin(s.pollToken, later), { status: 'expired' });
  assert.throws(() => core.approveDeviceLogin(s.code, userId, later), /utløpt/);
  // approved but never collected in time → expired too
  const s2 = core.startDeviceLogin({ baseUrl: 'http://x', nowMs: t0 });
  core.approveDeviceLogin(s2.code, userId, t0 + 1000);
  assert.deepEqual(core.pollDeviceLogin(s2.pollToken, later), { status: 'expired' });
});

test('device flow: unknown poll token and limit of active codes per IP', () => {
  assert.deepEqual(core.pollDeviceLogin('nope'), { status: 'expired' });
  assert.deepEqual(core.pollDeviceLogin(undefined), { status: 'expired' });
  for (let i = 0; i < 5; i++) core.startDeviceLogin({ baseUrl: 'http://x', ip: '192.0.2.9' });
  assert.throws(() => core.startDeviceLogin({ baseUrl: 'http://x', ip: '192.0.2.9' }), /For mange/);
});

test('exchange codes are single use', () => {
  const { code } = core.createExchangeCode(userId);
  assert.ok(code.length >= 30);
  assert.deepEqual(core.consumeExchangeCode(code), { userId, via: null });
  assert.equal(core.consumeExchangeCode(code), null);
  assert.equal(core.consumeExchangeCode('garbage'), null);
  assert.equal(core.consumeExchangeCode(undefined), null);
});

test('exchange codes expire after 60 s', () => {
  const t0 = Date.now();
  const a = core.createExchangeCode(userId, null, t0);
  assert.equal(core.consumeExchangeCode(a.code, t0 + 59_000)?.userId, userId);
  const b = core.createExchangeCode(userId, null, t0);
  assert.equal(core.consumeExchangeCode(b.code, t0 + core.EXCHANGE_TTL_MS + 1), null);
  assert.equal(core.consumeExchangeCode(b.code, t0), null); // expired attempt still burns it
});

test('exchange codes carry how the user signed in (via) on to the token', async () => {
  const auth = await import('../src/auth.js');
  const { code } = core.createExchangeCode(userId, auth.VIA_SKJOLD);
  const hit = core.consumeExchangeCode(code);
  assert.deepEqual(hit, { userId, via: 'skjold' });
  const skjold = auth.userFromToken(auth.issueToken(userId, 'Mac', 'web', hit!.via));
  assert.equal(skjold?.skjoldSession, true);
  const plain = auth.userFromToken(auth.issueToken(userId, 'Mac', 'web'));
  assert.equal(plain?.skjoldSession, false);
});

test('redirect validation', () => {
  const v = (t: unknown) => core.validateRedirect(t, ['https://skjold.example.no']);
  assert.equal(v('skjold://auth'), 'skjold://auth');
  assert.equal(v('skjold://auth?x=1'), 'skjold://auth?x=1');
  assert.equal(v('SKJOLD://auth'), 'SKJOLD://auth');
  assert.equal(v('/'), '/');
  assert.equal(v('/auth/callback?next=%2Fsettings'), '/auth/callback?next=%2Fsettings');
  assert.equal(v('https://skjold.example.no/link'), 'https://skjold.example.no/link');
  assert.equal(v('//evil.example'), null);
  assert.equal(v('/\\evil.example'), null);
  assert.equal(v('https://evil.example/'), null);
  assert.equal(v('https://skjold.example.no.evil.example/'), null);
  assert.equal(v('http://skjold.example.no/'), null); // other scheme = other origin
  assert.equal(v('javascript:alert(1)'), null);
  assert.equal(v('data:text/html,hi'), null);
  assert.equal(v('skjold-evil://auth'), null);
  assert.equal(v('/ok\nSet-Cookie: x'), null);
  assert.equal(v(''), null);
  assert.equal(v(undefined), null);
  assert.equal(v(42), null);
});

test('withParams appends to paths and app URLs', () => {
  assert.equal(core.withParams('skjold://auth', { code: 'abc' }), 'skjold://auth?code=abc');
  assert.equal(core.withParams('/auth/callback?next=%2F', { code: 'a b' }), '/auth/callback?next=%2F&code=a+b');
  assert.equal(core.withParams('/x#frag', { error: 'nei' }), '/x?error=nei#frag');
});

test('request origin honours X-Forwarded-* and CF-Visitor', () => {
  const o = (headers: Record<string, string>, protocol = 'http') => core.requestOrigin({ headers, protocol } as any);
  assert.equal(o({ host: 'localhost:7979' }), 'http://localhost:7979');
  assert.equal(o({ host: 'skjold.example.no', 'x-forwarded-proto': 'https' }), 'https://skjold.example.no');
  assert.equal(o({ host: 'skjold.example.no', 'cf-visitor': '{"scheme":"https"}' }), 'https://skjold.example.no');
  assert.equal(o({ host: '127.0.0.1:7979', 'x-forwarded-host': 'Media.Example.no', 'x-forwarded-proto': 'https, http' }), 'https://media.example.no');
  assert.equal(o({ host: 'skjold.example.no:443', 'x-forwarded-proto': 'https' }), 'https://skjold.example.no');
  assert.equal(o({ host: 'evil"/><script>' }), 'http://localhost');
});

test('rate limit', () => {
  core.resetRateLimits();
  for (let i = 0; i < 3; i++) core.rateLimit('k', 3, 1000, 0);
  assert.throws(() => core.rateLimit('k', 3, 1000, 10), /For mange/);
  core.rateLimit('k', 3, 1000, 1001); // new window
});

test('Skjold-hjem redirect URI rules', async () => {
  const { redirectUriAllowed } = await import('../src/passwordless/skjoldId.js');
  const ok = (u: string) => redirectUriAllowed(u);
  assert.ok(ok('https://media.example.no/api/auth/skjold/callback'));
  assert.ok(ok('http://localhost:7979/api/auth/skjold/callback'));
  assert.ok(ok('http://192.168.1.20:7979/api/auth/skjold/callback'));
  assert.ok(ok('http://10.0.0.5/api/auth/skjold/callback'));
  assert.ok(ok('http://nas.local:7979/api/auth/skjold/callback'));
  assert.ok(ok('http://nas.lan/api/auth/skjold/callback'));
  assert.ok(ok('http://nas:7979/api/auth/skjold/callback'));
  assert.ok(!ok('http://media.example.no/api/auth/skjold/callback'));
  assert.ok(!ok('http://8.8.8.8/api/auth/skjold/callback'));
  assert.ok(!ok('https://media.example.no/cb#frag'));
  assert.ok(!ok('skjold://auth'));
});

test('Skjold-ID is enabled only with client ID and secret; secret never returned', async () => {
  const { skjoldIdFlags } = await import('../src/passwordless/skjoldId.js');
  const { updateSettings, maskedSettings, getSettings } = await import('../src/settings.js');
  assert.equal(getSettings().skjoldIdIssuer, 'https://hjem.skjold-lab.com');
  assert.equal(skjoldIdFlags().enabled, false);
  updateSettings({ skjoldIdClientId: 'skjold_abc' });
  assert.equal(skjoldIdFlags().enabled, false);
  updateSettings({ skjoldIdClientSecret: 'skh_hemmelig' });
  assert.equal(skjoldIdFlags().enabled, true);
  const m = maskedSettings();
  assert.equal(m.skjoldIdHasSecret, true);
  assert.ok(!('skjoldIdClientSecret' in m));
  assert.ok(!JSON.stringify(m).includes('skh_hemmelig'));
  updateSettings({ skjoldIdClientSecret: '••••••••' }); // masked echo leaves it unchanged
  assert.equal(getSettings().skjoldIdClientSecret, 'skh_hemmelig');
});
