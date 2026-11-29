// Passwordless sign-in (docs/API.md «Innlogging uten passord (v2)»): code / QR, passkeys, Skjold-ID, exchange codes.
import { API_BASE, ApiError, request } from './client';
import type { AuthResponse } from './types';

const id = encodeURIComponent;

export interface DeviceStart {
  code: string;
  displayCode: string;
  qrUrl: string;
  pollToken: string;
  interval: number;
  expiresAt: string;
}
export type DevicePoll =
  | { status: 'pending' | 'denied' | 'expired' }
  | ({ status: 'approved' } & AuthResponse);
export interface DeviceInfo {
  code: string;
  displayCode: string;
  deviceName: string | null;
  deviceType: string | null;
  createdAt: string;
  expiresAt: string;
  ip: string | null;
  status: 'pending' | 'approved' | 'denied';
}
export interface Passkey {
  id: string;
  name: string;
  createdAt: string;
  lastUsedAt: string | null;
  backedUp: boolean;
  provider: string | null;
}
export type SkjoldIdLink =
  | { linked: false }
  | { linked: true; issuer: string; sub: string; email: string | null; name: string | null; picture: string | null; createdAt: string; lastLoginAt: string | null };

export interface SkjoldIdSettings {
  skjoldIdIssuer: string;
  skjoldIdClientId: string;
  /** Write-only: GET /api/settings never returns it, only `skjoldIdHasSecret`. */
  skjoldIdClientSecret: string;
  skjoldIdAutoCreateUsers: boolean;
  skjoldIdLabel: string;
  skjoldIdScopes: string;
}

/* eslint-disable @typescript-eslint/no-explicit-any */
type JSONOptions = any;

export const pwless = {
  // Code / QR
  deviceStart: (deviceName: string, deviceType: string) =>
    request<DeviceStart>('/api/auth/device/start', { method: 'POST', body: { deviceName, deviceType }, anonymous: true }),
  devicePoll: (pollToken: string) => request<DevicePoll>('/api/auth/device/poll', { query: { pollToken }, anonymous: true }),
  deviceQrUrl: (code: string) => `${API_BASE}/api/auth/device/qr.svg?code=${id(code)}`,
  deviceLookup: (code: string) => request<DeviceInfo>(`/api/auth/device/${id(code)}`),
  deviceApprove: (code: string) => request<{ ok: true }>(`/api/auth/device/${id(code)}/approve`, { method: 'POST' }),
  deviceDeny: (code: string) => request<{ ok: true }>(`/api/auth/device/${id(code)}/deny`, { method: 'POST' }),

  // Passkeys
  passkeys: () => request<Passkey[]>('/api/auth/passkeys'),
  passkeyRegisterOptions: () => request<JSONOptions>('/api/auth/passkey/register/options', { method: 'POST' }),
  passkeyRegisterVerify: (response: unknown, name: string) =>
    request<Passkey>('/api/auth/passkey/register/verify', { method: 'POST', body: { response, name } }),
  renamePasskey: (pid: string, name: string) => request<Passkey>(`/api/auth/passkeys/${id(pid)}`, { method: 'PATCH', body: { name } }),
  deletePasskey: (pid: string) => request<{ ok: true }>(`/api/auth/passkeys/${id(pid)}`, { method: 'DELETE' }),
  passkeyLoginOptions: (username?: string) =>
    request<{ challengeId: string; options: JSONOptions }>('/api/auth/passkey/login/options', { method: 'POST', body: { username }, anonymous: true }),
  passkeyLoginVerify: (challengeId: string, response: unknown, deviceName: string, deviceType: string) =>
    request<AuthResponse>('/api/auth/passkey/login/verify', { method: 'POST', body: { challengeId, response, deviceName, deviceType }, anonymous: true }),

  // Skjold-ID
  /** Authorize URL for «Logg inn med Skjold» (JSON so configuration / discovery errors can be shown inline). */
  skjoldStart: (redirect: string) =>
    request<{ url: string }>('/api/auth/skjold/start', { query: { redirect, format: 'json' }, anonymous: true }),
  skjoldLinkUrl: (redirect: string) =>
    request<{ url: string }>('/api/auth/skjold/start', { query: { link: 1, redirect, format: 'json' } }),
  skjoldLink: () => request<SkjoldIdLink>('/api/auth/skjold/link'),
  skjoldUnlink: () => request<{ ok: true }>('/api/auth/skjold/link', { method: 'DELETE' }),
  skjoldConfig: () =>
    request<{ redirectUri: string; redirectUriAllowed: boolean; defaultIssuer: string; enabled: boolean; label: string }>('/api/auth/skjold/config'),
  skjoldTest: () => request<{ ok: true; issuer: string; keys: string[] }>('/api/auth/skjold/test', { method: 'POST' }),

  // Exchange codes
  exchange: (code: string, deviceName: string, deviceType: string) =>
    request<AuthResponse>('/api/auth/exchange', { method: 'POST', body: { code, deviceName, deviceType }, anonymous: true }),
  /** Mint a one-time code with an explicit token (the browser flow for apps uses a temporary token). */
  newExchangeCode: async (token: string) => {
    const res = await fetch(`${API_BASE}/api/auth/exchange/new`, { method: 'POST', headers: { Authorization: `Bearer ${token}`, Accept: 'application/json' } });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new ApiError(res.status, data?.error ?? 'Kunne ikke fullføre innloggingen');
    return data as { code: string; expiresAt: string };
  },
  /** Revoke a temporary token (best effort). */
  revoke: (token: string) =>
    fetch(`${API_BASE}/api/auth/logout`, { method: 'POST', headers: { Authorization: `Bearer ${token}` } }).catch(() => undefined),
};

