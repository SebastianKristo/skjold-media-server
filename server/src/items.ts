import { all, get, json, run } from './db.js';
import { now } from './util/misc.js';
import { getSettings } from './settings.js';
import { isFinished } from './admin/playRules.js';
import type { ItemRow } from './metadata/matcher.js';
import type { AudioInfo, VideoInfo, EmbeddedSub } from './library/probe.js';

export interface UserDataRow {
  played: number;
  position: number;
  play_count: number;
  last_played_at: string | null;
  favorite: number;
}

export interface MediaSourceRow {
  id: string;
  item_id: string;
  path: string;
  container: string;
  size: number;
  mtime: number;
  duration: number;
  bitrate: number;
  video: string | null;
  audio: string;
  subs: string;
  chapters: string;
}

export interface SubtitleRow {
  id: string;
  item_id: string;
  media_source_id: string | null;
  source: 'embedded' | 'external' | 'downloaded' | 'uploaded';
  stream_index: number | null;
  language: string | null;
  title: string | null;
  format: string;
  forced: number;
  is_default: number;
  hearing_impaired: number;
  path: string | null;
  edited_path: string | null;
  offset_ms: number;
  provider: string | null;
  provider_id: string | null;
}

const TEXT_FORMATS = new Set(['subrip', 'srt', 'ass', 'ssa', 'webvtt', 'vtt', 'mov_text', 'text', 'smi', 'sub', 'microdvd', 'subviewer']);
export const isTextSub = (format: string) => TEXT_FORMATS.has(format.toLowerCase());

export const getItem = (id: string) => get<ItemRow>('SELECT * FROM items WHERE id = ?', id);

export function userDataFor(userId: string, item: ItemRow) {
  if (item.type === 'show' || item.type === 'season') {
    const col = item.type === 'show' ? 'show_id' : 'season_id';
    const r = get<{ total: number; played: number; last: string | null; fav: number }>(
      `SELECT COUNT(*) AS total, COALESCE(SUM(ud.played), 0) AS played, MAX(ud.last_played_at) AS last,
        (SELECT favorite FROM user_data WHERE user_id = ? AND item_id = ?) AS fav
       FROM items e LEFT JOIN user_data ud ON ud.item_id = e.id AND ud.user_id = ?
       WHERE e.${col} = ? AND e.type = 'episode' ${item.type === 'show' ? 'AND e.season_number != 0' : ''}`,
      userId, item.id, userId, item.id,
    )!;
    return {
      userData: {
        played: r.total > 0 && r.played >= r.total,
        position: 0,
        progress: r.total ? r.played / r.total : 0,
        lastPlayedAt: r.last,
        favorite: !!r.fav,
        playCount: 0,
      },
      total: r.total,
      unplayed: r.total - r.played,
    };
  }
  const ud = get<UserDataRow>('SELECT * FROM user_data WHERE user_id = ? AND item_id = ?', userId, item.id);
  const runtime = item.runtime || 0;
  return {
    userData: {
      played: !!ud?.played,
      position: ud?.position ?? 0,
      progress: ud && runtime ? Math.min(1, ud.position / runtime) : 0,
      lastPlayedAt: ud?.last_played_at ?? null,
      favorite: !!ud?.favorite,
      playCount: ud?.play_count ?? 0,
    },
    total: null,
    unplayed: null,
  };
}

function img(item: ItemRow, kind: 'poster' | 'backdrop' | 'logo' | 'thumb'): string | null {
  return `/api/images/items/${item.id}/${kind}`;
}

const parentCache = new Map<string, { at: number; row: ItemRow | undefined }>();
function cachedItem(id: string | null): ItemRow | undefined {
  if (!id) return undefined;
  const c = parentCache.get(id);
  if (c && Date.now() - c.at < 2000) return c.row;
  const row = getItem(id);
  parentCache.set(id, { at: Date.now(), row });
  if (parentCache.size > 5000) parentCache.clear();
  return row;
}

