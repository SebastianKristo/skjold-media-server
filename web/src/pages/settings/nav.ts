// /settings navigation (Plex structure): «<brukernavn>», «Skjold Web», «<servernavn>» and «Status».
// Each setting lives on exactly one page. Keywords feed the search at the top of the sidebar.

export type GroupId = 'user' | 'web' | 'server' | 'status';

export interface SettingsPageDef {
  /** Path under /settings/ */
  path: string;
  label: string;
  group: GroupId;
  admin?: boolean;
  /** Setting labels on the page; the search jumps there with ?finn= */
  keywords?: string[];
}

export const PAGES: SettingsPageDef[] = [
  { path: 'konto', label: 'Konto', group: 'user', keywords: ['Navn', 'Profilbilde', 'Passord', 'Skjold-konto', 'Logg ut'] },
  { path: 'innlogging', label: 'Innlogging og sikkerhet', group: 'user', keywords: ['Passkeys', 'Koble til en enhet', 'Logg inn med Skjold'] },
  { path: 'enheter', label: 'Enheter', group: 'user', keywords: ['Del enheten med husstanden', 'Logg ut enhet', 'IP-adresse'] },
  { path: 'profiler', label: 'Profiler', group: 'user', keywords: ['Husstand', 'Barneprofil', 'Aldersgrense', 'PIN-kode', 'Ny profil'] },

  { path: 'web/generelt', label: 'Generelt', group: 'web', keywords: ['Tidsformat', 'Husk valgt fane', 'Versjon', 'Loggnivå'] },
  { path: 'web/avspilling', label: 'Avspilling', group: 'web', keywords: ['Kvalitet hjemme', 'Kvalitet utenfra', 'Juster automatisk på tregt nett', 'Spill av neste episode automatisk', 'Hopp over intro automatisk', 'Lydspråk', 'Vis avspillingsstatistikk'] },
  { path: 'web/undertekster', label: 'Undertekster', group: 'web', keywords: ['Vis undertekster', 'Undertekstspråk', 'Størrelse', 'Bakgrunn', 'Posisjon'] },

  { path: 'server/generelt', label: 'Generelt', group: 'server', admin: true, keywords: ['Servernavn', 'Metadataspråk', 'Versjon', 'Se etter oppdateringer'] },
  {
    path: 'server/biblioteker',
    label: 'Biblioteker',
    group: 'server',
    admin: true,
    keywords: ['Legg til bibliotek', 'Skann alle', 'Skann biblioteker automatisk', 'Skann jevnlig', 'Papirkurv', 'Tillat sletting av media', 'Fortsett å se', 'Sett-terskel', 'Forhåndsvisninger i tidslinjen', 'Intromarkører', 'Rulletekstmarkører', 'Samlinger', 'Forsiden', 'Hopp-over-markører'],
  },
  { path: 'server/fjerntilgang', label: 'Fjerntilgang', group: 'server', admin: true, keywords: ['Skjold Cloud', 'Fjerntilgang', 'Egen adresse', 'Cloudflare', 'Lokale nettverk', 'Begrens strømming utenfra'] },
  { path: 'server/brukere', label: 'Brukere og deling', group: 'server', admin: true, keywords: ['Legg til bruker', 'Administrator', 'Nytt passord', 'Brukere fra Skjold Cloud'] },
  { path: 'server/transkoding', label: 'Transkoding', group: 'server', admin: true, keywords: ['Transkoderkvalitet', 'Maskinvareakselerasjon', 'HDR-tonemapping', 'Maks samtidige transkodinger', 'Midlertidig mappe', 'Nedlasting til enheter', 'Mappe for nedlastinger'] },
  { path: 'server/nedlastere', label: 'Nedlastere', group: 'server', admin: true, keywords: ['Sonarr', 'Radarr', 'Test tilkobling', 'Kvalitetsprofil', 'Rotmappe', 'Brukere kan be om innhold', 'Godkjenn automatisk'] },
  { path: 'server/metadata', label: 'Metadata og plugins', group: 'server', admin: true, keywords: ['Motor', 'Jellyfin', 'Plugins', 'OpenSubtitles', 'TMDB', 'Undertekstfiler', 'Plugin-kilder'] },
  { path: 'server/oppgaver', label: 'Planlagte oppgaver', group: 'server', admin: true, keywords: ['Vedlikeholdsvindu', 'Sikkerhetskopier databasen', 'Optimaliser databasen', 'Fjern gammel buffer', 'Oppdater metadata', 'Analyser media'] },
  { path: 'server/avansert', label: 'Avansert', group: 'server', admin: true, keywords: ['Databasebuffer', 'Logg inn med Skjold – manuelt oppsett', 'Systeminformasjon', 'Overfør til Jellyfin'] },

  { path: 'status/dashbord', label: 'Dashbord', group: 'status', admin: true, keywords: ['Trenger oppmerksomhet', 'Aktive strømmer', 'Utgående trafikk', 'Lagring'] },
  { path: 'status/aktivitet', label: 'Aktivitet', group: 'status', admin: true, keywords: ['Spilles nå', 'Stopp avspilling', 'Bakgrunnsoppgaver'] },
  { path: 'status/historikk', label: 'Historikk', group: 'status', admin: true, keywords: ['FFmpeg-logg', 'Fullført', 'Delvis'] },
  { path: 'status/foresporsler', label: 'Forespørsler', group: 'status', admin: true, keywords: ['Godkjenn', 'Avslå', 'Ventende'] },
  { path: 'status/logger', label: 'Logger og varsler', group: 'status', admin: true, keywords: ['Serverlogg', 'Varsler', 'Feil', 'Advarsler'] },
];

