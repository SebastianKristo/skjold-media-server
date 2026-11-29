import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { api } from '../api/endpoints';
import type { Library } from '../api/types';
import { useInterval } from '../utils/hooks';

interface ShellData {
  libraries: Library[] | null;
  reloadLibraries: () => void;
  /** Queued / processing offline downloads of the current user. */
  activeDownloads: number;
  refreshDownloads: () => void;
}

const Ctx = createContext<ShellData>({
  libraries: null,
  reloadLibraries: () => undefined,
  activeDownloads: 0,
  refreshDownloads: () => undefined,
});

/** Data shared by the sidebar and pages (libraries list, download badge). */
export function ShellDataProvider({ children }: { children: ReactNode }) {
  const [libraries, setLibraries] = useState<Library[] | null>(null);
  const [activeDownloads, setActive] = useState(0);

  const reloadLibraries = useCallback(() => {
    api
      .libraries()
      .then((libs) => setLibraries(libs))
      .catch(() => setLibraries((l) => l ?? []));
  }, []);

  const refreshDownloads = useCallback(() => {
    api
      .downloads()
      .then((jobs) => setActive(jobs.filter((j) => j.status === 'queued' || j.status === 'processing').length))
      .catch(() => undefined);
  }, []);

  useEffect(() => {
    reloadLibraries();
    refreshDownloads();
    const onFocus = () => {
      reloadLibraries();
      refreshDownloads();
    };
    window.addEventListener('focus', onFocus);
    return () => window.removeEventListener('focus', onFocus);
  }, [reloadLibraries, refreshDownloads]);

  useInterval(refreshDownloads, activeDownloads > 0 ? 5000 : 30000);

  const value = useMemo(
    () => ({ libraries, reloadLibraries, activeDownloads, refreshDownloads }),
    [libraries, reloadLibraries, activeDownloads, refreshDownloads],
  );
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useShellData(): ShellData {
  return useContext(Ctx);
}

export function libraryHref(lib: Pick<Library, 'id'>, tab?: string): string {
  return `/library/${encodeURIComponent(lib.id)}${tab ? `?tab=${tab}` : ''}`;
}
