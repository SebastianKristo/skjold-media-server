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
  skjoldIdIssuer: process.env.SKJOLD_ID_ISSUER ?? '',
  skjoldIdClientId: process.env.SKJOLD_ID_CLIENT_ID ?? '',
  skjoldIdClientSecret: process.env.SKJOLD_ID_CLIENT_SECRET ?? '',
  skjoldIdAutoCreateUsers: false,
  skjoldIdLabel: 'Logg inn med Skjold',
  skjoldIdScopes: 'openid profile email',
};

const SECRET_KEYS: (keyof Settings)[] = ['tmdbApiKey', 'openSubtitlesApiKey', 'openSubtitlesPassword', 'skjoldIdClientSecret'];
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
  return s;
}