export const pageFor = (path: string) => PAGES.find((p) => p.path === path);

export function searchPages(q: string, isAdmin: boolean): { page: SettingsPageDef; match: string | null }[] {
  const n = q.trim().toLowerCase();
  if (!n) return [];
  const out: { page: SettingsPageDef; match: string | null }[] = [];
  for (const p of PAGES) {
    if (p.admin && !isAdmin) continue;
    const inTitle = p.label.toLowerCase().includes(n);
    const kw = p.keywords?.find((k) => k.toLowerCase().includes(n)) ?? null;
    if (inTitle || kw) out.push({ page: p, match: inTitle ? null : kw });
  }
  return out.slice(0, 10);
}

/** Old /settings/<a>/<b> paths from the previous layout. */
export const LEGACY_SETTINGS: Record<string, string> = {
  'konto/konto': 'konto',
  'konto/enheter': 'enheter',
  'web/kvalitet': 'web/avspilling',
  'web/spiller': 'web/avspilling',
  'web/feilsoking': 'web/generelt',
};

/** Old /settings?tab= links (apps, the Skjold-ID return «/settings?tab=account», banners). */
export const LEGACY_TABS: Record<string, string> = {
  account: 'konto',
  playback: 'web/avspilling',
  libraries: 'server/biblioteker',
  users: 'server/brukere',
  server: 'server/generelt',
  engine: 'server/metadata',
  plugins: 'server/metadata#plugins',
  tasks: 'status/aktivitet',
};

/** /admin/<path> → /settings/<path>[?query][#hash]. Query/hash already on the old URL are kept. */
export const LEGACY_ADMIN: Record<string, string> = {
  '': 'status/dashbord',
  dashbord: 'status/dashbord',
  aktivitet: 'status/aktivitet',
  logger: 'status/logger',
  'logger/serverlogg': 'status/logger?vis=serverlogg',
  'logger/varsler': 'status/logger',
  'logger/oppgaver': 'status/aktivitet#oppgaver',
  biblioteker: 'server/biblioteker',
  'biblioteker/biblioteker': 'server/biblioteker',
  'biblioteker/samlinger': 'server/biblioteker#samlinger',
  'biblioteker/hjem-seksjoner': 'server/biblioteker#forsiden',
  'biblioteker/undertekstfiler': 'server/metadata?vis=undertekstfiler',
  'biblioteker/innstillinger': 'server/biblioteker#skanning',
  brukere: 'server/brukere',
  foresporsler: 'status/foresporsler',
  avspilling: 'server/transkoding',
  'avspilling/historikk': 'status/historikk',
  'avspilling/hopp-over-markorer': 'server/biblioteker?vis=markorer',
  'avspilling/innstillinger': 'server/transkoding',
  nedlastinger: 'server/transkoding#nedlasting',
  'nedlastinger/forberedte-filer': 'server/transkoding?vis=nedlastinger',
  'nedlastinger/innstillinger': 'server/transkoding#nedlasting',
  server: 'server/generelt',
  'server/generelt': 'server/generelt',
  'server/nettverk': 'server/fjerntilgang#nettverk',
  'server/planlagte-oppgaver': 'server/oppgaver',
  'server/skjold-cloud': 'server/fjerntilgang',
  sikkerhet: 'innlogging',
  'sikkerhet/innlogging': 'innlogging',
  'sikkerhet/enheter': 'enheter?vis=alle',
  integrasjoner: 'server/metadata',
  'integrasjoner/plugins': 'server/metadata#plugins',
  'integrasjoner/leverandorer': 'server/metadata#kilder',
  'integrasjoner/motor': 'server/metadata',
  'integrasjoner/nedlastere': 'server/nedlastere',
};

/** Merge a target like «a/b?x=1#h» with the query/hash of the old URL. */
export function joinTarget(target: string, search: string, hash: string): string {
  const [pathAndQuery, targetHash] = target.split('#') as [string, string | undefined];
  const [path, targetQuery] = pathAndQuery.split('?') as [string, string | undefined];
  const q = new URLSearchParams(targetQuery ?? '');
  new URLSearchParams(search).forEach((v, k) => {
    if (k !== 'tab') q.set(k, v);
  });
  const qs = q.toString();
  const h = hash || (targetHash ? `#${targetHash}` : '');
  return `/settings/${path}${qs ? `?${qs}` : ''}${h}`;
}

/** Shortcuts used elsewhere in the app. */
export const SETTINGS_HREF = {
  account: '/settings/konto',
  serverGeneral: '/settings/server/generelt',
  dashboard: '/settings/status/dashbord',
  libraries: '/settings/server/biblioteker',
  providers: '/settings/server/metadata#kilder',
  downloaders: '/settings/server/nedlastere',
  profiles: '/settings/profiler',
  tasks: '/settings/status/aktivitet#oppgaver',
};