const badgeCache = new Map<string, { at: number; badges: string[] }>();

/** Short quality labels for cards, e.g. ["4K", "HDR", "ATMOS"]. */
export function qualityBadges(itemId: string): string[] {
  const c = badgeCache.get(itemId);
  if (c && Date.now() - c.at < 60_000) return c.badges;
  const src = get<{ video: string | null; audio: string }>('SELECT video, audio FROM media_sources WHERE item_id = ? ORDER BY size DESC LIMIT 1', itemId);
  const badges: string[] = [];
  if (src) {
    const v = json<VideoInfo | null>(src.video, null);
    if (v) {
      const h = v.height, w = v.width;
      badges.push(h >= 1600 || w >= 3200 ? '4K' : h >= 900 || w >= 1800 ? '1080P' : h >= 650 || w >= 1200 ? '720P' : 'SD');
      if (v.hdr === 'DV') badges.push('DOLBY VISION');
      else if (v.hdr === 'HDR10') badges.push('HDR');
      else if (v.hdr === 'HLG') badges.push('HLG');
    }
    const audio = json<AudioInfo[]>(src.audio, []);
    const a = audio.find((x) => x.default) ?? audio[0];
    if (a) {
      if (/atmos/i.test(a.title ?? '')) badges.push('ATMOS');
      else {
        const name: Record<string, string> = { truehd: 'TRUEHD', eac3: 'EAC3', ac3: 'AC3', dts: 'DTS', aac: 'AAC', flac: 'FLAC', opus: 'OPUS', mp3: 'MP3' };
        badges.push(name[a.codec] ?? a.codec.toUpperCase());
      }
    }
  }
  badgeCache.set(itemId, { at: Date.now(), badges });
  if (badgeCache.size > 20000) badgeCache.clear();
  return badges;
}

export function summary(item: ItemRow, userId: string) {
  const show = item.type === 'episode' || item.type === 'season' ? cachedItem(item.show_id) : undefined;
  const season = item.type === 'episode' ? cachedItem(item.season_id) : undefined;
  const ud = userDataFor(userId, item);
  let childCount: number | null = null;
  if (item.type === 'show') childCount = get<{ c: number }>("SELECT COUNT(*) AS c FROM items WHERE parent_id = ? AND type = 'season'", item.id)!.c;
  else if (item.type === 'season') childCount = ud.total;

  const hasPoster = item.poster || show?.poster || season?.poster;
  const hasBackdrop = item.backdrop || show?.backdrop;
  return {
    id: item.id,
    type: item.type,
    title: item.title,
    year: item.year ?? show?.year ?? null,
    posterUrl: hasPoster ? img(item, 'poster') : null,
    backdropUrl: hasBackdrop || item.type !== 'season' ? img(item, 'backdrop') : null,
    thumbUrl: hasBackdrop || item.type !== 'season' ? img(item, 'thumb') : null,
    logoUrl: item.logo || show?.logo ? img(item, 'logo') : null,
    rating: item.rating,
    officialRating: item.official_rating ?? show?.official_rating ?? null,
    runtime: item.runtime,
    genres: json<string[]>(item.genres, []).length ? json<string[]>(item.genres, []) : json<string[]>(show?.genres, []),
    showId: item.type === 'episode' || item.type === 'season' ? item.show_id : null,
    showTitle: show?.title ?? null,
    seasonId: item.type === 'episode' ? item.season_id : item.type === 'season' ? item.id : null,
    seasonNumber: item.season_number,
    episodeNumber: item.episode_number,
    episodeEnd: item.episode_end,
    childCount,
    unplayedCount: ud.unplayed,
    premiereDate: item.premiere_date,
    addedAt: item.added_at,
    overview: item.type === 'episode' ? item.overview : undefined,
    badges: item.type === 'movie' || item.type === 'episode' ? qualityBadges(item.id) : [],
    userData: ud.userData,
  };
}

