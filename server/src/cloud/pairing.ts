// Skjold Cloud: pair this server with Skjold-hjem (docs/SKJOLD-CLOUD.md A + C) – device-authorization style.
// The server shows a QR + user code; the owner approves in the Skjold app or on hjem.skjold-lab.com/koble, and the server
// receives its server credentials and an OIDC client («Logg inn med Skjold») automatically. Heartbeat (A4) keeps hjem's
// copy of name, version, addresses and redirect URIs up to date.
import crypto from 'node:crypto';
import os from 'node:os';
import QRCode from 'qrcode';
import { get, run } from '../db.js';
import { NO_PASSWORD, VIA_SKJOLD, createUser, issueToken, selfUser, type UserRow } from '../auth.js';
import { config } from '../config.js';
import { getSettings, onSettingsChange, resetSettings, updateSettings, type CloudAccount, type CloudRemote, type Settings } from '../settings.js';
import { HttpError, now } from '../util/misc.js';
import { CALLBACK_PATH, assertJson, redirectUriAllowed, uniqueUsername } from '../passwordless/skjoldId.js';
import { startTunnel, stopTunnel, tunnelStatus } from './tunnel.js';

export const INVALID_LINK_MESSAGE = 'Koblingen er ugyldig – koble til på nytt';
const HEARTBEAT_EVERY_MS = 6 * 3600_000;

/** Tunables (tests shorten them). */
export const cloudTiming = {
  slowDownMs: 5_000,
  minIntervalMs: 1_000,
  maxNetworkErrors: 5,
  startupDelayMs: 10_000,
  changeDebounceMs: 1_500,
  keepFinishedMs: 15 * 60_000,
};

const cloudBase = () => (getSettings().cloudUrl?.trim() || 'https://hjem.skjold-lab.com').replace(/\/+$/, '');

export function cloudPaired() {
  const s = getSettings();
  return !!(s.cloudServerId && s.cloudServerSecret);
}

// ───────────────────────────── Talking to Skjold-hjem

class CloudNetworkError extends HttpError {}

interface HjemResponse {
  status: number;
  data: any;
}

export async function hjem(method: string, path: string, body?: unknown, basic?: { id: string; secret: string }): Promise<HjemResponse> {
  const base = cloudBase();
  const url = `${base}${path}`;
  const headers: Record<string, string> = { accept: 'application/json', 'user-agent': `SkjoldMedia/${config.version}` };
  if (body !== undefined) headers['content-type'] = 'application/json';
  if (basic) headers.authorization = `Basic ${Buffer.from(`${basic.id}:${basic.secret}`).toString('base64')}`;
  let res: Response;
  try {
    res = await fetch(url, { method, headers, body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(15_000) });
  } catch (e) {
    const err = e as { message?: string; cause?: { code?: string; message?: string } };
    throw new CloudNetworkError(502, `Fikk ikke kontakt med Skjold Cloud (${base}): ${err?.cause?.code ?? err?.cause?.message ?? err?.message ?? 'ukjent feil'}`);
  }
  if (res.status === 204) return { status: 204, data: null };
  // Cloudflare Access in front of hjem answers with an HTML login page until /api/cloud/ is bypassed.
  assertJson(res, url, '/api/cloud/');
  return { status: res.status, data: await res.json().catch(() => null) };
}

function hjemError(r: HjemResponse, what: string) {
  const d = r.data ?? {};
  if (r.status === 429) return new HttpError(429, 'For mange forsøk hos Skjold Cloud – vent litt og prøv igjen');
  const detail = typeof d.error_description === 'string' ? d.error_description : typeof d.message === 'string' ? d.message : typeof d.error === 'string' ? d.error : '';
  return new HttpError(502, `${what}: Skjold Cloud svarte HTTP ${r.status}${detail ? ` (${detail})` : ''}`);
}

// ───────────────────────────── What we tell hjem about ourselves (A1 / A4 body)

const PRIVATE_V4 = /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)/;

