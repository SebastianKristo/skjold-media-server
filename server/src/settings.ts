import { all, run } from './db.js';
import { config } from './config.js';
import { mediaDefaults, type MediaSettings } from './admin/mediaSettings.js';

// MediaSettings: library / maintenance / transcoder / network options of the admin pages (admin/mediaSettings.ts)
export interface Settings extends MediaSettings {
  serverName: string;
  tmdbApiKey: string;
  openSubtitlesApiKey: string;
  openSubtitlesUsername: string;
  openSubtitlesPassword: string;
  metadataLanguage: string;
  remoteUrl: string;
  hwAccel: 'none' | 'vaapi' | 'qsv' | 'nvenc' | 'videotoolbox';
  vaapiDevice: string;
  transcodeThreads: number;
  segmentDetection: boolean;
  subtitleLanguages: string; // comma list for subtitle search, e.g. "nor,eng"
  // Logg inn med Skjold (Skjold-ID, OIDC) – see passwordless/skjoldId.ts
  skjoldIdIssuer: string;
  skjoldIdClientId: string;
  skjoldIdClientSecret: string;
  skjoldIdAutoCreateUsers: boolean;
  skjoldIdLabel: string;
  skjoldIdScopes: string;
  // Medie-motor (see engine/) – env vars give the defaults, values saved from the admin UI win.
  engineMode: 'builtin' | 'jellyfin';
  jellyfinManaged: boolean; // true = Skjold runs Jellyfin as a child process on 127.0.0.1
  jellyfinUrl: string; // external Jellyfin
  jellyfinApiKey: string; // external Jellyfin API key
  jellyfinManagedApiKey: string; // created automatically for the managed Jellyfin
  jellyfinAdminPassword: string; // random password of the managed Jellyfin's "skjold-admin" user
  jellyfinMigratedAt: string; // when builtin libraries / watch state were moved to Jellyfin
  // Skjold Cloud (see cloud/pairing.ts) – set by pairing only, never through PATCH /api/settings
  cloudUrl: string; // Skjold-hjem base URL
  cloudServerId: string;
  cloudServerSecret: string; // never returned by any GET
  cloudAccount: CloudAccount | null;
  cloudPairedAt: string;
  cloudLastSyncAt: string;
  cloudLastError: string;
  cloudOidcClientId: string; // the skjoldIdClientId filled in by pairing (cleared again on unpair)
  cloudOrigins: string[]; // extra local origins seen while pairing (e.g. http://nas.local:7979)
  // Automatic remote access through a Skjold domain (docs/SKJOLD-CLOUD.md D) – cloud/tunnel.ts runs cloudflared
  cloudRemote: CloudRemote | null;
  cloudTunnelToken: string; // never returned by any GET
  remoteUrlManual: boolean; // the admin set remoteUrl to something other than cloudRemote.url
  // Members shared with this server in Skjold Cloud (docs/SKJOLD-CLOUD.md F) – last list from hjem
  cloudMembers: CloudMember[];
  cloudMembersSyncAt: string;
  cloudMembersError: string;
  // Sonarr / Radarr (docs/ARR.md, arr/) – API keys are write-only: GET returns only sonarrHasKey / radarrHasKey
  sonarrUrl: string;
  sonarrApiKey: string;
  sonarrQualityProfileId: number; // 0 = first profile
  sonarrRootFolder: string; // '' = first root folder
  sonarrLanguageProfileId: number; // Sonarr v3 only, 0 = first / not used (v4)
  radarrUrl: string;
  radarrApiKey: string;
  radarrQualityProfileId: number;
  radarrRootFolder: string;
  radarrMinimumAvailability: 'announced' | 'inCinemas' | 'released';
  requestsEnabled: boolean; // non-admins may request content
  requestsAutoApprove: 'admins' | 'everyone';
}

export interface CloudMember {
  sub: string;
  name: string | null;
  email: string | null;
  picture: string | null;
  role: 'owner' | 'admin' | 'member';
  addedAt: string | null;
}

export interface CloudRemote {
  enabled: boolean;
  hostname: string | null;
  url: string | null;
  tunnelId: string | null;
  /** why Skjold Cloud didn't turn remote access on ({ enabled: false, error }) */
  error?: string | null;
}

export interface CloudAccount {
  sub: string;
  email: string | null;
  name: string | null;
  picture: string | null;
}

