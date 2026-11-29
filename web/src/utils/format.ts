import type { ItemSummary, MediaSource, SubtitleTrack, AudioTrack } from '../api/types';

/** 3725.4 → "1:02:05", 65 → "1:05" */
export function formatClock(sec: number | null | undefined): string {
  if (sec == null || !isFinite(sec) || sec < 0) sec = 0;
  const s = Math.floor(sec);
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const ss = String(s % 60).padStart(2, '0');
  return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${ss}` : `${m}:${ss}`;
}

/** Precise timestamp for editors: 83.5 → "01:23.500" (or "1:01:23.500"). */
export function formatPrecise(sec: number): string {
  if (!isFinite(sec) || sec < 0) sec = 0;
  const ms = Math.round(sec * 1000);
  const h = Math.floor(ms / 3600000);
  const m = Math.floor((ms % 3600000) / 60000);
  const s = Math.floor((ms % 60000) / 1000);
  const rest = ms % 1000;
  const core = `${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}.${String(rest).padStart(3, '0')}`;
  return h > 0 ? `${h}:${core}` : core;
}

/** mm:ss for segment editing: 83 → "01:23" */
export function formatMmSs(sec: number): string {
  if (!isFinite(sec) || sec < 0) sec = 0;
  const total = Math.round(sec);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  const mm = String(h > 0 ? m : Math.floor(total / 60)).padStart(2, '0');
  return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}` : `${mm}:${String(s).padStart(2, '0')}`;
}

/**
 * Parse "h:mm:ss(.ms)", "mm:ss(.ms)", "ss(.ms)" (comma or dot decimals) → seconds. Returns null if invalid.
 */
export function parseTime(input: string): number | null {
  const t = input.trim().replace(',', '.');
  if (!t) return null;
  const parts = t.split(':');
  if (parts.length > 3) return null;
  let total = 0;
  for (const p of parts) {
    if (!/^\d+(\.\d+)?$/.test(p)) return null;
    total = total * 60 + parseFloat(p);
  }
  return total;
}

/** Runtime in seconds → "1 t 52 min" */
export function formatRuntime(sec: number | null | undefined): string | null {
  if (!sec || sec <= 0) return null;
  const min = Math.round(sec / 60);
  const h = Math.floor(min / 60);
  const m = min % 60;
  if (h === 0) return `${m} min`;
  return m ? `${h} t ${m} min` : `${h} t`;
}

/** Minutes remaining for "Fortsett" labels */
export function formatRemaining(item: ItemSummary): string | null {
  if (!item.runtime || !item.userData.position) return null;
  const left = Math.max(0, item.runtime - item.userData.position);
  const min = Math.max(1, Math.round(left / 60));
  return min >= 60 ? `${Math.floor(min / 60)} t ${min % 60} min igjen` : `${min} min igjen`;
}

export function formatBytes(bytes: number | null | undefined): string {
  if (bytes == null || !isFinite(bytes)) return '–';
  const units = ['B', 'kB', 'MB', 'GB', 'TB'];
  let v = bytes;
  let i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return `${v.toLocaleString('nb-NO', { maximumFractionDigits: v < 10 && i > 0 ? 1 : 0 })} ${units[i]}`;
}

export function formatDate(iso: string | null | undefined, opts?: Intl.DateTimeFormatOptions): string | null {
  if (!iso) return null;
  const d = new Date(iso);
  if (isNaN(d.getTime())) return null;
  return d.toLocaleDateString('nb-NO', opts ?? { day: 'numeric', month: 'long', year: 'numeric' });
}

export function formatRelative(iso: string | null | undefined): string | null {
  if (!iso) return null;
  const d = new Date(iso).getTime();
  if (isNaN(d)) return null;
  const diff = (Date.now() - d) / 1000;
  const rtf = new Intl.RelativeTimeFormat('nb-NO', { numeric: 'auto' });
  if (Math.abs(diff) < 60) return 'akkurat nå';
  if (Math.abs(diff) < 3600) return rtf.format(-Math.round(diff / 60), 'minute');
  if (Math.abs(diff) < 86400) return rtf.format(-Math.round(diff / 3600), 'hour');
  return rtf.format(-Math.round(diff / 86400), 'day');
}

