// Skjold Cloud (docs/API.md «Skjold Cloud»): pairing with Skjold-hjem, status, remote access and members.
import { request } from './client';
import type { AuthResponse, User } from './types';

const id = encodeURIComponent;

export interface PairStart {
  pairingId: string;
  userCode: string;
  verificationUri: string;
  verificationUriComplete: string;
  qrSvg: string;
  expiresAt: string;
  interval: number;
}

export interface CloudAccount {
  sub: string;
  email: string | null;
  name: string | null;
  picture: string | null;
}

export type PairState = 'pending' | 'approved' | 'denied' | 'expired' | 'error';
export interface PairStatus {
  status: PairState;
  message?: string;
  account?: CloudAccount;
  expiresAt: string;
  /** Setup only, delivered once. */
  token?: string;
  user?: User;
}

export type TunnelState = 'disabled' | 'connecting' | 'connected' | 'error';
export interface CloudRemote {
  available: boolean;
  enabled: boolean;
  url: string | null;
  hostname: string | null;
  status: TunnelState;
  lastError: string | null;
}

export interface CloudStatus {
  paired: boolean;
  account: CloudAccount | null;
  serverId: string | null;
  pairedAt: string | null;
  lastSyncAt: string | null;
  lastError: string | null;
  cloudUrl: string;
  remote: CloudRemote;
}

export interface CloudMember {
  sub: string;
  name: string | null;
  email: string | null;
  role: 'owner' | 'admin' | 'member';
  addedAt: string | null;
  userId: string | null;
  username: string | null;
  avatarUrl: string | null;
  isAdmin: boolean;
  active: boolean;
}
export interface CloudMembers {
  syncedAt: string | null;
  error: string | null;
  members: CloudMember[];
}

export const cloud = {
  // admin
  pairStart: () => request<PairStart>('/api/cloud/pair/start', { method: 'POST' }),
  pairStatus: (pid: string) => request<PairStatus>(`/api/cloud/pair/${id(pid)}`),
  pairCancel: (pid: string) => request<{ ok: true }>(`/api/cloud/pair/${id(pid)}`, { method: 'DELETE' }),
  status: () => request<CloudStatus>('/api/cloud/status'),
  sync: () => request<CloudStatus>('/api/cloud/sync', { method: 'POST' }),
  unpair: () => request<{ ok: true; warning?: string }>('/api/cloud', { method: 'DELETE' }),
  setRemote: (enabled: boolean, name?: string) => request<CloudStatus>('/api/cloud/remote', { method: 'PUT', body: { enabled, ...(name ? { name } : {}) } }),
  members: () => request<CloudMembers>('/api/cloud/members'),
  syncMembers: () => request<CloudMembers>('/api/cloud/members/sync', { method: 'POST' }),

  // first-run setup (no token)
  setupStart: (serverName?: string) => request<PairStart>('/api/setup/cloud/start', { method: 'POST', body: { serverName }, anonymous: true }),
  setupStatus: (pid: string) => request<PairStatus>(`/api/setup/cloud/${id(pid)}`, { anonymous: true }),
  setupCancel: (pid: string) => request<{ ok: true }>(`/api/setup/cloud/${id(pid)}`, { method: 'DELETE', anonymous: true }),
};

export const authFromStatus = (s: PairStatus): AuthResponse | null => (s.token && s.user ? { token: s.token, user: s.user } : null);