const defaults: Settings = {
  ...mediaDefaults,
  serverName: 'Skjold',
  tmdbApiKey: config.tmdbApiKey,
  openSubtitlesApiKey: process.env.OPENSUBTITLES_API_KEY ?? '',
  openSubtitlesUsername: process.env.OPENSUBTITLES_USERNAME ?? '',
  openSubtitlesPassword: process.env.OPENSUBTITLES_PASSWORD ?? '',
  metadataLanguage: 'nb-NO',
  remoteUrl: process.env.SKJOLD_REMOTE_URL ?? '',
  hwAccel: (process.env.SKJOLD_HWACCEL as Settings['hwAccel']) || 'none',
  vaapiDevice: '/dev/dri/renderD128',
  transcodeThreads: 0,
  segmentDetection: true,
  subtitleLanguages: 'nor,eng',
  skjoldIdIssuer: process.env.SKJOLD_ID_ISSUER || 'https://hjem.skjold-lab.com',
  skjoldIdClientId: process.env.SKJOLD_ID_CLIENT_ID ?? '',
  skjoldIdClientSecret: process.env.SKJOLD_ID_CLIENT_SECRET ?? '',
  skjoldIdAutoCreateUsers: false,
  skjoldIdLabel: 'Logg inn med Skjold',
  skjoldIdScopes: 'openid profile email',
  engineMode: process.env.SKJOLD_ENGINE === 'jellyfin' ? 'jellyfin' : 'builtin',
  jellyfinManaged: !process.env.SKJOLD_JELLYFIN_URL,
  jellyfinUrl: process.env.SKJOLD_JELLYFIN_URL ?? '',
  jellyfinApiKey: process.env.SKJOLD_JELLYFIN_API_KEY ?? '',
  jellyfinManagedApiKey: '',
  jellyfinAdminPassword: '',
  jellyfinMigratedAt: '',
  cloudUrl: (process.env.SKJOLD_CLOUD_URL || 'https://hjem.skjold-lab.com').replace(/\/+$/, ''),
  cloudServerId: '',
  cloudServerSecret: '',
  cloudAccount: null,
  cloudPairedAt: '',
  cloudLastSyncAt: '',
  cloudLastError: '',
  cloudOidcClientId: '',
  cloudOrigins: [],
  cloudRemote: null,
  cloudTunnelToken: '',
  remoteUrlManual: false,
  cloudMembers: [],
  cloudMembersSyncAt: '',
  cloudMembersError: '',
  sonarrUrl: process.env.SKJOLD_SONARR_URL ?? '',
  sonarrApiKey: process.env.SKJOLD_SONARR_API_KEY ?? '',
  sonarrQualityProfileId: 0,
  sonarrRootFolder: '',
  sonarrLanguageProfileId: 0,
  radarrUrl: process.env.SKJOLD_RADARR_URL ?? '',
  radarrApiKey: process.env.SKJOLD_RADARR_API_KEY ?? '',
  radarrQualityProfileId: 0,
  radarrRootFolder: '',
  radarrMinimumAvailability: 'released',
  requestsEnabled: true,
  requestsAutoApprove: 'admins',
};

/** Written only by the server itself (Skjold Cloud pairing) – ignored in PATCH /api/settings. */
export const INTERNAL_KEYS: (keyof Settings)[] = ['cloudServerId', 'cloudServerSecret', 'cloudAccount', 'cloudPairedAt', 'cloudLastSyncAt', 'cloudLastError', 'cloudOidcClientId', 'cloudOrigins',
  'cloudRemote', 'cloudTunnelToken', 'remoteUrlManual', 'cloudMembers', 'cloudMembersSyncAt', 'cloudMembersError'];

const SECRET_KEYS: (keyof Settings)[] = ['tmdbApiKey', 'openSubtitlesApiKey', 'openSubtitlesPassword', 'skjoldIdClientSecret',
  'jellyfinApiKey', 'jellyfinManagedApiKey', 'jellyfinAdminPassword', 'cloudServerSecret', 'cloudTunnelToken',
  'sonarrApiKey', 'radarrApiKey'];
type Listener = (changed: (keyof Settings)[]) => void;
const listeners = new Set<Listener>();

/** Called after updateSettings()/resetSettings() with the keys whose value changed. */
export function onSettingsChange(fn: Listener) {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

function notify(before: Settings) {
  const after = getSettings();
  const changed = (Object.keys(after) as (keyof Settings)[]).filter((k) => JSON.stringify(before[k]) !== JSON.stringify(after[k]));
  if (!changed.length) return;
  for (const fn of listeners) {
    try {
      fn(changed);
    } catch {
      /* listeners must not break saving */
    }
  }
}
let cache: Settings | null = null;

export function getSettings(): Settings {
  if (cache) return cache;
  const s: any = { ...defaults };
  for (const row of all<{ key: string; value: string }>('SELECT key, value FROM settings')) {
    if (row.key in defaults) {
      try {
        s[row.key] = JSON.parse(row.value);
      } catch {
        /* ignore */
      }
    }
  }
  if (!s.tmdbApiKey && config.tmdbApiKey) s.tmdbApiKey = config.tmdbApiKey;
  cache = s as Settings;
  return cache;
}

export function updateSettings(patch: Partial<Settings>, opts: { internal?: boolean } = {}) {
  const before = getSettings();
  for (const [k, v] of Object.entries(patch)) {
    if (!(k in defaults) || v === undefined) continue;
    if (!opts.internal && INTERNAL_KEYS.includes(k as keyof Settings)) continue;
    if (SECRET_KEYS.includes(k as keyof Settings) && typeof v === 'string' && /^•+$/.test(v)) continue; // masked, unchanged
    run(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      k,
      JSON.stringify(v),
    );
  }
  cache = null;
  notify(before);
  return getSettings();
}

/** Delete stored values so the defaults (env) apply again. */
export function resetSettings(keys: (keyof Settings)[]) {
  const before = getSettings();
  for (const k of keys) run('DELETE FROM settings WHERE key = ?', k);
  cache = null;
  notify(before);
  return getSettings();
}

export function maskedSettings() {
  const s: any = { ...getSettings() };
  for (const k of SECRET_KEYS) if (s[k]) s[k] = '••••••••';
  // Skjold-ID client secret is never sent back, only whether one is stored.
  s.skjoldIdHasSecret = !!s.skjoldIdClientSecret;
  delete s.skjoldIdClientSecret;
  // Skjold Cloud server secret: never returned either.
  delete s.cloudServerSecret;
  delete s.cloudTunnelToken;
  // Sonarr / Radarr API keys: write-only like the Skjold-ID secret
  s.sonarrHasKey = !!getSettings().sonarrApiKey;
  s.radarrHasKey = !!getSettings().radarrApiKey;
  delete s.sonarrApiKey;
  delete s.radarrApiKey;
  return s;
}