export function formatRating(r: number | null | undefined): string | null {
  if (r == null || r <= 0) return null;
  return r.toLocaleString('nb-NO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
}

/** 7.3 → "★ 7,3" (null without a rating) */
export function starRating(r: number | null | undefined): string | null {
  const v = formatRating(r);
  return v ? `★ ${v}` : null;
}

/** Crew grouped for «Regi» / «Manus» / «Skapt av» (both engines send Norwegian roles; English kept for old servers). */
export function crewGroups<T extends { role: string }>(crew: T[]): { directors: T[]; writers: T[]; creators: T[] } {
  return {
    directors: crew.filter((c) => /direct|regi/i.test(c.role)),
    writers: crew.filter((c) => /writ|screenplay|manus|novel|roman|story|historie/i.test(c.role)),
    creators: crew.filter((c) => /creator|skaper/i.test(c.role)),
  };
}

/** Role under a portrait: «Tuco (gjest)» for an episode's guest stars. */
export function creditRole(c: { role: string; guest?: boolean }, label: (r: string) => string = (r) => r): string {
  const role = label(c.role);
  if (!c.guest) return role;
  return role ? `${role} (gjest)` : 'Gjesterolle';
}

/** "S1 · E4" style code */
export function episodeCode(item: Pick<ItemSummary, 'seasonNumber' | 'episodeNumber' | 'episodeEnd'>): string | null {
  if (item.seasonNumber == null && item.episodeNumber == null) return null;
  const parts: string[] = [];
  if (item.seasonNumber != null) parts.push(`S${item.seasonNumber}`);
  if (item.episodeNumber != null)
    parts.push(item.episodeEnd && item.episodeEnd !== item.episodeNumber ? `E${item.episodeNumber}–${item.episodeEnd}` : `E${item.episodeNumber}`);
  return parts.join(' · ');
}

const LANG: Record<string, string> = {
  nor: 'Norsk', nob: 'Norsk (bokmål)', nno: 'Norsk (nynorsk)', no: 'Norsk', nb: 'Norsk',
  eng: 'Engelsk', en: 'Engelsk', swe: 'Svensk', sv: 'Svensk', dan: 'Dansk', da: 'Dansk',
  fin: 'Finsk', fi: 'Finsk', ice: 'Islandsk', isl: 'Islandsk', ger: 'Tysk', deu: 'Tysk', de: 'Tysk',
  fre: 'Fransk', fra: 'Fransk', fr: 'Fransk', spa: 'Spansk', es: 'Spansk', ita: 'Italiensk', it: 'Italiensk',
  por: 'Portugisisk', pt: 'Portugisisk', dut: 'Nederlandsk', nld: 'Nederlandsk', nl: 'Nederlandsk',
  pol: 'Polsk', pl: 'Polsk', rus: 'Russisk', ru: 'Russisk', ukr: 'Ukrainsk', jpn: 'Japansk', ja: 'Japansk',
  kor: 'Koreansk', ko: 'Koreansk', chi: 'Kinesisk', zho: 'Kinesisk', zh: 'Kinesisk', ara: 'Arabisk',
  hin: 'Hindi', tur: 'Tyrkisk', gre: 'Gresk', ell: 'Gresk', heb: 'Hebraisk', cze: 'Tsjekkisk', ces: 'Tsjekkisk',
  hun: 'Ungarsk', tha: 'Thai', vie: 'Vietnamesisk', sme: 'Nordsamisk', und: 'Ukjent språk',
};

export function languageName(code: string | null | undefined): string {
  if (!code) return 'Ukjent språk';
  const c = code.toLowerCase();
  if (LANG[c]) return LANG[c];
  try {
    const dn = new Intl.DisplayNames(['nb'], { type: 'language' });
    const n = dn.of(c);
    if (n && n.toLowerCase() !== c) return n.charAt(0).toUpperCase() + n.slice(1);
  } catch {
    /* ignore */
  }
  return code.toUpperCase();
}

/** Languages offered in preference pickers (ISO 639-2/B). */
export const LANGUAGE_CHOICES: { code: string; name: string }[] = [
  'nor', 'eng', 'swe', 'dan', 'fin', 'ger', 'fre', 'spa', 'ita', 'dut', 'por', 'pol', 'jpn', 'kor',
].map((code) => ({ code, name: LANG[code] }));

export function channelLabel(ch: number): string {
  if (ch === 1) return 'Mono';
  if (ch === 2) return 'Stereo';
  if (ch === 6) return '5.1';
  if (ch === 8) return '7.1';
  return `${ch} kanaler`;
}

export function audioTrackLabel(t: AudioTrack): string {
  const base = t.title || languageName(t.language);
  return `${base} · ${t.codec.toUpperCase()} ${channelLabel(t.channels)}`;
}

export function subtitleLabel(t: SubtitleTrack): string {
  const lang = languageName(t.language);
  const extra: string[] = [];
  if (t.title && t.title.toLowerCase() !== lang.toLowerCase()) extra.push(t.title);
  if (t.forced) extra.push('Tvungen');
  return extra.length ? `${lang} (${extra.join(', ')})` : lang;
}

export const SUBTITLE_SOURCE_LABEL: Record<SubtitleTrack['source'], string> = {
  embedded: 'Innebygd',
  external: 'Ekstern fil',
  downloaded: 'Lastet ned',
  uploaded: 'Lastet opp',
};

/** Badges like 4K / HDR / Dolby Vision / 5.1 from a media source. */
export function mediaBadges(src: MediaSource | undefined): string[] {
  if (!src) return [];
  const out: string[] = [];
  const v = src.video;
  if (v) {
    if (v.width >= 3200 || v.height >= 2000) out.push('4K');
    else if (v.height >= 1000 || v.width >= 1900) out.push('HD');
    if (v.hdr === 'DV') out.push('Dolby Vision');
    else if (v.hdr === 'HDR10') out.push('HDR10');
    else if (v.hdr === 'HLG') out.push('HLG');
  }
  const a = src.audioTracks.find((t) => t.default) ?? src.audioTracks[0];
  if (a) {
    const codec = a.codec.toLowerCase();
    if (codec.includes('truehd') || codec.includes('eac3') || codec.includes('ac3')) out.push('Dolby');
    if (codec.includes('dts')) out.push('DTS');
    if (a.channels >= 6) out.push(channelLabel(a.channels));
  }
  return out;
}

/** Stable hue from a string, for placeholder gradients. */
export function hueFor(text: string): number {
  let h = 0;
  for (let i = 0; i < text.length; i++) h = (h * 31 + text.charCodeAt(i)) >>> 0;
  return h % 360;
}

export function itemHref(item: Pick<ItemSummary, 'id' | 'type' | 'showId'>): string {
  return `/item/${encodeURIComponent(item.id)}`;
}

export function clamp(v: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, v));
}
