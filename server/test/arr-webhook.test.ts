// Sonarr/Radarr → Skjold webhook (src/arr/webhook.ts): Skjold registers itself in a mock Sonarr that, like the real one,
// sends a «Test» event to the URL before saving; a Rename event then refreshes the library once (debounced).
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import type { FastifyInstance } from 'fastify';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-arrhook-'));

let app: FastifyInstance;
let mock: http.Server;
let base = '';
const notifications: Record<string, any>[] = [];
const testEvents: string[] = [];
const refreshed: string[][] = [];
let reachable = true;
let webhook: typeof import('../src/arr/webhook.js');

const readBody = (req: http.IncomingMessage) =>
  new Promise<any>((resolve) => {
    let b = '';
    req.on('data', (c) => (b += c));
    req.on('end', () => resolve(b ? JSON.parse(b) : null));
  });

before(async () => {
  // Mock Sonarr: notification CRUD; POST/PUT test the webhook URL first (400 when it cannot be reached)
  mock = http.createServer(async (req, res) => {
    const send = (code: number, body: unknown) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
    };
    if (req.headers['x-api-key'] !== 'nokkel') return send(401, {});
    const url = req.url ?? '';
    if (req.method === 'GET' && url === '/api/v3/notification') return send(200, notifications);
    if ((req.method === 'POST' && url === '/api/v3/notification') || (req.method === 'PUT' && url.startsWith('/api/v3/notification/'))) {
      const body = await readBody(req);
      const target = body.fields.find((f: any) => f.name === 'url').value as string;
      const ok = reachable && target.startsWith(base)
        ? await fetch(target, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ eventType: 'Test' }) }).then((r) => r.ok).catch(() => false)
        : false;
      if (!ok) return send(400, [{ propertyName: 'Url', errorMessage: 'Unable to send test message' }]);
      testEvents.push(target);
      if (req.method === 'POST') {
        const n = { ...body, id: notifications.length + 1 };
        notifications.push(n);
        return send(201, n);
      }
      const i = notifications.findIndex((n) => String(n.id) === url.split('/').pop());
      notifications[i] = { ...body, id: notifications[i]!.id };
      return send(202, notifications[i]);
    }
    if (req.method === 'DELETE' && url.startsWith('/api/v3/notification/')) {
      const i = notifications.findIndex((n) => String(n.id) === url.split('/').pop());
      if (i >= 0) notifications.splice(i, 1);
      return send(200, {});
    }
    send(404, {});
  });
  await new Promise<void>((r) => mock.listen(0, '127.0.0.1', r));

  const { HttpError } = await import('../src/util/misc.js');
  const { updateSettings } = await import('../src/settings.js');
  const queue = await import('../src/arr/queue.js');
  queue.arrHooks.refreshLibrary = async (kinds) => {
    refreshed.push(kinds);
  };
  webhook = await import('../src/arr/webhook.js');
  webhook.webhookTiming.debounceMs = 50;

  const Fastify = (await import('fastify')).default;
  app = Fastify();
  app.decorateRequest('user', null as any);
  app.setErrorHandler((err: any, _r, reply) => {
    reply.code(err instanceof HttpError ? err.statusCode : (err.statusCode ?? 500)).send({ error: err.message });
  });
  webhook.registerArrWebhook(app);
  await app.listen({ port: 0, host: '127.0.0.1' });
  base = `http://127.0.0.1:${(app.server.address() as AddressInfo).port}`;
  // An unreachable address first: Skjold must fall through to the next candidate
  process.env.SKJOLD_LOCAL_URLS = `http://127.0.0.1:1,${base}`;
  updateSettings({ sonarrUrl: `http://127.0.0.1:${(mock.address() as AddressInfo).port}`, sonarrApiKey: 'nokkel' } as any, { internal: true });
});

after(async () => {
  await app?.close();
  mock?.close();
});

test('webhook: Skjold registers itself in Sonarr (tested address wins) and keeps one connection', async () => {
  const st = await webhook.ensureWebhook('sonarr');
  assert.equal(st.ok, true, st.error ?? '');
  assert.equal(notifications.length, 1);
  const n = notifications[0]!;
  assert.equal(n.name, 'Skjold Media');
  assert.equal(n.implementation, 'Webhook');
  assert.equal(n.onRename, true);
  assert.equal(n.onDownload, true);
  assert.equal(n.onGrab, false);
  assert.ok(String(n.fields[0].value).startsWith(`${base}/api/arr/webhook/sonarr/`));
  assert.ok(!String(st.url).includes(String(n.fields[0].value).split('/').pop()), 'the secret is not shown in the status');
  // Running again keeps the same single connection
  await webhook.ensureWebhook('sonarr');
  assert.equal(notifications.length, 1);
});

test('webhook: Rename events refresh the library once; wrong secret is 404; Test does nothing', async () => {
  const url = String(notifications[0]!.fields[0].value);
  refreshed.length = 0;
  for (let i = 0; i < 5; i++) {
    const r = await fetch(url, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ eventType: 'Rename', series: { title: 'Vinterhavn' } }) });
    assert.equal(r.status, 200);
  }
  const wrong = await fetch(url.replace(/[^/]+$/, 'feil'), { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"eventType":"Rename"}' });
  assert.equal(wrong.status, 404);
  await new Promise((r) => setTimeout(r, 150));
  assert.deepEqual(refreshed, [['sonarr']]);
  await fetch(url, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"eventType":"Test"}' });
  await new Promise((r) => setTimeout(r, 120));
  assert.equal(refreshed.length, 1);
  assert.equal(webhook.webhookStatus('sonarr').lastEvent?.type, 'Test');
});

test('webhook: Sonarr cannot reach Skjold → clear status, no connection saved', async () => {
  notifications.length = 0;
  reachable = false;
  const st = await webhook.ensureWebhook('sonarr');
  reachable = true;
  assert.equal(st.ok, false);
  assert.match(String(st.error), /Lokal adresse/);
  assert.equal(notifications.length, 0);
});
