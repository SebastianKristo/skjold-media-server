import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { getToken, onUnauthorized, setToken } from '../api/client';
import { api } from '../api/endpoints';
import type { AuthResponse, Preferences, Quality, SystemInfo, User } from '../api/types';
import { errorMessage } from '../utils/hooks';

type Status = 'loading' | 'unreachable' | 'setup' | 'login' | 'ready';

interface AuthCtx {
  status: Status;
  error: string | null;
  system: SystemInfo | null;
  user: User | null;
  qualities: Quality[];
  /** Store token + user from a login / setup response. */
  completeAuth: (res: AuthResponse) => void;
  logout: () => Promise<void>;
  updatePreferences: (p: Partial<Preferences>) => Promise<void>;
  /** Reload the signed-in user (after changing name, avatar or PIN in Innstillinger). */
  refreshUser: () => Promise<void>;
  retry: () => void;
}

const Ctx = createContext<AuthCtx | null>(null);

/** Fallback list if /api/qualities fails; mirrors API.md. */
export const DEFAULT_QUALITIES: Quality[] = [
  { id: 'original', label: 'Original', maxHeight: null, videoBitrate: null, audioBitrate: null },
  { id: '1080p-8', label: '1080p (8 Mbps)', maxHeight: 1080, videoBitrate: 8000, audioBitrate: 192 },
  { id: '1080p-4', label: '1080p (4 Mbps)', maxHeight: 1080, videoBitrate: 4000, audioBitrate: 160 },
  { id: '720p-3', label: '720p (3 Mbps)', maxHeight: 720, videoBitrate: 3000, audioBitrate: 128 },
  { id: '720p-1.5', label: '720p (1,5 Mbps)', maxHeight: 720, videoBitrate: 1500, audioBitrate: 128 },
  { id: '480p-1', label: '480p (1 Mbps)', maxHeight: 480, videoBitrate: 1000, audioBitrate: 96 },
  { id: '360p-0.5', label: '360p (0,5 Mbps)', maxHeight: 360, videoBitrate: 500, audioBitrate: 64 },
];

export function AuthProvider({ children }: { children: ReactNode }) {
  const [status, setStatus] = useState<Status>('loading');
  const [error, setError] = useState<string | null>(null);
  const [system, setSystem] = useState<SystemInfo | null>(null);
  const [user, setUser] = useState<User | null>(null);
  const [qualities, setQualities] = useState<Quality[]>(DEFAULT_QUALITIES);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      setStatus('loading');
      setError(null);
      try {
        const info = await api.systemInfo();
        if (cancelled) return;
        setSystem(info);
        if (info.setupRequired) {
          setStatus('setup');
          return;
        }
        if (!getToken()) {
          setStatus('login');
          return;
        }
        try {
          const me = await api.me();
          if (cancelled) return;
          setUser(me);
          setStatus('ready');
        } catch {
          if (cancelled) return;
          setToken(null);
          setStatus('login');
        }
      } catch (e) {
        if (cancelled) return;
        setError(errorMessage(e));
        setStatus('unreachable');
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [attempt]);

  // Admin pages that change what /api/system/info reports (e.g. Sonarr/Radarr) ask for a refresh
  useEffect(() => {
    const refresh = () => void api.systemInfo().then(setSystem, () => undefined);
    window.addEventListener('skjold:system-refresh', refresh);
    return () => window.removeEventListener('skjold:system-refresh', refresh);
  }, []);

  useEffect(() => {
    if (status !== 'ready') return;
    api
      .qualities()
      .then((q) => q.length && setQualities(q))
      .catch(() => undefined);
  }, [status]);

  useEffect(
    () =>
      onUnauthorized(() => {
        setToken(null);
        setUser(null);
        setStatus((s) => (s === 'ready' ? 'login' : s));
      }),
    [],
  );

  const completeAuth = useCallback((res: AuthResponse) => {
    setToken(res.token);
    setUser(res.user);
    setSystem((s) => (s ? { ...s, setupRequired: false } : s));
    setStatus('ready');
  }, []);

  const logout = useCallback(async () => {
    try {
      await api.logout();
    } catch {
      /* ignore */
    }
    setToken(null);
    setUser(null);
    setStatus('login');
  }, []);

  const updatePreferences = useCallback(async (p: Partial<Preferences>) => {
    setUser((u) => (u ? { ...u, preferences: { ...u.preferences, ...p } } : u));
    const next = await api.updatePreferences(p);
    setUser(next);
  }, []);

  const refreshUser = useCallback(async () => {
    setUser(await api.me());
  }, []);

  const value = useMemo<AuthCtx>(
    () => ({
      status,
      error,
      system,
      user,
      qualities,
      completeAuth,
      logout,
      updatePreferences,
      refreshUser,
      retry: () => setAttempt((a) => a + 1),
    }),
    [status, error, system, user, qualities, completeAuth, logout, updatePreferences, refreshUser],
  );
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useAuth(): AuthCtx {
  const c = useContext(Ctx);
  if (!c) throw new Error('useAuth outside AuthProvider');
  return c;
}

/** Only usable inside the authenticated app. */
export function useUser(): User {
  const { user } = useAuth();
  if (!user) throw new Error('No user');
  return user;
}
