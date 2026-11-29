// Admin navigation (Silo layout): OVERVÅK / ADMINISTRER / KONFIGURER. Keywords feed the ⌘K search in the sidebar.
import type { AIconName } from './ui';

export interface NavPage {
  path: string; // under /admin/
  label: string;
  description: string;
  keywords?: string[]; // setting labels on the page (search jumps there with ?finn=)
}
export interface NavGroup {
  id: string;
  label: string;
  icon: AIconName;
  path?: string; // leaf
  description?: string;
  keywords?: string[];
  children?: NavPage[];
}
export interface NavSection {
  label: string;
  groups: NavGroup[];
}

export const NAV: NavSection[] = [
  {
    label: 'Overvåk',
    groups: [
      { id: 'dashbord', label: 'Dashbord', icon: 'gauge', path: 'dashbord', description: 'Status for serveren, strømmer og trafikk.', keywords: ['Trenger oppmerksomhet', 'Aktive strømmer', 'Utgående trafikk', 'Lagring', 'Oppetid'] },
      { id: 'aktivitet', label: 'Aktivitet', icon: 'pulse', path: 'aktivitet', description: 'Det som spilles akkurat nå.', keywords: ['Spilles nå', 'Stopp avspilling', 'Transkoding'] },
      {
        id: 'logger',
        label: 'Logger',
        icon: 'log',
        children: [
          { path: 'logger/serverlogg', label: 'Serverlogg', description: 'De siste linjene fra serverloggen.', keywords: ['Loggnivå', 'Feil', 'Advarsler'] },
          { path: 'logger/varsler', label: 'Varsler', description: 'Feil og advarsler: skanninger, oppgaver, ffmpeg, Skjold Cloud og Jellyfin.', keywords: ['Feilede skanninger', 'ffmpeg-feil'] },
          { path: 'logger/oppgaver', label: 'Oppgaver', description: 'Bakgrunnsoppgaver og konverteringer for nedlasting.', keywords: ['Bakgrunnsoppgaver', 'Konverteringer'] },
        ],
      },
    ],
  },
  {
    label: 'Administrer',
    groups: [
      {
        id: 'biblioteker',
        label: 'Biblioteker',
        icon: 'library',
        children: [
          { path: 'biblioteker/biblioteker', label: 'Biblioteker', description: 'Mapper, skanning og overvåking.', keywords: ['Legg til bibliotek', 'Skann alle', 'Katalogvedlikehold', 'Umatchede elementer', 'Papirkurv'] },
          { path: 'biblioteker/samlinger', label: 'Samlinger', description: 'Filmserier og samlinger.', keywords: ['Lag samlinger automatisk'] },
          { path: 'biblioteker/hjem-seksjoner', label: 'Hjem-seksjoner', description: 'Hvilke rader som vises på forsiden, og i hvilken rekkefølge.', keywords: ['Fortsett å se', 'Neste episode', 'Nylig lagt til', 'Forsiden'] },
          { path: 'biblioteker/undertekstfiler', label: 'Undertekstfiler', description: 'Nedlastede, opplastede og redigerte undertekster.', keywords: ['Undertekster'] },
          {
            path: 'biblioteker/innstillinger',
            label: 'Innstillinger',
            description: 'Skanning, «Fortsett å se», når noe regnes som sett, og forhåndsvisninger og markører.',
            keywords: ['Skann automatisk ved endringer', 'Skann bibliotekene jevnlig', 'Tøm papirkurven automatisk', 'Tillat sletting av media', 'Uker i «Fortsett å se»', 'Maks antall i «Fortsett å se»', 'Ta med sesongpremierer', 'Sett-terskel', 'Fullføring', 'Forhåndsvisninger i tidslinjen', 'Intromarkører', 'Rulletekstmarkører', 'Markørkilde', 'Databasebuffer'],
          },
        ],
      },
      { id: 'brukere', label: 'Brukere', icon: 'users', path: 'brukere', description: 'Kontoer og husstandsprofiler på serveren.', keywords: ['Legg til bruker', 'Administrator', 'Profilbilde', 'Barneprofil', 'Aldersgrense', 'PIN-kode', 'Husstand'] },
      { id: 'foresporsler', label: 'Forespørsler', icon: 'inbox', path: 'foresporsler', description: 'Filmer og serier brukerne har bedt om – godkjenn eller avslå.', keywords: ['Godkjenn', 'Avslå', 'Ventende forespørsler'] },
      {
        id: 'avspilling',
        label: 'Avspilling',
        icon: 'play',
        children: [
          { path: 'avspilling/historikk', label: 'Historikk', description: 'Avsluttede avspillinger med metode, tid og logg.', keywords: ['FFmpeg-logg', 'Fullført', 'Delvis'] },
          { path: 'avspilling/hopp-over-markorer', label: 'Hopp-over-markører', description: 'Intro og rulletekst per serie.', keywords: ['Hopp over intro', 'Rulletekst', 'Markører'] },
          {
            path: 'avspilling/innstillinger',
            label: 'Innstillinger',
            description: 'Transkoderen: kvalitet, maskinvare, HDR og grenser.',
            keywords: ['Transkoderkvalitet', 'Midlertidig mappe', 'Strupebuffer', 'HDR-tonemapping', 'Tonemapping-algoritme', 'Slå av videotranskoding', 'Maskinvareakselerasjon', 'Maskinvarekoding', 'Maskinvareenhet', 'Tråder', 'Maks samtidige transkodinger'],
          },
        ],
      },
      {
        id: 'nedlastinger',
        label: 'Nedlastinger',
        icon: 'download',
        children: [
          { path: 'nedlastinger/forberedte-filer', label: 'Forberedte filer', description: 'Filer som er konvertert for nedlasting.', keywords: ['Nedlastingsjobber'] },
          { path: 'nedlastinger/innstillinger', label: 'Innstillinger', description: 'Konvertering for nedlasting i bakgrunnen.', keywords: ['Mappe for nedlastinger', 'Forhåndsinnstilling for bakgrunnskonvertering', 'Maks samtidige bakgrunnstranskodinger'] },
        ],
      },
    ],
  },
  {
    label: 'Konfigurer',
    groups: [
      {
        id: 'server',
        label: 'Server',
        icon: 'server',
        children: [
          { path: 'server/generelt', label: 'Generelt', description: 'Navn, språk og versjon.', keywords: ['Servernavn', 'Metadataspråk', 'Versjon', 'Oppdateringer'] },
          { path: 'server/nettverk', label: 'Nettverk', description: 'Ekstern adresse, lokale nettverk og grenser for strømming.', keywords: ['Ekstern adresse', 'Lokale nettverk', 'Begrens ekstern strømming'] },
          { path: 'server/planlagte-oppgaver', label: 'Planlagte oppgaver', description: 'Vedlikeholdsvindu, sikkerhetskopi og opprydding.', keywords: ['Vedlikeholdsvindu', 'Sikkerhetskopier databasen', 'Mappe for sikkerhetskopier', 'Optimaliser databasen', 'Fjern gammel buffer', 'Oppdater metadata', 'Analyser media'] },
          { path: 'server/skjold-cloud', label: 'Skjold Cloud', description: 'Kobling til Skjold-hjem.', keywords: ['Skjold Cloud', 'Ekstern tilgang', 'Koble til'] },
        ],
      },
      {
        id: 'sikkerhet',
        label: 'Innlogging og sikkerhet',
        icon: 'shield',
        children: [
          { path: 'sikkerhet/innlogging', label: 'Innlogging', description: 'Passord, passkeys, kode og «Logg inn med Skjold».', keywords: ['Logg inn med Skjold', 'Passkeys', 'OIDC'] },
          { path: 'sikkerhet/enheter', label: 'Enheter og økter', description: 'Alle innloggede enheter på serveren.', keywords: ['Logg ut enhet', 'IP-adresse'] },
        ],
      },
      {
        id: 'integrasjoner',
        label: 'Integrasjoner',
        icon: 'puzzle',
        children: [
          { path: 'integrasjoner/plugins', label: 'Plugins', description: 'Jellyfin-plugins: installer, oppdater og konfigurer.', keywords: ['Katalog', 'Se etter oppdateringer', 'Intro Skipper'] },
          { path: 'integrasjoner/leverandorer', label: 'Leverandører', description: 'Undertekster, markører og metadata.', keywords: ['OpenSubtitles', 'TMDB-nøkkel', 'Undertekstspråk'] },
          { path: 'integrasjoner/motor', label: 'Motor', description: 'Innebygd motor eller Jellyfin.', keywords: ['Jellyfin', 'Medie-motor'] },
          { path: 'integrasjoner/nedlastere', label: 'Nedlastere', description: 'Sonarr og Radarr: kalender, søk og nedlasting.', keywords: ['Sonarr', 'Radarr', 'Test tilkobling', 'Kvalitetsprofil', 'Rotmappe', 'Forespørsler', 'Godkjenn automatisk'] },
        ],
      },
    ],
  },
];

export interface FlatPage extends NavPage {
  group: NavGroup;
  section: string;
}

export const PAGES: FlatPage[] = NAV.flatMap((s) =>
  s.groups.flatMap((g) =>
    g.children
      ? g.children.map((c) => ({ ...c, group: g, section: s.label }))
      : [{ path: g.path!, label: g.label, description: g.description ?? '', keywords: g.keywords, group: g, section: s.label }],
  ),
);

export function pageFor(path: string): FlatPage | undefined {
  return PAGES.find((p) => p.path === path);
}

export interface SearchHit {
  page: FlatPage;
  match: string | null; // keyword that matched
}

export function searchNav(q: string): SearchHit[] {
  const n = q.trim().toLowerCase();
  if (!n) return [];
  const hits: SearchHit[] = [];
  for (const p of PAGES) {
    const inTitle = p.label.toLowerCase().includes(n) || p.group.label.toLowerCase().includes(n) || p.description.toLowerCase().includes(n);
    const kw = p.keywords?.find((k) => k.toLowerCase().includes(n)) ?? null;
    if (inTitle || kw) hits.push({ page: p, match: inTitle ? null : kw });
  }
  return hits.slice(0, 12);
}
