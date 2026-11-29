/**
 * The bundled ("managed") Jellyfin: Skjold runs it as a child process bound to 127.0.0.1 only, restarts it when it
 * crashes and stops it on shutdown. First start automates the startup wizard and creates an API key.
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, type ChildProcess } from 'node:child_process';
import { config } from '../../config.js';
import { getSettings, updateSettings } from '../../settings.js';
import { jf, authHeader } from './client.js';
import { sleep } from '../../util/misc.js';

export const MANAGED_PORT = Number(process.env.SKJOLD_JELLYFIN_PORT || 8096);
export const MANAGED_URL = `http://127.0.0.1:${MANAGED_PORT}`;
export const MANAGED_BIN = process.env.SKJOLD_JELLYFIN_BIN || '/jellyfin/jellyfin';
export const MANAGED_DIR = path.join(config.dataDir, 'jellyfin');
const ADMIN_USER = 'skjold-admin';
const JEMALLOC = '/usr/lib/jellyfin/libjemalloc.so.2';

function ffmpegPath(): string | null {
  if (process.env.SKJOLD_JELLYFIN_FFMPEG) return process.env.SKJOLD_JELLYFIN_FFMPEG;
  for (const p of ['/usr/lib/jellyfin-ffmpeg/ffmpeg', config.ffmpeg]) if (path.isAbsolute(p) && fs.existsSync(p)) return p;
  return null;
}

/** Bind to localhost only, no UPnP, no remote access. Written before the first start. */
function writeNetworkConfig(configDir: string) {
  const file = path.join(configDir, 'network.xml');
  if (fs.existsSync(file)) {
    // Keep Jellyfin's file but make sure it still only listens on localhost.
    const xml = fs.readFileSync(file, 'utf8');
    if (/<string>127\.0\.0\.1<\/string>/.test(xml) && xml.includes(`<InternalHttpPort>${MANAGED_PORT}<`)) return;
  }
  fs.writeFileSync(
    file,
    `<?xml version="1.0" encoding="utf-8"?>
<NetworkConfiguration xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
  <BaseUrl />
  <EnableHttps>false</EnableHttps>
  <InternalHttpPort>${MANAGED_PORT}</InternalHttpPort>
  <PublicHttpPort>${MANAGED_PORT}</PublicHttpPort>
  <AutoDiscovery>false</AutoDiscovery>
  <EnableUPnP>false</EnableUPnP>
  <EnableRemoteAccess>false</EnableRemoteAccess>
  <LocalNetworkAddresses>
    <string>127.0.0.1</string>
  </LocalNetworkAddresses>
  <IgnoreVirtualInterfaces>true</IgnoreVirtualInterfaces>
</NetworkConfiguration>
`,
  );
}

class ManagedJellyfin {
  proc: ChildProcess | null = null;
  private stopping = false;
  private wanted = false;
  private failures = 0;
  private startedAt = 0;
  log: string[] = [];
  lastExit: string | null = null;

  get running() {
    return !!this.proc && this.proc.exitCode === null;
  }
  get pid() {
    return this.proc?.pid ?? null;
  }

  private push(line: string) {
    for (const l of line.split(/\r?\n/)) if (l.trim()) this.log.push(l);
    if (this.log.length > 300) this.log.splice(0, this.log.length - 300);
  }

  start() {
    this.wanted = true;
    if (this.running) return;
    if (!fs.existsSync(MANAGED_BIN)) throw new Error(`Fant ikke Jellyfin på ${MANAGED_BIN} (sett SKJOLD_JELLYFIN_BIN eller bruk Docker-imaget)`);
    const dirs = Object.fromEntries(['data', 'config', 'cache', 'log'].map((d) => [d, path.join(MANAGED_DIR, d)]));
    for (const d of Object.values(dirs)) fs.mkdirSync(d, { recursive: true });
    writeNetworkConfig(dirs.config!);
    const args = ['--datadir', dirs.data!, '--configdir', dirs.config!, '--cachedir', dirs.cache!, '--logdir', dirs.log!, '--nowebclient'];
    const ff = ffmpegPath();
    if (ff) args.push('--ffmpeg', ff);
    this.stopping = false;
    this.startedAt = Date.now();
    this.push(`[skjold] starter ${MANAGED_BIN} ${args.join(' ')}`);
    const proc = spawn(MANAGED_BIN, args, {
      stdio: ['ignore', 'pipe', 'pipe'],
      env: {
        ...process.env,
        JELLYFIN_PublishedServerUrl: '',
        // The jellyfin/jellyfin image preloads jemalloc; the Skjold image clears it for Node and gives it back to Jellyfin here.
        ...(fs.existsSync(JEMALLOC) && !process.env.LD_PRELOAD ? { LD_PRELOAD: JEMALLOC } : {}),
      },
    });
    this.proc = proc;
    proc.stdout?.on('data', (b: Buffer) => this.push(b.toString()));
    proc.stderr?.on('data', (b: Buffer) => this.push(b.toString()));
    proc.on('error', (e) => this.push(`[skjold] ${e.message}`));
    proc.on('exit', (code, signal) => {
      this.lastExit = `kode ${code ?? '-'}${signal ? ` (${signal})` : ''}`;
      this.push(`[skjold] Jellyfin avsluttet: ${this.lastExit}`);
      if (this.proc === proc) this.proc = null;
      if (this.stopping || !this.wanted) return;
      // Crash: restart with backoff (reset after 5 min of healthy uptime)
      if (Date.now() - this.startedAt > 5 * 60_000) this.failures = 0;
      const delay = Math.min(60_000, 2_000 * 2 ** this.failures++);
      this.push(`[skjold] starter Jellyfin på nytt om ${Math.round(delay / 1000)} s`);
      setTimeout(() => {
        if (this.wanted && !this.running) {
          try {
            this.start();
          } catch (e: any) {
            this.push(`[skjold] ${e.message}`);
          }
        }
      }, delay).unref();
    });
  }