/** LAN addresses `http://<ip>:<port>`. `SKJOLD_LOCAL_URLS` (comma list) overrides detection (e.g. inside Docker). */
export function localUrls(): string[] {
  const env = process.env.SKJOLD_LOCAL_URLS?.trim();
  if (env) return env.split(',').map((u) => u.trim().replace(/\/+$/, '')).filter((u) => /^https?:\/\/[^/]+$/i.test(u));
  const out: string[] = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const a of list ?? []) {
      if (a.internal || a.family !== 'IPv4' || !PRIVATE_V4.test(a.address)) continue;
      out.push(`http://${a.address}:${config.port}`);
    }
  }
  return out;
}

function remoteBase(): string | null {
  const r = getSettings().remoteUrl?.trim().replace(/\/+$/, '');
  return r && /^https?:\/\/[^\s]+$/i.test(r) ? r : null;
}

export function serverBody() {
  const s = getSettings();
  const remote = remoteBase();
  const local = [...new Set([...localUrls(), ...(Array.isArray(s.cloudOrigins) ? s.cloudOrigins : [])])].filter((u) => u !== remote);
  const redirectUris = [remote, ...local].filter((u): u is string => !!u).map((u) => `${u}${CALLBACK_PATH}`).filter(redirectUriAllowed);
  return {
    kind: 'skjold-media',
    name: s.serverName?.trim() || 'Skjold',
    version: config.version,
    port: config.port,
    urls: { remote, local },
    redirect_uris: [...new Set(redirectUris)],
  };
}

// ───────────────────────────── Pairing sessions (in memory, ≤ 10 min)

export type PairingState = 'pending' | 'approved' | 'denied' | 'expired' | 'error';

interface Pairing {
  id: string;
  mode: 'admin' | 'setup';
  userId: string | null;
  serverName: string | null;
  deviceCode: string;
  userCode: string;
  verificationUri: string;
  verificationUriComplete: string;
  expiresAt: number;
  intervalMs: number;
  status: PairingState;
  message?: string;
  account?: CloudAccount;
  auth?: { token: string; user: ReturnType<typeof selfUser> };
  delivered: boolean;
  netErrors: number;
  timer?: ReturnType<typeof setTimeout>;
}

const pairings = new Map<string, Pairing>();

const clip = (v: unknown, max = 200) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : null);
const httpUrl = (v: unknown) => {
  const s = clip(v, 2048);
  return s && /^https?:\/\//i.test(s) ? s : null;
};

export interface PairStart {
  pairingId: string;
  userCode: string;
  verificationUri: string;
  verificationUriComplete: string;
  qrSvg: string;
  expiresAt: string;
  interval: number;
}

export async function startPairing(opts: { mode: 'admin' | 'setup'; userId?: string | null; origin?: string | null; serverName?: unknown }): Promise<PairStart> {
  const serverName = clip(opts.serverName, 80);
  // Remember the address the owner is using (e.g. http://nas.local:7979) so its callback is registered too.
  const origin = opts.origin?.replace(/\/+$/, '');
  if (origin && origin !== remoteBase() && redirectUriAllowed(`${origin}${CALLBACK_PATH}`)) {
    const s = getSettings();
    const list = Array.isArray(s.cloudOrigins) ? s.cloudOrigins : [];
    if (!list.includes(origin)) updateSettings({ cloudOrigins: [...list, origin].slice(-5) }, { internal: true });
  }
  const s = getSettings();
  const body = { ...serverBody(), ...(serverName ? { name: serverName } : {}), server_id: s.cloudServerId || null };
  const r = await hjem('POST', '/api/cloud/pair/start', body);
  if (r.status !== 200) throw hjemError(r, 'Kunne ikke starte koblingen');
  const d = r.data ?? {};
  const deviceCode = clip(d.device_code, 4096);
  const userCode = clip(d.user_code, 32);
  const verificationUri = httpUrl(d.verification_uri);
  if (!deviceCode || !userCode || !verificationUri) throw new HttpError(502, 'Skjold Cloud svarte med en ufullstendig kobling (mangler kode eller adresse)');
  const verificationUriComplete = httpUrl(d.verification_uri_complete) ?? `${verificationUri}${verificationUri.includes('?') ? '&' : '?'}kode=${encodeURIComponent(userCode)}`;
  const expiresIn = Number.isFinite(d.expires_in) && d.expires_in > 0 ? Math.min(d.expires_in, 3600) : 600;
  const interval = Number.isFinite(d.interval) && d.interval >= 0 ? d.interval : 5;

  // A few codes may be open at once (several tabs); the oldest goes when there are too many, the rest when one is approved.
  const open = [...pairings.values()].filter((x) => x.mode === opts.mode && x.status === 'pending');
  for (const x of open.slice(0, Math.max(0, open.length - 4))) finish(x, 'expired', 'Erstattet av en ny kode');
  const p: Pairing = {
    id: crypto.randomBytes(32).toString('base64url'),
    mode: opts.mode,
    userId: opts.userId ?? null,
    serverName,
    deviceCode,
    userCode,
    verificationUri,
    verificationUriComplete,
    expiresAt: Date.now() + expiresIn * 1000,
    intervalMs: interval * 1000,
    status: 'pending',
    delivered: false,
    netErrors: 0,
  };
  pairings.set(p.id, p);
  prune();
  schedule(p);
  const qrSvg = await QRCode.toString(verificationUriComplete, { type: 'svg', margin: 1, errorCorrectionLevel: 'M', color: { dark: '#000000', light: '#ffffff' } });
  return { pairingId: p.id, userCode, verificationUri, verificationUriComplete, qrSvg, expiresAt: new Date(p.expiresAt).toISOString(), interval };
}