export function sources(itemId: string) {
  return all<MediaSourceRow>('SELECT * FROM media_sources WHERE item_id = ? ORDER BY size DESC', itemId);
}

export function subtitleTrack(s: SubtitleRow) {
  const text = isTextSub(s.format);
  return {
    id: s.id,
    language: s.language,
    title: s.title,
    format: s.format === 'subrip' ? 'srt' : s.format,
    source: s.source,
    forced: !!s.forced,
    default: !!s.is_default,
    hearingImpaired: !!s.hearing_impaired,
    textBased: text,
    offsetMs: s.offset_ms,
    edited: !!s.edited_path,
    url: text ? `/api/subtitles/${s.id}.vtt` : null,
    streamIndex: s.stream_index,
  };
}

export function subtitlesFor(itemId: string, sourceId?: string) {
  const rows = all<SubtitleRow>(
    'SELECT * FROM subtitles WHERE item_id = ? AND (media_source_id IS NULL OR media_source_id = COALESCE(?, media_source_id)) ORDER BY forced DESC, language, source',
    itemId, sourceId ?? null,
  );
  return rows.map(subtitleTrack);
}

export function audioTracks(src: MediaSourceRow) {
  return json<AudioInfo[]>(src.audio, []).map((a) => ({
    index: a.audioIndex,
    language: a.language,
    title: a.title,
    codec: a.codec,
    channels: a.channels,
    default: a.default,
  }));
}

export function mediaSource(src: MediaSourceRow) {
  const v = json<VideoInfo | null>(src.video, null);
  return {
    id: src.id,
    path: src.path,
    container: src.container,
    size: src.size,
    duration: src.duration,
    bitrate: src.bitrate,
    video: v ? { codec: v.codec, width: v.width, height: v.height, profile: v.profile, hdr: v.hdr, bitDepth: v.bitDepth, fps: v.fps } : null,
    audioTracks: audioTracks(src),
    subtitleTracks: subtitlesFor(src.item_id, src.id),
    embeddedSubtitleCount: json<EmbeddedSub[]>(src.subs, []).length,
  };
}

export function segmentsFor(itemId: string) {
  return all<{ id: string; type: string; start: number; end: number; source: string }>(
    'SELECT id, type, start, "end", source FROM segments WHERE item_id = ? ORDER BY start',
    itemId,
  );
}

export interface Credit {
  personId: string;
  name: string;
  role: string;
  profileUrl: string | null;
  /** Episodes: a guest star of this episode (not a series regular). */
  guest?: boolean;
}

export function credits(itemId: string, kind: 'cast' | 'crew'): Credit[] {
  return all<{ id: string; name: string; role: string; profile: string | null }>(
    'SELECT p.id, p.name, c.role, p.profile FROM credits c JOIN people p ON p.id = c.person_id WHERE c.item_id = ? AND c.kind = ? ORDER BY c.sort_order',
    itemId, kind,
  ).map((c) => ({ personId: c.id, name: c.name, role: c.role, profileUrl: c.profile ? `/api/images/people/${c.id}` : null }));
}

const CREATOR = /^(skaper|creator)$/i;

/**
 * Episode/season credits for both engines: the show's regulars first (with the episode's own role when it has one), then
 * other episode cast, then the episode's guest stars (`guest: true`). Crew: the item's own (Regi/Manus) plus the show's
 * creators («Skapt av»), or the show's crew when the item has none.
 */
