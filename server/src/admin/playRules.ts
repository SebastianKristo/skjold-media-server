/**
 * «Fortsett å se» and «sett»-rules from Biblioteker › Innstillinger. Pure functions so both engines and the tests use the
 * same logic: builtin (items.ts / recommend.ts) and the /api/home post-processing in Jellyfin mode (admin/hooks.ts).
 */
import type { MediaSettings } from './mediaSettings.js';

type Rules = Pick<MediaSettings, 'playedThresholdPct' | 'playCompletion' | 'cwWeeks' | 'cwMaxItems' | 'cwSeasonPremieres' | 'homeSections'>;

/**
 * Whether a position counts as «sett».
 * - threshold: position ≥ playedThresholdPct of the runtime
 * - credits: at the first credits marker (only markers in the second half count); without a marker the threshold applies
 * - earliest: whichever comes first
 */
export function isFinished(position: number, runtime: number, creditsStart: number | null | undefined, s: Pick<Rules, 'playedThresholdPct' | 'playCompletion'>): boolean {
  if (!(runtime > 0)) return false;
  const byThreshold = position / runtime >= s.playedThresholdPct / 100;
  const credits = creditsStart != null && creditsStart > runtime * 0.5 ? creditsStart : null;
  const byCredits = credits !== null && position >= credits;
  switch (s.playCompletion) {
    case 'threshold':
      return byThreshold;
    case 'credits':
      return credits !== null ? byCredits : byThreshold;
    default:
      return byThreshold || byCredits;
  }
}

/** ISO cut-off for «Fortsett å se»: items last played before it are left out. */
export function cwCutoff(s: Pick<Rules, 'cwWeeks'>, nowMs = Date.now()): string {
  return new Date(nowMs - s.cwWeeks * 7 * 86_400_000).toISOString();
}

interface CwItem {
  type?: string;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
  userData?: { lastPlayedAt?: string | null };
}

/** In-progress items: within the week window, newest first as given, capped at cwMaxItems. */
export function filterContinueWatching<T extends CwItem>(items: T[], s: Rules, nowMs = Date.now()): T[] {
  const cutoff = cwCutoff(s, nowMs);
  return items.filter((i) => !i.userData?.lastPlayedAt || i.userData.lastPlayedAt >= cutoff).slice(0, s.cwMaxItems);
}

export const isSeasonPremiere = (i: CwItem) => i.type === 'episode' && (i.episodeNumber ?? 0) === 1 && (i.seasonNumber ?? 0) > 1;

/**
 * Next episodes: drop season premieres unless enabled; `lastWatched` (show id → ISO date of the last watched episode)
 * applies the week window when known. Capped so continue watching + next up ≤ cwMaxItems.
 */
export function filterNextUp<T extends CwItem & { showId?: string | null }>(
  items: T[],
  s: Rules,
  opts: { lastWatched?: Map<string, string>; continueCount?: number; nowMs?: number } = {},
): T[] {
  const cutoff = cwCutoff(s, opts.nowMs);
  const room = Math.max(0, s.cwMaxItems - (opts.continueCount ?? 0));
  return items
    .filter((i) => s.cwSeasonPremieres || !isSeasonPremiere(i))
    .filter((i) => {
      const last = i.showId ? opts.lastWatched?.get(i.showId) : undefined;
      return !last || last >= cutoff;
    })
    .slice(0, room);
}

/** Apply Hjem-seksjoner (order + on/off) and the «Fortsett å se» rules to a /api/home response. */
export function applyHomeRules<H extends { continueWatching: CwItem[]; nextUp: CwItem[]; rows?: { reason: string }[]; [k: string]: unknown }>(
  home: H,
  s: Rules,
  opts: { lastWatched?: Map<string, string>; nowMs?: number; alreadyFiltered?: boolean } = {},
): H & { sectionOrder: string[] } {
  const out: any = { ...home };
  if (!opts.alreadyFiltered) {
    out.continueWatching = filterContinueWatching(home.continueWatching ?? [], s, opts.nowMs);
    out.nextUp = filterNextUp(home.nextUp ?? [], s, { lastWatched: opts.lastWatched, continueCount: out.continueWatching.length, nowMs: opts.nowMs });
  }
  const enabled = new Map(s.homeSections.map((x) => [x.id, x.enabled]));
  const off = (id: string) => enabled.get(id as never) === false;
  for (const k of ['continueWatching', 'nextUp', 'recentMovies', 'recentShows'] as const) if (off(k)) out[k] = [];
  const order = s.homeSections.map((x) => x.id as string);
  if (Array.isArray(home.rows)) {
    out.rows = home.rows
      .filter((r) => !off(r.reason))
      .map((r, i) => ({ r, i }))
      .sort((a, b) => (order.indexOf(a.r.reason) - order.indexOf(b.r.reason)) || a.i - b.i)
      .map((x) => x.r);
  }
  out.sectionOrder = s.homeSections.filter((x) => x.enabled).map((x) => x.id);
  return out;
}