function prune() {
  const nowMs = Date.now();
  for (const [id, p] of pairings) if (p.status !== 'pending' && p.expiresAt + cloudTiming.keepFinishedMs < nowMs) pairings.delete(id);
  if (pairings.size > 50) for (const [id, p] of pairings) if (p.status !== 'pending' && pairings.size > 50) pairings.delete(id);
}

function schedule(p: Pairing) {
  if (p.timer) clearTimeout(p.timer);
  p.timer = setTimeout(() => void pollOnce(p), Math.max(cloudTiming.minIntervalMs, p.intervalMs));
}

function finish(p: Pairing, status: PairingState, message?: string) {
  if (p.timer) clearTimeout(p.timer);
  p.timer = undefined;
  p.status = status;
  if (message) p.message = message;
}

async function pollOnce(p: Pairing) {
  p.timer = undefined;
  if (p.status !== 'pending') return;
  if (Date.now() >= p.expiresAt) return finish(p, 'expired', 'Koden er utløpt');
  let r: HjemResponse;
  try {
    r = await hjem('POST', '/api/cloud/pair/poll', { device_code: p.deviceCode });
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    // Network blips are retried; a non-JSON answer (Cloudflare Access) won't fix itself.
    if (e instanceof CloudNetworkError && ++p.netErrors < cloudTiming.maxNetworkErrors) return schedule(p);
    return finish(p, 'error', msg);
  }
  if (p.status !== 'pending') return; // cancelled while waiting
  p.netErrors = 0;
  if (r.status === 200) {
    try {
      await complete(p, r.data);
    } catch (e) {
      finish(p, 'error', e instanceof Error ? e.message : String(e));
    }
    return;
  }
  const err = r.data?.error;
  if (err === 'authorization_pending') return schedule(p);
  if (err === 'slow_down') {
    p.intervalMs += cloudTiming.slowDownMs;
    return schedule(p);
  }
  if (err === 'expired_token') return finish(p, 'expired', 'Koden er utløpt');
  if (err === 'access_denied') return finish(p, 'denied', 'Koblingen ble avvist');
  if (r.status === 429) {
    p.intervalMs += cloudTiming.slowDownMs;
    return schedule(p);
  }
  return finish(p, 'error', hjemError(r, 'Koblingen feilet').message);
}