export function mergeShowCredits(own: { cast: Credit[]; crew: Credit[] }, show: { cast: Credit[]; crew: Credit[] }): { cast: Credit[]; crew: Credit[] } {
  const guests = own.cast.filter((c) => c.guest);
  const guestIds = new Set(guests.map((c) => c.personId));
  const ownRegular = new Map(own.cast.filter((c) => !c.guest).map((c) => [c.personId, c]));
  const showIds = new Set(show.cast.map((c) => c.personId));
  const cast = [
    ...show.cast.filter((c) => !guestIds.has(c.personId)).map((c) => ({ ...c, role: ownRegular.get(c.personId)?.role || c.role })),
    ...own.cast.filter((c) => !c.guest && !showIds.has(c.personId)),
    ...guests,
  ];
  const crew = own.crew.length
    ? [...own.crew, ...show.crew.filter((c) => CREATOR.test(c.role) && !own.crew.some((x) => x.personId === c.personId && x.role === c.role))]
    : show.crew;
  return { cast, crew };
}

export function episodesOrdered(showId: string, includeSpecials = false) {
  return all<ItemRow>(
    `SELECT * FROM items WHERE show_id = ? AND type = 'episode' ${includeSpecials ? '' : 'AND season_number != 0'}
     ORDER BY season_number, episode_number`,
    showId,
  );
}

/** The episode a user should play next for a show (resume, next after last watched, or first). */
export function nextUpFor(userId: string, showId: string): { item: ItemRow; resume: boolean } | null {
  const eps = episodesOrdered(showId);
  if (!eps.length) return null;
  const uds = new Map(
    all<UserDataRow & { item_id: string }>(
      `SELECT ud.* FROM user_data ud JOIN items e ON e.id = ud.item_id WHERE ud.user_id = ? AND e.show_id = ?`,
      userId, showId,
    ).map((u) => [u.item_id, u]),
  );
  let lastIdx = -1;
  let lastAt = '';
  eps.forEach((e, i) => {
    const u = uds.get(e.id);
    if (u?.last_played_at && u.last_played_at > lastAt) {
      lastAt = u.last_played_at;
      lastIdx = i;
    }
  });
  if (lastIdx === -1) {
    const first = eps.find((e) => !uds.get(e.id)?.played) ?? eps[0]!;
    return { item: first, resume: false };
  }
  const last = eps[lastIdx]!;
  const lu = uds.get(last.id)!;
  if (!lu.played) return { item: last, resume: lu.position > 0 };
  for (let i = lastIdx + 1; i < eps.length; i++) if (!uds.get(eps[i]!.id)?.played) return { item: eps[i]!, resume: false };
  return null;
}

export function nextEpisode(item: ItemRow): ItemRow | null {
  if (item.type !== 'episode' || !item.show_id) return null;
  const eps = episodesOrdered(item.show_id, item.season_number === 0);
  const idx = eps.findIndex((e) => e.id === item.id);
  return idx >= 0 && idx + 1 < eps.length ? eps[idx + 1]! : null;
}

export function detail(item: ItemRow, userId: string) {
  const base = summary(item, userId);
  const srcs = item.type === 'movie' || item.type === 'episode' ? sources(item.id) : [];
  let seasons: ReturnType<typeof summary>[] | null = null;
  let nextUp: ReturnType<typeof summary> | null = null;
  if (item.type === 'show') {
    seasons = all<ItemRow>("SELECT * FROM items WHERE parent_id = ? AND type = 'season' ORDER BY CASE WHEN season_number = 0 THEN 9999 ELSE season_number END", item.id).map((s) => summary(s, userId));
    const n = nextUpFor(userId, item.id);
    nextUp = n ? summary(n.item, userId) : null;
  }
  let cast = credits(item.id, 'cast');
  let crew = credits(item.id, 'crew');
  if ((item.type === 'episode' || item.type === 'season') && item.show_id) {
    // Show regulars first, then guest stars of the episode (an episode's own cast comes from TMDB `guest_stars`)
    const own = { cast: item.type === 'episode' ? cast.map((c) => ({ ...c, guest: true })) : cast, crew };
    ({ cast, crew } = mergeShowCredits(own, { cast: credits(item.show_id, 'cast'), crew: credits(item.show_id, 'crew') }));
  }
  const show = item.show_id ? getItem(item.show_id) : undefined;
  return {
    ...base,
    originalTitle: item.original_title,
    overview: item.overview ?? (item.type === 'season' ? show?.overview ?? null : null),
    tagline: item.tagline,
    premiereDate: item.premiere_date,
    studios: json<string[]>(item.studios, []).length ? json<string[]>(item.studios, []) : json<string[]>(show?.studios, []),
    status: item.status,
    externalIds: { tmdb: item.tmdb_id, imdb: item.imdb_id, tvdb: item.tvdb_id },
    cast,
    crew,
    mediaSources: srcs.map(mediaSource),
    seasons,
    nextUp,
    segments: segmentsFor(item.id),
    lockedFields: json<string[]>(item.locked_fields, []),
    trailerUrl: item.trailer_url,
    path: item.path,
    libraryId: item.library_id,
  };
}

