/** Jellyfin BaseItemDto → Skjold API shapes (ItemSummary / ItemDetail / MediaSource / …), see docs/API.md. */
import crypto from 'node:crypto';
import { all } from '../../db.js';
import { normalizeLang } from '../../util/lang.js';
import { seconds } from './client.js';
import './store.js';

export type Dto = Record<string, any>;
export type Kind = 'poster' | 'backdrop' | 'logo' | 'thumb';
export type SkjoldType = 'movie' | 'show' | 'season' | 'episode';

export const TYPE_FROM_JF: Record<string, SkjoldType> = { Movie: 'movie', Series: 'show', Season: 'season', Episode: 'episode' };
export const TYPE_TO_JF: Record<string, string> = { movie: 'Movie', show: 'Series', season: 'Season', episode: 'Episode' };

export const LIST_FIELDS = ['Genres', 'DateCreated', 'MediaStreams', 'ParentId', 'ChildCount', 'RecursiveItemCount', 'Overview', 'ProviderIds', 'Path'];
export const DETAIL_FIELDS = [
  ...LIST_FIELDS, 'MediaSources', 'People', 'Studios', 'Taglines', 'RemoteTrailers', 'OriginalTitle', 'SortName', 'Trickplay',
  'Chapters', 'Settings', 'ProductionLocations', 'ExternalUrls', 'DateLastRefreshed',
];

// ---------- Images ----------

export interface ImgRef {
  id: string;
  type: 'Primary' | 'Backdrop' | 'Logo' | 'Thumb';
  tag: string;
}

const refCache = new Map<string, { at: number; refs: Record<Kind, ImgRef | null> }>();

export function imageRefs(d: Dto): Record<Kind, ImgRef | null> {
  const t = d.Type as string;
  const tags = (d.ImageTags ?? {}) as Record<string, string>;
  const own = (type: ImgRef['type']): ImgRef | null => (tags[type] ? { id: d.Id, type, tag: tags[type]! } : null);
  const ownBackdrop: ImgRef | null = d.BackdropImageTags?.length ? { id: d.Id, type: 'Backdrop', tag: d.BackdropImageTags[0] } : null;
  const parentBackdrop: ImgRef | null =
    d.ParentBackdropItemId && d.ParentBackdropImageTags?.length ? { id: d.ParentBackdropItemId, type: 'Backdrop', tag: d.ParentBackdropImageTags[0] } : null;
  const parentLogo: ImgRef | null = d.ParentLogoItemId && d.ParentLogoImageTag ? { id: d.ParentLogoItemId, type: 'Logo', tag: d.ParentLogoImageTag } : null;
  const parentThumb: ImgRef | null = d.ParentThumbItemId && d.ParentThumbImageTag ? { id: d.ParentThumbItemId, type: 'Thumb', tag: d.ParentThumbImageTag } : null;
  const seriesPrimary: ImgRef | null = d.SeriesId && d.SeriesPrimaryImageTag ? { id: d.SeriesId, type: 'Primary', tag: d.SeriesPrimaryImageTag } : null;
  const parentPrimary: ImgRef | null =
    d.ParentPrimaryImageItemId && d.ParentPrimaryImageTag ? { id: d.ParentPrimaryImageItemId, type: 'Primary', tag: d.ParentPrimaryImageTag } : null;
  let refs: Record<Kind, ImgRef | null>;
  if (t === 'Episode') {
    refs = {
      poster: parentPrimary ?? seriesPrimary,
      thumb: own('Primary') ?? own('Thumb') ?? parentThumb ?? parentBackdrop,
      backdrop: parentBackdrop ?? ownBackdrop ?? own('Primary'),
      logo: own('Logo') ?? parentLogo,
    };
  } else if (t === 'Season') {
    refs = {
      poster: own('Primary') ?? seriesPrimary,
      backdrop: ownBackdrop ?? parentBackdrop,
      thumb: own('Thumb') ?? parentThumb ?? ownBackdrop ?? parentBackdrop,
      logo: own('Logo') ?? parentLogo,
    };
  } else {
    refs = {
      poster: own('Primary'),
      backdrop: ownBackdrop ?? parentBackdrop,
      thumb: own('Thumb') ?? ownBackdrop ?? parentThumb ?? parentBackdrop,
      logo: own('Logo') ?? parentLogo,
    };
  }
  refCache.set(d.Id, { at: Date.now(), refs });
  if (refCache.size > 50_000) refCache.clear();
  return refs;
}

export function cachedRefs(id: string) {
  const c = refCache.get(id);
  return c && Date.now() - c.at < 10 * 60_000 ? c.refs : null;
}