/** A3 200: store credentials, fill in Skjold-ID, link (or in setup mode: create) the admin. */
async function complete(p: Pairing, d: any) {
  const serverId = clip(d?.server_id, 200);
  const serverSecret = clip(d?.server_secret, 1000);
  // oidc is null when hjem got no usable redirect_uris – pairing still works, «Logg inn med Skjold» doesn't.
  const issuer = httpUrl(d?.oidc?.issuer);
  const clientId = clip(d?.oidc?.client_id, 500);
  const clientSecret = clip(d?.oidc?.client_secret, 1000);
  const hasOidc = !!(issuer && clientId && clientSecret);
  const sub = clip(d?.account?.sub, 500);
  if (!serverId || !serverSecret || !sub || (d?.oidc && !hasOidc)) throw new HttpError(502, 'Skjold Cloud svarte med ufullstendig koblingsinformasjon');
  const picture = httpUrl(d.account.picture);
  const account: CloudAccount = {
    sub,
    email: clip(d.account.email, 320),
    name: clip(d.account.name, 200),
    picture: picture && /^https:\/\//i.test(picture) ? picture : null,
  };

  let userId = p.userId;
  if (p.mode === 'setup') {
    if (get('SELECT id FROM users LIMIT 1')) throw new HttpError(409, 'Serveren er allerede satt opp');
    const username = uniqueUsername({ email: account.email, name: account.name });
    userId = createUser(username, crypto.randomBytes(32).toString('base64url'), true);
    // No password until the owner chooses one (password sign-in is off for this account until then).
    run("UPDATE users SET password_hash = ?, source = 'skjold' WHERE id = ?", NO_PASSWORD, userId);
  }

  // Re-pairing always creates a new server at hjem – replace everything and retire the old entry (best effort).
  const old = getSettings();
  const oldServer = old.cloudServerId && old.cloudServerId !== serverId ? { id: old.cloudServerId, secret: old.cloudServerSecret } : null;

  const patch: Partial<Settings> = {
    cloudServerId: serverId,
    cloudServerSecret: serverSecret,
    cloudAccount: account,
    cloudPairedAt: now(),
    cloudLastSyncAt: now(),
    cloudLastError: '',
    cloudOidcClientId: clientId ?? '',
    // a new server has no tunnel until hjem says so
    cloudRemote: null,
    cloudTunnelToken: '',
  };
  // the old server's Skjold domain goes away with it (applyRemote below sets the new one)
  if (old.cloudRemote?.url && old.remoteUrl === old.cloudRemote.url && !old.remoteUrlManual) patch.remoteUrl = '';
  if (hasOidc) Object.assign(patch, { skjoldIdIssuer: issuer!, skjoldIdClientId: clientId!, skjoldIdClientSecret: clientSecret! });
  else if (old.cloudOidcClientId && old.skjoldIdClientId === old.cloudOidcClientId) Object.assign(patch, { skjoldIdClientId: '', skjoldIdClientSecret: '' });
  if (p.mode === 'setup' && p.serverName) patch.serverName = p.serverName;
  updateSettings(patch, { internal: true });
  if (d.remote && typeof d.remote === 'object') applyRemote(d.remote);
  else syncTunnel();
  if (oldServer) void hjem('DELETE', `/api/cloud/servers/${encodeURIComponent(oldServer.id)}`, undefined, oldServer).catch(() => undefined);
  if (!hasOidc) p.message = 'Koblet til, men Skjold Cloud laget ingen innloggingsklient (ingen gyldige adresser) – velg et passord under Konto';

  const linkIssuer = issuer ?? (getSettings().skjoldIdIssuer?.trim() || cloudBase()).replace(/\/+$/, '');
  if (userId && !linkUser(userId, linkIssuer, account)) p.message = 'Skjold-kontoen er allerede koblet til en annen bruker på denne serveren – den koblingen beholdes';
  p.account = account;
  // The owner's own name + picture, and everyone else the owner shared the server with (F).
  const members = await import('./members.js');
  if (userId) members.applyAccountProfile(userId, account);
  void members.syncMembers();
  if (p.mode === 'setup' && userId) {
    const row = get<UserRow>('SELECT * FROM users WHERE id = ?', userId)!;
    p.auth = { token: issueToken(userId, 'Oppsett', 'web', VIA_SKJOLD), user: selfUser(row, true) };
  }
  finish(p, 'approved');
  for (const x of pairings.values()) if (x !== p && x.mode === p.mode && x.status === 'pending') finish(x, 'expired', 'En annen kode ble godkjent');
}

/** Link `userId` to the Skjold account (issuer + sub). false when the account already belongs to another user. */
function linkUser(userId: string, issuer: string, a: CloudAccount): boolean {
  const existing = get<{ user_id: string }>('SELECT user_id FROM skjold_id_links WHERE issuer = ? AND sub = ?', issuer, a.sub);
  if (existing && existing.user_id !== userId) return false;
  run('DELETE FROM skjold_id_links WHERE user_id = ? AND issuer = ?', userId, issuer);
  run(
    'INSERT INTO skjold_id_links (issuer, sub, user_id, email, name, picture, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    issuer,
    a.sub,
    userId,
    a.email,
    a.name,
    a.picture,
    now(),
  );
  return true;
}