/** Same rules as the server: `skjold://…` or a same-origin path. */
export function isAllowedRedirect(target: string | null): target is string {
  if (!target || /[\u0000- \u007f\\]/.test(target)) return false;
  if (/^skjold:\/\//i.test(target)) return true;
  return target.startsWith('/') && !target.startsWith('//');
}

export function withParams(target: string, params: Record<string, string>): string {
  const [base, hash] = target.split('#', 2);
  return `${base}${base.includes('?') ? '&' : '?'}${new URLSearchParams(params)}${hash !== undefined ? `#${hash}` : ''}`;
}

export function browserDeviceName(): string {
  const ua = navigator.userAgent;
  const browser = /Edg\//.test(ua) ? 'Edge' : /Firefox\//.test(ua) ? 'Firefox' : /Chrome\//.test(ua) ? 'Chrome' : /Safari\//.test(ua) ? 'Safari' : 'Nettleser';
  const os = /iPhone|iPad/.test(ua) ? 'iOS' : /Android/.test(ua) ? 'Android' : /Mac OS X/.test(ua) ? 'macOS' : /Windows/.test(ua) ? 'Windows' : /Linux/.test(ua) ? 'Linux' : '';
  return [browser, os].filter(Boolean).join(' på ');
}

/** Norwegian message for WebAuthn errors (cancel, timeouts, already registered …). */
export function passkeyError(e: unknown): string {
  const err = e as { name?: string; code?: string; message?: string };
  if (err?.code === 'ERROR_AUTHENTICATOR_PREVIOUSLY_REGISTERED') return 'Denne passkeyen er allerede registrert.';
  if (err?.name === 'NotAllowedError' || err?.code === 'ERROR_CEREMONY_ABORTED') return 'Passkey ble avbrutt eller tidsavbrutt.';
  if (err?.name === 'SecurityError' || err?.code === 'ERROR_INVALID_DOMAIN') return 'Passkeys krever HTTPS (eller localhost).';
  if (e instanceof ApiError) return e.message;
  return err?.message || 'Passkey feilet.';
}