export function setPlayed(userId: string, item: ItemRow, played: boolean) {
  const targets =
    item.type === 'show' || item.type === 'season'
      ? all<{ id: string }>(`SELECT id FROM items WHERE ${item.type === 'show' ? 'show_id' : 'season_id'} = ? AND type = 'episode'`, item.id).map((r) => r.id)
      : [item.id];
  const t = now();
  for (const id of targets) {
    run(
      `INSERT INTO user_data (user_id, item_id, played, position, play_count, last_played_at) VALUES (?, ?, ?, 0, ?, ?)
       ON CONFLICT(user_id, item_id) DO UPDATE SET played = excluded.played, position = 0,
         play_count = user_data.play_count + excluded.play_count, last_played_at = COALESCE(excluded.last_played_at, user_data.last_played_at)`,
      userId, id, played ? 1 : 0, played ? 1 : 0, played ? t : null,
    );
  }
}

export function setFavorite(userId: string, itemId: string, fav: boolean) {
  run(
    `INSERT INTO user_data (user_id, item_id, favorite) VALUES (?, ?, ?)
     ON CONFLICT(user_id, item_id) DO UPDATE SET favorite = excluded.favorite`,
    userId, itemId, fav ? 1 : 0,
  );
}

export function savePosition(userId: string, item: ItemRow, position: number) {
  const runtime = item.runtime || 0;
  // First credits marker in the second half; rules from Biblioteker › Innstillinger (sett-terskel / fullføring)
  const credits = get<{ start: number }>("SELECT start FROM segments WHERE item_id = ? AND type = 'credits' AND start > ? ORDER BY start ASC LIMIT 1", item.id, runtime * 0.5);
  const finished = isFinished(position, runtime, credits?.start, getSettings());
  const t = now();
  if (finished) {
    run(
      `INSERT INTO user_data (user_id, item_id, played, position, play_count, last_played_at) VALUES (?, ?, 1, 0, 1, ?)
       ON CONFLICT(user_id, item_id) DO UPDATE SET played = 1, position = 0,
         play_count = CASE WHEN user_data.position > 0 OR user_data.played = 0 THEN user_data.play_count + 1 ELSE user_data.play_count END,
         last_played_at = excluded.last_played_at`,
      userId, item.id, t,
    );
  } else if (position >= 15) {
    run(
      `INSERT INTO user_data (user_id, item_id, played, position, last_played_at) VALUES (?, ?, 0, ?, ?)
       ON CONFLICT(user_id, item_id) DO UPDATE SET position = excluded.position, last_played_at = excluded.last_played_at,
         played = CASE WHEN excluded.position > 0 THEN 0 ELSE user_data.played END`,
      userId, item.id, position, t,
    );
  } else {
    run(
      `INSERT INTO user_data (user_id, item_id, last_played_at) VALUES (?, ?, ?)
       ON CONFLICT(user_id, item_id) DO UPDATE SET last_played_at = excluded.last_played_at`,
      userId, item.id, t,
    );
  }
  return !!finished;
}