/** Status for the web. Setup pairings hand out the new admin's token exactly once. */
export function pairingStatus(id: string, mode: 'admin' | 'setup') {
  const p = pairings.get(id);
  if (!p || p.mode !== mode) throw new HttpError(404, 'Koblingen finnes ikke eller er utløpt');
  if (p.status === 'pending' && Date.now() >= p.expiresAt) finish(p, 'expired', 'Koden er utløpt');
  const out: Record<string, unknown> = { status: p.status, expiresAt: new Date(p.expiresAt).toISOString() };
  if (p.message) out.message = p.message;
  if (p.account) out.account = p.account;
  if (p.auth && !p.delivered) {
    p.delivered = true;
    out.token = p.auth.token;
    out.user = p.auth.user;
  }
  return out;
}

export function cancelPairing(id: string, mode: 'admin' | 'setup') {
  const p = pairings.get(id);
  if (p && p.mode === mode && p.status === 'pending') finish(p, 'expired', 'Avbrutt');
  return { ok: true };
}

/** Stop every running pairing (tests / shutdown). */
export function cancelAllPairings() {
  for (const p of pairings.values()) if (p.status === 'pending') finish(p, 'expired', 'Avbrutt');
}

/** Test helper: current poll interval of a pairing. */
export function _pairingInterval(id: string) {
  return pairings.get(id)?.intervalMs;
}

// ───────────────────────────── Status, heartbeat (A4) and unpairing

export function cloudStatus() {
  const s = getSettings();
  return {
    paired: cloudPaired(),
    account: s.cloudAccount ?? null,
    serverId: s.cloudServerId || null,
    pairedAt: s.cloudPairedAt || null,
    lastSyncAt: s.cloudLastSyncAt || null,
    lastError: s.cloudLastError || null,
    cloudUrl: cloudBase(),
    remote: remoteStatus(),
  };
}

let syncing: Promise<ReturnType<typeof cloudStatus>> | null = null;

/** A4 PUT – tells hjem our name, version, addresses and redirect URIs. Never throws for hjem errors (stored in lastError). */
export function heartbeat() {
  if (!cloudPaired()) throw new HttpError(400, 'Serveren er ikke koblet til Skjold Cloud');
  syncing ??= (async () => {
    const s = getSettings();
    try {
      const r = await hjem('PUT', `/api/cloud/servers/${encodeURIComponent(s.cloudServerId)}`, serverBody(), { id: s.cloudServerId, secret: s.cloudServerSecret });
      if (r.status === 401 || r.status === 403) updateSettings({ cloudLastError: INVALID_LINK_MESSAGE }, { internal: true });
      else if (r.status === 404) updateSettings({ cloudLastError: 'Serveren finnes ikke lenger i Skjold Cloud – koble til på nytt' }, { internal: true });
      else if (r.status >= 200 && r.status < 300) {
        updateSettings({ cloudLastSyncAt: now(), cloudLastError: '' }, { internal: true });
        await (await import('./members.js')).syncMembers();
      }
      else updateSettings({ cloudLastError: hjemError(r, 'Synkronisering feilet').message }, { internal: true });
    } catch (e) {
      updateSettings({ cloudLastError: e instanceof Error ? e.message : String(e) }, { internal: true });
    } finally {
      syncing = null;
    }
    return cloudStatus();
  })();
  return syncing;
}

const CLOUD_KEYS: (keyof Settings)[] = ['cloudServerId', 'cloudServerSecret', 'cloudAccount', 'cloudPairedAt', 'cloudLastSyncAt', 'cloudLastError', 'cloudOidcClientId', 'cloudOrigins',
  'cloudRemote', 'cloudTunnelToken', 'remoteUrlManual', 'cloudMembers', 'cloudMembersSyncAt', 'cloudMembersError'];

