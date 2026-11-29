// cloudflared as a child process for automatic remote access through a Skjold domain (docs/SKJOLD-CLOUD.md D3).
// The tunnel token is passed in the environment (TUNNEL_TOKEN), never on the command line (it would show in `ps`).
import { spawn, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

export type TunnelState = 'disabled' | 'connecting' | 'connected' | 'error';

export const NO_BINARY_MESSAGE = 'cloudflared finnes ikke i imaget';

/** Tunables (tests shorten them). */
export const tunnelTiming = { initialBackoffMs: 2_000, maxBackoffMs: 5 * 60_000, stopGraceMs: 5_000 };

const state: {
  status: TunnelState;
  lastError: string | null;
  token: string | null;
  child: ChildProcess | null;
  backoffMs: number;
  restartTimer: ReturnType<typeof setTimeout> | null;
  connectedAt: string | null;
} = { status: 'disabled', lastError: null, token: null, child: null, backoffMs: 0, restartTimer: null, connectedAt: null };

const executable = (p: string) => {
  try {
    fs.accessSync(p, fs.constants.X_OK);
    return fs.statSync(p).isFile();
  } catch {
    return false;
  }
};

/** CLOUDFLARED_PATH, then `cloudflared` on PATH, then /usr/local/bin/cloudflared. */
export function findCloudflared(): string | null {
  const env = process.env.CLOUDFLARED_PATH?.trim();
  if (env && executable(env)) return env;
  for (const dir of (process.env.PATH ?? '').split(path.delimiter).filter(Boolean)) {
    const p = path.join(dir, process.platform === 'win32' ? 'cloudflared.exe' : 'cloudflared');
    if (executable(p)) return p;
  }
  return executable('/usr/local/bin/cloudflared') ? '/usr/local/bin/cloudflared' : null;
}

/** Strip cloudflared's timestamp/level prefix: "2026-11-29T20:40:00Z ERR msg" → "msg". */
const cleanLine = (line: string) => line.replace(/^\S+Z\s+(INF|WRN|ERR|DBG)\s+/, '').trim().slice(0, 300);

function launch() {
  state.restartTimer = null;
  if (!state.token) return;
  const bin = findCloudflared();
  if (!bin) {
    state.status = 'error';
    state.lastError = NO_BINARY_MESSAGE;
    return;
  }
  state.status = 'connecting';
  let child: ChildProcess;
  try {
    child = spawn(bin, ['tunnel', '--no-autoupdate', 'run'], {
      env: { ...process.env, TUNNEL_TOKEN: state.token },
      stdio: ['ignore', 'pipe', 'pipe'],
    });
  } catch (e) {
    state.status = 'error';
    state.lastError = `Kunne ikke starte cloudflared: ${(e as Error).message}`;
    return scheduleRestart();
  }
  state.child = child;
  let buf = '';
  const onData = (chunk: Buffer) => {
    buf += chunk.toString('utf8');
    let i: number;
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i);
      buf = buf.slice(i + 1);
      if (/Registered tunnel connection/i.test(line)) {
        state.status = 'connected';
        state.connectedAt = new Date().toISOString();
        state.lastError = null;
        state.backoffMs = 0;
      } else if (/\bERR\b|error|failed/i.test(line)) {
        state.lastError = cleanLine(line);
      }
    }
  };
  child.stderr?.on('data', onData);
  child.stdout?.on('data', onData);
  child.on('error', (e) => {
    state.lastError = `cloudflared: ${e.message}`;
  });
  // 'close' (not 'exit'): fires after stdout/stderr are drained, so the last error line is already read.
  child.on('close', (code, signal) => {
    if (state.child !== child) return; // replaced / stopped
    state.child = null;
    if (!state.token) return;
    state.status = 'error';
    state.lastError ??= `cloudflared avsluttet (${signal ?? `kode ${code}`})`;
    scheduleRestart();
  });
}

function scheduleRestart() {
  state.backoffMs = state.backoffMs ? Math.min(state.backoffMs * 2, tunnelTiming.maxBackoffMs) : tunnelTiming.initialBackoffMs;
  state.restartTimer = setTimeout(launch, state.backoffMs);
  state.restartTimer.unref();
}

/** Run the tunnel with `token` (no-op if already running with the same token). */
export function startTunnel(token: string) {
  if (state.token === token && (state.child || state.restartTimer)) return tunnelStatus();
  stopTunnel();
  state.token = token;
  state.backoffMs = 0;
  state.lastError = null;
  launch();
  return tunnelStatus();
}

export function stopTunnel() {
  state.token = null;
  if (state.restartTimer) clearTimeout(state.restartTimer);
  state.restartTimer = null;
  const child = state.child;
  state.child = null;
  if (child && child.exitCode === null) {
    child.kill('SIGTERM');
    setTimeout(() => child.exitCode === null && child.kill('SIGKILL'), tunnelTiming.stopGraceMs).unref();
  }
  state.status = 'disabled';
  state.lastError = null;
  state.connectedAt = null;
}

export function tunnelStatus() {
  return { status: state.status, lastError: state.lastError, connectedAt: state.connectedAt, pid: state.child?.pid ?? null };
}

// Never leave an orphaned cloudflared behind.
process.once('exit', () => {
  if (state.child && state.child.exitCode === null) state.child.kill('SIGTERM');
});