const personTags = new Map<string, string>();
export const personTag = (id: string) => personTags.get(id) ?? null;

const img = (id: string, kind: Kind) => `/api/images/items/${id}/${kind}`;

// ---------- Badges / streams ----------

function hdrOf(v: Dto): 'SDR' | 'HDR10' | 'HLG' | 'DV' {
  const r = String(v.VideoRangeType ?? v.VideoRange ?? 'SDR');
  if (r.startsWith('DOVI')) return 'DV';
  if (r.startsWith('HDR10')) return 'HDR10';
  if (r === 'HLG') return 'HLG';
  if (r === 'HDR') return 'HDR10';
  return 'SDR';
}

const AUDIO_NAME: Record<string, string> = { truehd: 'TRUEHD', eac3: 'EAC3', ac3: 'AC3', dts: 'DTS', aac: 'AAC', flac: 'FLAC', opus: 'OPUS', mp3: 'MP3' };

/** Same labels as builtin qualityBadges() in items.ts. */
export function badgesFrom(streams: Dto[] | undefined): string[] {
  if (!streams?.length) return [];
  const badges: string[] = [];
  const v = streams.find((s) => s.Type === 'Video');
  if (v) {
    const h = v.Height ?? 0, w = v.Width ?? 0;
    badges.push(h >= 1600 || w >= 3200 ? '4K' : h >= 900 || w >= 1800 ? '1080P' : h >= 650 || w >= 1200 ? '720P' : 'SD');
    const hdr = hdrOf(v);
    if (hdr === 'DV') badges.push('DOLBY VISION');
    else if (hdr === 'HDR10') badges.push('HDR');
    else if (hdr === 'HLG') badges.push('HLG');
  }
  const audio = streams.filter((s) => s.Type === 'Audio');
  const a = audio.find((x) => x.IsDefault) ?? audio[0];
  if (a) {
    if (/atmos/i.test(`${a.Title ?? ''} ${a.Profile ?? ''} ${a.AudioSpatialFormat ?? ''}`)) badges.push('ATMOS');
    else {
      const codec = String(a.Codec ?? '').toLowerCase();
      badges.push(AUDIO_NAME[codec] ?? codec.toUpperCase());
    }
  }
  return badges;
}

export function containerOf(c: string | null | undefined): string {
  const parts = String(c ?? '').toLowerCase().split(',').map((x) => x.trim()).filter(Boolean);
  if (parts.includes('mp4')) return 'mp4';
  if (parts.includes('matroska') || parts.includes('mkv')) return parts.includes('webm') && parts.length === 1 ? 'webm' : 'mkv';
  return parts[0] ?? '';
}

export function videoStream(streams: Dto[] | undefined) {
  const v = streams?.find((s) => s.Type === 'Video');
  if (!v) return null;
  return {
    codec: String(v.Codec ?? '').toLowerCase(),
    width: v.Width ?? 0,
    height: v.Height ?? 0,
    profile: v.Profile ?? null,
    level: v.Level ?? null,
    pixFmt: v.PixelFormat ?? null,
    hdr: hdrOf(v),
    bitDepth: v.BitDepth ?? 8,
    fps: v.RealFrameRate ?? v.AverageFrameRate ?? null,
    bitrate: v.BitRate ?? null,
  };
}

/** Audio streams in file order; `index` is the position among audio streams (like builtin). */
export function audioStreams(streams: Dto[] | undefined) {
  return (streams ?? [])
    .filter((s) => s.Type === 'Audio' && !s.IsExternal)
    .sort((a, b) => a.Index - b.Index)
    .map((s, i) => ({
      index: i,
      jfIndex: s.Index as number,
      language: normalizeLang(s.Language),
      title: s.Title ?? null,
      codec: String(s.Codec ?? '').toLowerCase(),
      channels: s.Channels ?? 2,
      default: !!s.IsDefault,
      bitrate: s.BitRate ?? null,
    }));
}

export const audioTrack = (a: ReturnType<typeof audioStreams>[number]) => ({
  index: a.index, language: a.language, title: a.title, codec: a.codec, channels: a.channels, default: a.default,
});

// ---------- Subtitles ----------

const SUB_FORMAT: Record<string, string> = {
  subrip: 'srt', srt: 'srt', webvtt: 'vtt', vtt: 'vtt', ass: 'ass', ssa: 'ssa', mov_text: 'mov_text', pgssub: 'pgs', pgs: 'pgs',
  dvd_subtitle: 'vobsub', dvdsub: 'vobsub', dvb_subtitle: 'dvb', dvbsub: 'dvb', ttml: 'ttml', smi: 'smi',
};

