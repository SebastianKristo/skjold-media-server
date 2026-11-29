import { getSettings } from '../settings.js';

export type EngineMode = 'builtin' | 'jellyfin';

/** Live state of the media engine (only meaningful in jellyfin mode). */
export const engineState = {
  ready: false,
  starting: false,
  version: null as string | null,
  serverId: null as string | null,
  serverName: null as string | null,
  url: null as string | null,
  managed: false,
  error: null as string | null,
  restartRequired: false,
  startedAt: null as string | null,
  lastCheckAt: null as string | null,
};

export const engineMode = (): EngineMode => (getSettings().engineMode === 'jellyfin' ? 'jellyfin' : 'builtin');
/** True when requests should be served by the Jellyfin engine. */
export const engineActive = () => engineMode() === 'jellyfin';

/** For GET /api/system/info */
export function engineInfo() {
  return { mode: engineMode(), version: engineActive() ? engineState.version : null };
}