/** A4 DELETE, then forget the credentials and the Skjold-ID client that pairing filled in. */
export async function unpair() {
  const s = getSettings();
  let warning: string | undefined;
  if (cloudPaired()) {
    try {
      const r = await hjem('DELETE', `/api/cloud/servers/${encodeURIComponent(s.cloudServerId)}`, undefined, { id: s.cloudServerId, secret: s.cloudServerSecret });
      if (!(r.status >= 200 && r.status < 300) && r.status !== 401 && r.status !== 404) warning = hjemError(r, 'Skjold Cloud fjernet ikke serveren').message;
    } catch (e) {
      warning = `${e instanceof Error ? e.message : String(e)} – fjern tjenesten i Skjold-hjem manuelt`;
    }
  }
  stopTunnel();
  const keys = [...CLOUD_KEYS];
  // remoteUrl that pairing set automatically goes away with the Skjold domain
  if (s.cloudRemote?.url && s.remoteUrl === s.cloudRemote.url && !s.remoteUrlManual) keys.push('remoteUrl');
  if (s.cloudOidcClientId && s.skjoldIdClientId === s.cloudOidcClientId) keys.push('skjoldIdIssuer', 'skjoldIdClientId', 'skjoldIdClientSecret');
  resetSettings(keys);
  return { ok: true, ...(warning ? { warning } : {}) };
}

/** Heartbeat ~10 s after start, every 6 h and when the external address / name changes. */
export function startCloudSync(log: { warn: (o: unknown, msg?: string) => void }) {
  const beat = () => {
    if (!cloudPaired()) return;
    heartbeat()
      .then((st) => st.lastError && log.warn({ cloud: st.lastError }, 'Skjold Cloud heartbeat'))
      .catch((e) => log.warn({ err: e }, 'Skjold Cloud heartbeat failed'));
  };
  syncTunnel();
  setTimeout(beat, cloudTiming.startupDelayMs).unref();
  setInterval(beat, HEARTBEAT_EVERY_MS).unref();
  let debounce: ReturnType<typeof setTimeout> | undefined;
  onSettingsChange((changed) => {
    if (!changed.includes('remoteUrl') && !changed.includes('serverName')) return;
    if (debounce) clearTimeout(debounce);
    debounce = setTimeout(beat, cloudTiming.changeDebounceMs);
    debounce.unref();
  });
}

// ───────────────────────────── Remote access through a Skjold domain (D3)

export const REMOTE_UNAVAILABLE = 'Fjerntilgang er ikke tilgjengelig ennå i Skjold Cloud';
const REMOTE_NAME = /^[a-z0-9](?:[a-z0-9-]{1,28})[a-z0-9]$/;
/** Same rules as Skjold-hjem: 3–30 of a–z 0–9 -, no hyphen first/last, no "--". */
export const validRemoteName = (n: string) => REMOTE_NAME.test(n) && !n.includes('--');
let applyingRemote = false;

/** Store a `remote` object from hjem (A3 poll / remote PUT), set remoteUrl and start or stop cloudflared. */
export function applyRemote(raw: any) {
  const s = getSettings();
  const prev = s.cloudRemote;
  const url = httpUrl(raw?.url);
  const remote: CloudRemote = {
    enabled: raw?.enabled === true,
    hostname: clip(raw?.hostname, 253),
    url: url && /^https:\/\//i.test(url) ? url.replace(/\/+$/, '') : null,
    tunnelId: clip(raw?.tunnel_id, 200),
    error: raw?.enabled === true ? null : clip(raw?.error ?? raw?.message, 300),
  };
  // A new token only comes when the tunnel was (re)created – otherwise keep the one we have for the same tunnel.
  const token = clip(raw?.tunnel_token, 8192) ?? (prev?.tunnelId && prev.tunnelId === remote.tunnelId ? s.cloudTunnelToken : '');
  const patch: Partial<Settings> = { cloudRemote: remote, cloudTunnelToken: token };
  const autoUrl = !s.remoteUrlManual || !s.remoteUrl?.trim() || s.remoteUrl === prev?.url;
  if (remote.enabled && remote.url && autoUrl) {
    patch.remoteUrl = remote.url;
    patch.remoteUrlManual = false;
  } else if (!remote.enabled && prev?.url && s.remoteUrl === prev.url && !s.remoteUrlManual) {
    patch.remoteUrl = '';
  }
  applyingRemote = true;
  try {
    updateSettings(patch, { internal: true });
  } finally {
    applyingRemote = false;
  }
  syncTunnel();
  return remoteStatus();
}