  async stop(timeoutMs = 20_000) {
    this.wanted = false;
    const proc = this.proc;
    if (!proc || proc.exitCode !== null) return;
    this.stopping = true;
    const exited = new Promise<void>((r) => proc.once('exit', () => r()));
    proc.kill('SIGTERM');
    const t = setTimeout(() => proc.kill('SIGKILL'), timeoutMs);
    await exited;
    clearTimeout(t);
  }

  async restart() {
    await this.stop();
    this.failures = 0;
    this.start();
  }
}

export const managed = new ManagedJellyfin();

/** Wait until Jellyfin answers /System/Info/Public. */
export async function waitForJellyfin(url: string, timeoutMs = 180_000): Promise<{ Version: string; Id: string; StartupWizardCompleted: boolean }> {
  const until = Date.now() + timeoutMs;
  let last: unknown;
  while (Date.now() < until) {
    try {
      // While Jellyfin migrates / starts it serves a 503 "Jellyfin Startup" page – wait for the real API.
      const res = await fetch(`${url}/System/Info/Public`, { signal: AbortSignal.timeout(3000) });
      if (res.ok && (res.headers.get('content-type') ?? '').includes('json')) {
        const info = (await res.json()) as any;
        if (info?.Id && info?.Version) {
          // The startup wizard endpoints answer a little after /System/Info/Public
          if (!info.StartupWizardCompleted) {
            const probe = await fetch(`${url}/Startup/Configuration`, { signal: AbortSignal.timeout(3000) }).catch(() => null);
            if (!probe || probe.status === 503) {
              last = 'startup';
              await sleep(1000);
              continue;
            }
          }
          return info;
        }
      }
      last = res.status;
    } catch (e) {
      last = e;
    }
    await sleep(1000);
  }
  throw new Error(`Jellyfin svarte ikke innen ${Math.round(timeoutMs / 1000)} s (${String((last as any)?.message ?? last)})`);
}

async function login(url: string, password: string): Promise<string> {
  const res = await fetch(`${url}/Users/AuthenticateByName`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: authHeader(null, 'skjold-bootstrap') },
    body: JSON.stringify({ Username: ADMIN_USER, Pw: password }),
  });
  if (!res.ok) throw new Error(`Kunne ikke logge inn som ${ADMIN_USER} i Jellyfin (${res.status})`);
  return ((await res.json()) as any).AccessToken;
}

/**
 * Run the Jellyfin startup wizard (first start) and make sure we have an API key.
 * Returns the API key for the managed instance.
 */
export async function bootstrapManaged(url: string): Promise<string> {
  const info = await waitForJellyfin(url);
  const s = getSettings();
  let password = s.jellyfinAdminPassword;
  if (!info.StartupWizardCompleted) {
    password = crypto.randomBytes(18).toString('base64url');
    const o = { url, anonymous: true } as const;
    await jf('POST', '/Startup/Configuration', { ...o, body: { UICulture: 'nb-NO', MetadataCountryCode: 'NO', PreferredMetadataLanguage: 'nb' } });
    await jf('GET', '/Startup/User', o); // makes sure the initial user exists
    await jf('POST', '/Startup/User', { ...o, body: { Name: ADMIN_USER, Password: password } });
    await jf('POST', '/Startup/RemoteAccess', { ...o, body: { EnableRemoteAccess: false, EnableAutomaticPortMapping: false } });
    await jf('POST', '/Startup/Complete', o);
    updateSettings({ jellyfinAdminPassword: password, jellyfinManagedApiKey: '' });
  }
  const existing = getSettings().jellyfinManagedApiKey;
  if (existing) {
    // Still valid?
    const res = await fetch(`${url}/System/Info`, { headers: { Authorization: authHeader(existing) } }).catch(() => null);
    if (res?.ok) return existing;
  }
  if (!password) throw new Error('Jellyfin er allerede satt opp, men Skjold mangler admin-passordet. Legg inn en API-nøkkel under Motor (ekstern) eller slett jellyfin-mappen i dataområdet.');
  const token = await login(url, password);
  await jf('POST', '/Auth/Keys', { url, token, query: { app: 'Skjold' } });
  const keys = await jf<{ Items: { AccessToken: string; AppName: string; DateCreated: string }[] }>('GET', '/Auth/Keys', { url, token });
  const key = keys.Items.filter((k) => k.AppName === 'Skjold').sort((a, b) => b.DateCreated.localeCompare(a.DateCreated))[0]?.AccessToken;
  if (!key) throw new Error('Klarte ikke å opprette API-nøkkel i Jellyfin');
  updateSettings({ jellyfinManagedApiKey: key });
  // Turn off things a headless engine doesn't need
  try {
    const conf = await jf<any>('GET', '/System/Configuration', { url, token: key });
    conf.EnableMetrics = false;
    conf.QuickConnectAvailable = false;
    conf.IsStartupWizardCompleted = true;
    conf.PreferredMetadataLanguage = 'nb';
    conf.MetadataCountryCode = 'NO';
    conf.UICulture = 'nb-NO';
    await jf('POST', '/System/Configuration', { url, token: key, body: conf });
  } catch {
    /* best effort */
  }
  return key;
}
