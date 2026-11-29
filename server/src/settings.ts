import { all, run } from './db.js';
import { config } from './config.js';

export interface Settings {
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
}

const defaults: Settings = {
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
};

const SECRET_KEYS: (keyof Settings)[] = ['tmdbApiKey', 'openSubtitlesApiKey', 'openSubtitlesPassword', 'skjoldIdClientSecret',
  'jellyfinApiKey', 'jellyfinManagedApiKey', 'jellyfinAdminPassword'];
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

export function updateSettings(patch: Partial<Settings>) {
  for (const [k, v] of Object.entries(patch)) {
    if (!(k in defaults) || v === undefined) continue;
    if (SECRET_KEYS.includes(k as keyof Settings) && typeof v === 'string' && /^•+$/.test(v)) continue; // masked, unchanged
    run(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      k,
      JSON.stringify(v),
    );
  }
  cache = null;
  return getSettings();
}

export function maskedSettings() {
  const s: any = { ...getSettings() };
  for (const k of SECRET_KEYS) if (s[k]) s[k] = '••••••••';
  // Skjold-ID client secret is never sent back, only whether one is stored.
  s.skjoldIdHasSecret = !!s.skjoldIdClientSecret;
  delete s.skjoldIdClientSecret;
  return s;
}