/** Start cloudflared when paired + remote on + token, stop it otherwise. */
export function syncTunnel() {
  const s = getSettings();
  if (cloudPaired() && s.cloudRemote?.enabled && s.cloudTunnelToken) startTunnel(s.cloudTunnelToken);
  else stopTunnel();
}

export function remoteStatus() {
  const r = getSettings().cloudRemote;
  const t = tunnelStatus();
  const enabled = !!r?.enabled;
  return {
    /** false until Skjold Cloud has given this server a remote object (D not built on hjem yet) */
    available: !!r,
    enabled,
    url: r?.url ?? null,
    hostname: r?.hostname ?? null,
    status: enabled ? t.status : 'disabled',
    lastError: enabled ? t.lastError : r?.error ? `Fjerntilgang ble ikke slått på: ${r.error}` : null,
  };
}

/** PUT /api/cloud/remote → hjem PUT /api/cloud/servers/{id}/remote { enabled, name? }. */
export async function setRemote(body: { enabled?: unknown; name?: unknown }) {
  if (!cloudPaired()) throw new HttpError(400, 'Serveren er ikke koblet til Skjold Cloud');
  if (typeof body?.enabled !== 'boolean') throw new HttpError(400, 'enabled må være true eller false');
  let name: string | undefined;
  if (body.name !== undefined && body.name !== null && body.name !== '') {
    name = String(body.name).trim().toLowerCase();
    if (!validRemoteName(name)) throw new HttpError(400, 'Navnet kan bare ha a–z, 0–9 og bindestrek (3–30 tegn, ikke bindestrek først/sist eller to på rad)');
  }
  const s = getSettings();
  const r = await hjem('PUT', `/api/cloud/servers/${encodeURIComponent(s.cloudServerId)}/remote`, { enabled: body.enabled, ...(name ? { name } : {}) }, {
    id: s.cloudServerId,
    secret: s.cloudServerSecret,
  });
  if (r.status === 401) {
    updateSettings({ cloudLastError: INVALID_LINK_MESSAGE }, { internal: true });
    throw new HttpError(409, INVALID_LINK_MESSAGE);
  }
  if (r.status < 200 || r.status >= 300) {
    const d = r.data ?? {};
    const detail = [d.message, d.error_description, d.error].find((v) => typeof v === 'string' && v) as string | undefined;
    if (r.status === 403) throw new HttpError(403, 'Bare administratorer kan slå på fjerntilgang');
    if (r.status === 503) throw new HttpError(503, 'Fjerntilgang er ikke satt opp i Skjold Cloud ennå');
    if (r.status === 409) throw new HttpError(409, detail && detail !== 'conflict' ? detail : 'Adressen er allerede tatt – velg et annet navn');
    if (r.status === 400 || r.status === 422) throw new HttpError(400, detail && detail !== 'remote_failed' ? detail : 'Skjold Cloud kunne ikke slå på fjerntilgang');
    if (r.status === 404 || r.status === 405 || r.status === 501) throw new HttpError(501, REMOTE_UNAVAILABLE);
    throw hjemError(r, 'Kunne ikke endre fjerntilgang');
  }
  return applyRemote(r.data?.remote && typeof r.data.remote === 'object' ? r.data.remote : r.data);
}

// The admin typing their own «Ekstern adresse» wins over the Skjold domain (remoteUrlManual); clearing it hands it back.
onSettingsChange((changed) => {
  if (applyingRemote || !changed.includes('remoteUrl')) return;
  const s = getSettings();
  const auto = s.cloudRemote?.enabled ? s.cloudRemote.url : null;
  const manual = !!s.remoteUrl?.trim() && s.remoteUrl.replace(/\/+$/, '') !== auto;
  if (manual !== s.remoteUrlManual) updateSettings({ remoteUrlManual: manual }, { internal: true });
  if (!s.remoteUrl?.trim() && auto) {
    applyingRemote = true;
    try {
      updateSettings({ remoteUrl: auto }, { internal: true });
    } finally {
      applyingRemote = false;
    }
  }
});