/** Stable id for a subtitle stream: external subs by path, embedded subs by their index in the file. */
export function subtitleKey(ms: Dto, s: Dto): string {
  if (s.IsExternal) return `x${crypto.createHash('sha1').update(String(s.Path ?? s.Index)).digest('hex').slice(0, 12)}`;
  const externals = (ms.MediaStreams ?? []).filter((x: Dto) => x.IsExternal).length;
  return `e${s.Index - externals}`;
}
export const subtitleId = (ms: Dto, s: Dto) => `js_${ms.Id}_${subtitleKey(ms, s)}`;

export interface SubState {
  id: string;
  offset_ms: number;
  edited_path: string | null;
  language: string | null;
  title: string | null;
  forced: number | null;
  source: string | null;
}

export interface SubtitleTrack {
  id: string;
  language: string | null;
  title: string | null;
  format: string;
  source: 'embedded' | 'external' | 'downloaded' | 'uploaded';
  forced: boolean;
  default: boolean;
  hearingImpaired: boolean;
  textBased: boolean;
  offsetMs: number;
  edited: boolean;
  streamIndex: number;
  url: string | null;
  itemId: string;
}

export function subtitleTracks(itemId: string, ms: Dto): SubtitleTrack[] {
  const streams = (ms.MediaStreams ?? []).filter((s: Dto) => s.Type === 'Subtitle');
  if (!streams.length) return [];
  const state = new Map(
    all<SubState>('SELECT * FROM jf_subtitles WHERE media_source_id = ?', ms.Id).map((r) => [r.id, r]),
  );
  return streams.map((s: Dto) => {
    const id = subtitleId(ms, s);
    const st = state.get(id);
    const text = !!s.IsTextSubtitleStream;
    const codec = String(s.Codec ?? '').toLowerCase();
    return {
      id,
      language: st?.language ?? normalizeLang(s.Language),
      title: st?.title ?? s.Title ?? null,
      format: SUB_FORMAT[codec] ?? codec,
      source: (st?.source as any) ?? (s.IsExternal ? 'external' : 'embedded'),
      forced: st?.forced != null ? !!st.forced : !!s.IsForced,
      default: !!s.IsDefault,
      hearingImpaired: !!s.IsHearingImpaired,
      textBased: text,
      offsetMs: st?.offset_ms ?? 0,
      edited: !!st?.edited_path,
      streamIndex: s.Index as number,
      url: text ? `/api/subtitles/${id}.vtt` : null,
      itemId,
    };
  });
}

// ---------- Items ----------

export function userData(d: Dto) {
  const u = d.UserData ?? {};
  if (d.Type === 'Series' || d.Type === 'Season') {
    const total = (d.Type === 'Season' ? d.ChildCount : d.RecursiveItemCount) ?? 0;
    const unplayed = u.UnplayedItemCount ?? 0;
    return {
      played: !!u.Played,
      position: 0,
      progress: total ? Math.max(0, Math.min(1, (total - unplayed) / total)) : u.Played ? 1 : 0,
      lastPlayedAt: u.LastPlayedDate ?? null,
      favorite: !!u.IsFavorite,
      playCount: 0,
    };
  }
  const position = seconds(u.PlaybackPositionTicks);
  const runtime = seconds(d.RunTimeTicks);
  return {
    played: !!u.Played,
    position,
    progress: u.PlayedPercentage != null ? Math.min(1, u.PlayedPercentage / 100) : runtime ? Math.min(1, position / runtime) : 0,
    lastPlayedAt: u.LastPlayedDate ?? null,
    favorite: !!u.IsFavorite,
    playCount: u.PlayCount ?? 0,
  };
}

export function userDataFromDto(u: Dto, runtimeTicks?: number) {
  return userData({ Type: 'Movie', UserData: u, RunTimeTicks: runtimeTicks });
}

export function summary(d: Dto) {
  const type = TYPE_FROM_JF[d.Type] ?? 'movie';
  const refs = imageRefs(d);
  const isEp = type === 'episode';
  const isSeason = type === 'season';
  const primary = d.MediaSources?.[0];
  return {
    id: d.Id as string,
    type,
    title: (d.Name as string) ?? '',
    year: d.ProductionYear ?? null,
    posterUrl: refs.poster ? img(d.Id, 'poster') : null,
    backdropUrl: refs.backdrop ? img(d.Id, 'backdrop') : null,
    thumbUrl: refs.thumb ? img(d.Id, 'thumb') : null,
    logoUrl: refs.logo ? img(d.Id, 'logo') : null,
    rating: d.CommunityRating != null ? Math.round(d.CommunityRating * 10) / 10 : null,
    officialRating: d.OfficialRating ?? null,
    runtime: d.RunTimeTicks ? seconds(d.RunTimeTicks) : null,
    genres: (d.Genres as string[]) ?? [],
    showId: isEp || isSeason ? d.SeriesId ?? null : null,
    showTitle: isEp || isSeason ? d.SeriesName ?? null : null,
    seasonId: isEp ? d.SeasonId ?? d.ParentId ?? null : isSeason ? d.Id : null,
    seasonNumber: isEp ? d.ParentIndexNumber ?? null : isSeason ? d.IndexNumber ?? null : null,
    episodeNumber: isEp ? d.IndexNumber ?? null : null,
    episodeEnd: isEp ? d.IndexNumberEnd ?? null : null,
    childCount: type === 'show' || isSeason ? d.ChildCount ?? null : null,
    unplayedCount: type === 'show' || isSeason ? d.UserData?.UnplayedItemCount ?? null : null,
    premiereDate: d.PremiereDate ?? null,
    addedAt: d.DateCreated ?? new Date(0).toISOString(),
    overview: isEp ? d.Overview ?? null : undefined,
    badges: type === 'movie' || isEp ? badgesFrom(d.MediaStreams ?? primary?.MediaStreams) : [],
    userData: userData(d),
  };
}
export type Summary = ReturnType<typeof summary>;

/** Crew jobs in Norwegian, the same words the builtin engine stores (matcher.ts JOB_NO). */
const CREW_NO: Record<string, string> = {
  Director: 'Regi', Writer: 'Manus', Screenplay: 'Manus', Novel: 'Roman', Story: 'Historie', Creator: 'Skaper', Producer: 'Produsent',
};

export function credits(people: Dto[] | undefined) {
  const cast: { personId: string; name: string; role: string; profileUrl: string | null; guest?: boolean }[] = [];
  const crew: typeof cast = [];
  for (const p of people ?? []) {
    if (p.PrimaryImageTag) personTags.set(p.Id, p.PrimaryImageTag);
    const c = { personId: p.Id, name: p.Name, role: p.Role || '', profileUrl: p.PrimaryImageTag ? `/api/images/people/${p.Id}` : null };
    if (p.Type === 'Actor') cast.push(c);
    else if (p.Type === 'GuestStar') cast.push({ ...c, guest: true });
    else if (['Director', 'Writer', 'Creator', 'Producer'].includes(p.Type)) crew.push({ ...c, role: CREW_NO[p.Role] ?? (p.Role || CREW_NO[p.Type] || p.Type) });
  }
  if (personTags.size > 50_000) personTags.clear();
  return { cast, crew };
}

export function mediaSource(itemId: string, ms: Dto) {
  const v = videoStream(ms.MediaStreams);
  return {
    id: ms.Id as string,
    path: ms.Path ?? '',
    container: containerOf(ms.Container),
    size: ms.Size ?? 0,
    duration: seconds(ms.RunTimeTicks),
    bitrate: ms.Bitrate ?? 0,
    video: v ? { codec: v.codec, width: v.width, height: v.height, profile: v.profile, hdr: v.hdr, bitDepth: v.bitDepth, fps: v.fps } : null,
    audioTracks: audioStreams(ms.MediaStreams).map(audioTrack),
    subtitleTracks: subtitleTracks(itemId, ms),
    embeddedSubtitleCount: (ms.MediaStreams ?? []).filter((s: Dto) => s.Type === 'Subtitle' && !s.IsExternal).length,
  };
}

const SEGMENT_TYPES: Record<string, 'intro' | 'credits' | 'recap' | 'preview'> = { Intro: 'intro', Outro: 'credits', Recap: 'recap', Preview: 'preview' };
export function segment(s: Dto) {
  const type = SEGMENT_TYPES[s.Type];
  if (!type) return null;
  return { id: String(s.Id), type, start: seconds(s.StartTicks), end: seconds(s.EndTicks), source: 'detected' as const };
}

/** Jellyfin MetadataField ↔ Skjold PATCH field */
export const LOCK_FIELDS: Record<string, string> = {
  title: 'Name', overview: 'Overview', genres: 'Genres', officialRating: 'OfficialRating', studios: 'Studios',
};
export const LOCK_FROM_JF = Object.fromEntries(Object.entries(LOCK_FIELDS).map(([k, v]) => [v, k]));

export function statusOf(s: string | null | undefined) {
  if (!s) return null;
  if (s === 'Continuing') return 'Returning Series';
  return s;
}
