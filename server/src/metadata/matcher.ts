import { all, get, run, tx, json } from '../db.js';
import { getSettings } from '../settings.js';
import { newId, now, sortTitle, pool } from '../util/misc.js';
import {
  tmdbEnabled, searchMovie, searchTv, movieDetails, tvDetails, seasonDetails, findByExternal, rankResults,
  englishFallback, pickLogo, pickBackdrop, pickTrailer, movieCertification, tvCertification, TmdbNotFound, TMDB_IMAGE_BASE,
  personDetails,
} from './tmdb.js';
import type { Progress } from '../tasks.js';

export interface ItemRow {
  id: string;
  library_id: string;
  type: 'movie' | 'show' | 'season' | 'episode';
  parent_id: string | null;
  show_id: string | null;
  season_id: string | null;
  title: string;
  original_title: string | null;
  sort_title: string | null;
  year: number | null;
  overview: string | null;
  tagline: string | null;
  premiere_date: string | null;
  rating: number | null;
  official_rating: string | null;
  runtime: number | null;
  genres: string;
  studios: string;
  status: string | null;
  season_number: number | null;
  episode_number: number | null;
  episode_end: number | null;
  tmdb_id: number | null;
  imdb_id: string | null;
  tvdb_id: number | null;
  poster: string | null;
  backdrop: string | null;
  logo: string | null;
  thumb: string | null;
  trailer_url: string | null;
  recommendations: string;
  locked_fields: string;
  path: string | null;
  match_key: string | null;
  added_at: string;
  updated_at: string;
  metadata_at: string | null;
}

const lang = () => getSettings().metadataLanguage || 'nb-NO';
const country = () => (lang().split('-')[1] ?? 'NO').toUpperCase();

/** Update columns on an item, skipping fields the user has locked. */
function applyFields(item: ItemRow, fields: Partial<Record<keyof ItemRow, unknown>>) {
  const locked = new Set(json<string[]>(item.locked_fields, []));
  const sets: string[] = [];
  const vals: any[] = [];
  for (const [k, v] of Object.entries(fields)) {
    if (v === undefined) continue;
    const apiName = k.replace(/_([a-z])/g, (_m, c: string) => c.toUpperCase());
    if (locked.has(apiName) || locked.has(k)) continue;
    sets.push(`${k === 'end' ? '"end"' : k} = ?`);
    vals.push(Array.isArray(v) ? JSON.stringify(v) : (v as any));
  }
  if (!sets.length) return;
  sets.push('updated_at = ?');
  vals.push(now());
  run(`UPDATE items SET ${sets.join(', ')} WHERE id = ?`, ...vals, item.id);
}

function upsertPerson(p: { id: number; name: string; profile_path?: string | null; known_for_department?: string }) {
  const existing = get<{ id: string }>('SELECT id FROM people WHERE tmdb_id = ?', p.id);
  if (existing) {
    run('UPDATE people SET name = ?, profile = COALESCE(?, profile), known_for = COALESCE(?, known_for) WHERE id = ?',
      p.name, p.profile_path ? `tmdb:${p.profile_path}` : null, p.known_for_department ?? null, existing.id);
    return existing.id;
  }
  const id = newId();
  run('INSERT INTO people (id, tmdb_id, name, profile, known_for) VALUES (?, ?, ?, ?, ?)',
    id, p.id, p.name, p.profile_path ? `tmdb:${p.profile_path}` : null, p.known_for_department ?? null);
  return id;
}

function replaceCredits(itemId: string, cast: { person: any; role: string }[], crew: { person: any; role: string }[]) {
  run('DELETE FROM credits WHERE item_id = ?', itemId);
  cast.slice(0, 40).forEach((c, i) => {
    run('INSERT INTO credits (item_id, person_id, kind, role, sort_order) VALUES (?, ?, ?, ?, ?)', itemId, upsertPerson(c.person), 'cast', c.role, i);
  });
  crew.slice(0, 15).forEach((c, i) => {
    run('INSERT INTO credits (item_id, person_id, kind, role, sort_order) VALUES (?, ?, ?, ?, ?)', itemId, upsertPerson(c.person), 'crew', c.role, i);
  });
}

const tmdbImg = (p: string | null | undefined) => (p ? `tmdb:${p}` : undefined);

const JOB_NO: Record<string, string> = {
  Director: 'Regi', Screenplay: 'Manus', Writer: 'Manus', Novel: 'Roman', Creator: 'Skaper', Story: 'Historie',
  Producer: 'Produsent', 'Original Music Composer': 'Musikk', 'Director of Photography': 'Foto',
};

async function resolveMovieId(item: ItemRow): Promise<number | null> {
  if (item.tmdb_id) return item.tmdb_id;
  if (item.imdb_id) {
    const r = await findByExternal(item.imdb_id, 'imdb_id');
    if (r.movie_results[0]) return r.movie_results[0].id;
  }
  let results = await searchMovie(item.title, item.year, lang());
  if (!results.length && item.year) results = await searchMovie(item.title, null, lang());
  if (!results.length) {
    // retry without trailing words such as "Part 2" → "Part Two" issues, or with original title
    const simplified = item.title.replace(/\s+(part|del)\s+\w+$/i, '').trim();
    if (simplified !== item.title) results = await searchMovie(simplified, item.year, lang());
  }
  const best = rankResults(results, item.title, item.year)[0];
  return best?.id ?? null;
}

async function resolveShowId(item: ItemRow): Promise<number | null> {
  if (item.tmdb_id) return item.tmdb_id;
  if (item.tvdb_id) {
    const r = await findByExternal(String(item.tvdb_id), 'tvdb_id');
    if (r.tv_results[0]) return r.tv_results[0].id;
  }
  if (item.imdb_id) {
    const r = await findByExternal(item.imdb_id, 'imdb_id');
    if (r.tv_results[0]) return r.tv_results[0].id;
  }
  let results = await searchTv(item.title, item.year, lang());
  if (!results.length && item.year) results = await searchTv(item.title, null, lang());
  const best = rankResults(results, item.title, item.year)[0];
  return best?.id ?? null;
}

export async function refreshMovie(item: ItemRow, tmdbOverride?: number) {
  if (!tmdbEnabled()) return;
  const id = tmdbOverride ?? (await resolveMovieId(item));
  if (!id) {
    run('UPDATE items SET metadata_at = ? WHERE id = ?', now(), item.id);
    return;
  }
  const d = await movieDetails(id, lang());
  const title: string = d.title || d.original_title || item.title;
  const cast = (d.credits?.cast ?? []).map((c: any) => ({ person: c, role: c.character ?? '' }));
  const crew = (d.credits?.crew ?? [])
    .filter((c: any) => ['Director', 'Screenplay', 'Writer', 'Novel'].includes(c.job))
    .map((c: any) => ({ person: c, role: JOB_NO[c.job] ?? c.job }));
  tx(() => {
    applyFields(item, {
      title,
      original_title: d.original_title !== title ? d.original_title : null,
      sort_title: sortTitle(title).toLowerCase(),
      year: d.release_date ? Number(d.release_date.slice(0, 4)) : item.year,
      overview: d.overview?.trim() || englishFallback(d, 'overview'),
      tagline: d.tagline?.trim() || englishFallback(d, 'tagline'),
      premiere_date: d.release_date || null,
      rating: d.vote_count > 0 ? Math.round(d.vote_average * 10) / 10 : null,
      official_rating: movieCertification(d, country()),
      genres: (d.genres ?? []).map((g: any) => g.name),
      studios: (d.production_companies ?? []).slice(0, 3).map((c: any) => c.name),
      status: d.status ?? null,
      tmdb_id: d.id,
      imdb_id: d.imdb_id ?? d.external_ids?.imdb_id ?? null,
      poster: item.poster?.startsWith('file:') && !tmdbOverride ? undefined : tmdbImg(d.poster_path) ?? null,
      backdrop: item.backdrop?.startsWith('file:') && !tmdbOverride ? undefined : tmdbImg(pickBackdrop(d)) ?? null,
      logo: item.logo?.startsWith('file:') && !tmdbOverride ? undefined : tmdbImg(pickLogo(d.images, lang())) ?? null,
      trailer_url: pickTrailer(d),
      recommendations: (d.recommendations?.results ?? []).slice(0, 20).map((r: any) => `movie:${r.id}`),
    });
    if (!item.runtime && d.runtime) run('UPDATE items SET runtime = ? WHERE id = ?', d.runtime * 60, item.id);
    replaceCredits(item.id, cast, crew);
    run('UPDATE items SET metadata_at = ? WHERE id = ?', now(), item.id);
  });
}

export async function refreshShow(show: ItemRow, tmdbOverride?: number) {
  if (!tmdbEnabled()) return;
  const id = tmdbOverride ?? (await resolveShowId(show));
  if (!id) {
    run("UPDATE items SET metadata_at = ? WHERE show_id = ? OR id = ?", now(), show.id, show.id);
    return;
  }
  const d = await tvDetails(id, lang());
  const title: string = d.name || d.original_name || show.title;
  const cast = (d.aggregate_credits?.cast ?? []).map((c: any) => ({ person: c, role: c.roles?.[0]?.character ?? '' }));
  const crew = (d.created_by ?? []).map((c: any) => ({ person: c, role: 'Skaper' }));
  tx(() => {
    applyFields(show, {
      title,
      original_title: d.original_name !== title ? d.original_name : null,
      sort_title: sortTitle(title).toLowerCase(),
      year: d.first_air_date ? Number(d.first_air_date.slice(0, 4)) : show.year,
      overview: d.overview?.trim() || englishFallback(d, 'overview'),
      tagline: d.tagline?.trim() || englishFallback(d, 'tagline'),
      premiere_date: d.first_air_date || null,
      rating: d.vote_count > 0 ? Math.round(d.vote_average * 10) / 10 : null,
      official_rating: tvCertification(d, country()),
      genres: (d.genres ?? []).map((g: any) => g.name),
      studios: (d.networks ?? []).slice(0, 3).map((c: any) => c.name),
      status: d.status ?? null,
      tmdb_id: d.id,
      imdb_id: d.external_ids?.imdb_id ?? null,
      tvdb_id: d.external_ids?.tvdb_id ?? null,
      poster: show.poster?.startsWith('file:') && !tmdbOverride ? undefined : tmdbImg(d.poster_path) ?? null,
      backdrop: show.backdrop?.startsWith('file:') && !tmdbOverride ? undefined : tmdbImg(pickBackdrop(d)) ?? null,
      logo: show.logo?.startsWith('file:') && !tmdbOverride ? undefined : tmdbImg(pickLogo(d.images, lang())) ?? null,
      trailer_url: pickTrailer(d),
      recommendations: (d.recommendations?.results ?? []).slice(0, 20).map((r: any) => `tv:${r.id}`),
    });
    replaceCredits(show.id, cast, crew);
    run('UPDATE items SET metadata_at = ? WHERE id = ?', now(), show.id);
  });

  const seasons = all<ItemRow>("SELECT * FROM items WHERE parent_id = ? AND type = 'season'", show.id);
  for (const season of seasons) {
    let sd: any;
    try {
      sd = await seasonDetails(id, season.season_number ?? 0, lang());
    } catch (e) {
      if (e instanceof TmdbNotFound) continue;
      throw e;
    }
    const episodes = all<ItemRow>("SELECT * FROM items WHERE parent_id = ? AND type = 'episode'", season.id);
    tx(() => {
      applyFields(season, {
        title: sd.name || season.title,
        overview: sd.overview?.trim() || null,
        premiere_date: sd.air_date || null,
        year: sd.air_date ? Number(sd.air_date.slice(0, 4)) : null,
        rating: sd.vote_average || null,
        poster: season.poster?.startsWith('file:') ? undefined : tmdbImg(sd.poster_path) ?? null,
        tmdb_id: sd.id ?? null,
      });
      run('UPDATE items SET metadata_at = ? WHERE id = ?', now(), season.id);
      for (const ep of episodes) {
        const e = (sd.episodes ?? []).find((x: any) => x.episode_number === ep.episode_number);
        if (!e) {
          run('UPDATE items SET metadata_at = ? WHERE id = ?', now(), ep.id);
          continue;
        }
        let epTitle: string = e.name;
        if (ep.episode_end) {
          const e2 = (sd.episodes ?? []).find((x: any) => x.episode_number === ep.episode_end);
          if (e2?.name) epTitle = `${e.name} / ${e2.name}`;
        }
        // TMDB returns "Episode 3" / "Episode 3" untranslated names in some languages – keep parsed if generic
        applyFields(ep, {
          title: epTitle || ep.title,
          overview: e.overview?.trim() || null,
          premiere_date: e.air_date || null,
          year: e.air_date ? Number(e.air_date.slice(0, 4)) : null,
          rating: e.vote_count > 0 ? Math.round(e.vote_average * 10) / 10 : null,
          thumb: tmdbImg(e.still_path) ?? null,
          tmdb_id: e.id ?? null,
        });
        if (!ep.runtime && e.runtime) run('UPDATE items SET runtime = ? WHERE id = ?', e.runtime * 60, ep.id);
        const guests = (e.guest_stars ?? []).slice(0, 10).map((c: any) => ({ person: c, role: c.character ?? '' }));
        const epCrew = (e.crew ?? []).filter((c: any) => ['Director', 'Writer'].includes(c.job)).map((c: any) => ({ person: c, role: JOB_NO[c.job] ?? c.job }));
        if (guests.length || epCrew.length) replaceCredits(ep.id, guests, epCrew);
        run('UPDATE items SET metadata_at = ? WHERE id = ?', now(), ep.id);
      }
    });
  }
}

export async function refreshItem(itemId: string, tmdbOverride?: number) {
  const item = get<ItemRow>('SELECT * FROM items WHERE id = ?', itemId);
  if (!item) return;
  if (item.type === 'movie') return refreshMovie(item, tmdbOverride);
  const showId = item.type === 'show' ? item.id : item.show_id;
  const show = get<ItemRow>('SELECT * FROM items WHERE id = ?', showId!);
  if (show) return refreshShow(show, item.type === 'show' ? tmdbOverride : undefined);
}

/** Change the match of an item: forget old ids and artwork, then refresh with the chosen TMDB id. */
export async function identifyItem(itemId: string, tmdbId: number) {
  const item = get<ItemRow>('SELECT * FROM items WHERE id = ?', itemId);
  if (!item || (item.type !== 'movie' && item.type !== 'show')) throw new Error('Kan bare identifisere filmer og serier');
  run(
    "UPDATE items SET tmdb_id = ?, imdb_id = NULL, tvdb_id = NULL, logo = CASE WHEN logo LIKE 'file:%' THEN logo ELSE NULL END WHERE id = ?",
    tmdbId, item.id,
  );
  // Locked title from a previous wrong match should not survive an explicit re-identify
  const locked = json<string[]>(item.locked_fields, []).filter((f) => !['title', 'overview', 'year', 'genres'].includes(f));
  run('UPDATE items SET locked_fields = ? WHERE id = ?', JSON.stringify(locked), item.id);
  const fresh = get<ItemRow>('SELECT * FROM items WHERE id = ?', item.id)!;
  if (item.type === 'movie') await refreshMovie(fresh, tmdbId);
  else await refreshShow(fresh, tmdbId);
}

export async function identifySearch(itemId: string, query: string, year: number | null) {
  const item = get<ItemRow>('SELECT * FROM items WHERE id = ?', itemId);
  if (!item) throw new Error('Ikke funnet');
  const q = query.trim();
  // Allow pasting a TMDB / IMDb id or URL directly
  const tmdbUrl = q.match(/themoviedb\.org\/(movie|tv)\/(\d+)/);
  const imdb = q.match(/(tt\d{6,9})/);
  let results: any[] = [];
  const type = item.type === 'movie' ? 'movie' : 'tv';
  if (tmdbUrl || /^\d+$/.test(q)) {
    const id = Number(tmdbUrl ? tmdbUrl[2] : q);
    try {
      const d = type === 'movie' ? await movieDetails(id, lang()) : await tvDetails(id, lang());
      results = [d];
    } catch {
      results = [];
    }
  } else if (imdb) {
    const r = await findByExternal(imdb[1]!, 'imdb_id');
    results = type === 'movie' ? r.movie_results : r.tv_results;
  } else {
    results = type === 'movie' ? await searchMovie(q || item.title, year, lang()) : await searchTv(q || item.title, year, lang());
  }
  return results.slice(0, 20).map((r) => {
    const date: string | undefined = r.release_date || r.first_air_date;
    return {
      tmdbId: r.id,
      title: r.title || r.name,
      originalTitle: r.original_title || r.original_name || null,
      year: date ? Number(date.slice(0, 4)) : null,
      overview: r.overview || null,
      posterUrl: r.poster_path ? `${TMDB_IMAGE_BASE}w185${r.poster_path}` : null,
      type: item.type,
    };
  });
}

export async function refreshLibraryMetadata(libraryId: string, full: boolean, progress: Progress, opts: { retryUnmatched?: boolean } = {}) {
  if (!tmdbEnabled()) return;
  // Not full: new items, plus items without a TMDB match – those are retried right away when asked
  // (e.g. the TMDB key was just added) and otherwise at most once a day.
  const cutoff = opts.retryUnmatched ? '9999' : new Date(Date.now() - 24 * 3600_000).toISOString();
  const movies = all<ItemRow>(
    `SELECT * FROM items WHERE library_id = ? AND type = 'movie' ${full ? '' : 'AND (metadata_at IS NULL OR (tmdb_id IS NULL AND metadata_at < ?))'}`,
    ...(full ? [libraryId] : [libraryId, cutoff]),
  );
  const shows = all<ItemRow>(
    `SELECT * FROM items s WHERE s.library_id = ? AND s.type = 'show' ${full ? '' : `AND (s.metadata_at IS NULL OR (s.tmdb_id IS NULL AND s.metadata_at < ?) OR EXISTS (SELECT 1 FROM items c WHERE c.show_id = s.id AND c.metadata_at IS NULL))`}`,
    ...(full ? [libraryId] : [libraryId, cutoff]),
  );
  const jobs: (() => Promise<void>)[] = [
    ...movies.map((m) => () => refreshMovie(m)),
    ...shows.map((s) => () => refreshShow(s)),
  ];
  let done = 0;
  await pool(jobs, 3, async (job) => {
    try {
      await job();
    } catch (e: any) {
      console.warn('[metadata]', e?.message ?? e);
    }
    done++;
    progress(done / jobs.length);
  });
}

export async function ensurePersonDetails(personId: string) {
  const p = get<{ id: string; tmdb_id: number | null; fetched_at: string | null }>('SELECT id, tmdb_id, fetched_at FROM people WHERE id = ?', personId);
  if (!p || !p.tmdb_id || p.fetched_at || !tmdbEnabled()) return;
  try {
    const d = await personDetails(p.tmdb_id, lang());
    let bio: string | null = d.biography?.trim() || null;
    if (!bio && !lang().startsWith('en')) {
      const en = await personDetails(p.tmdb_id, 'en-US');
      bio = en.biography?.trim() || null;
    }
    run(
      'UPDATE people SET biography = ?, birthday = ?, deathday = ?, place_of_birth = ?, known_for = COALESCE(?, known_for), profile = COALESCE(?, profile), fetched_at = ? WHERE id = ?',
      bio, d.birthday ?? null, d.deathday ?? null, d.place_of_birth ?? null, d.known_for_department ?? null,
      d.profile_path ? `tmdb:${d.profile_path}` : null, now(), personId,
    );
  } catch (e: any) {
    console.warn('[person]', e?.message);
  }
}

/** Match every library again (new + unmatched items) – used when the TMDB key is added or changed. */
export async function queueMetadataRetry(reason = 'TMDB-nøkkel lagt inn') {
  const { enqueue } = await import('../tasks.js');
  for (const lib of all<{ id: string; name: string }>('SELECT id, name FROM libraries')) {
    enqueue('scan', 'metadata', `Henter metadata for ${lib.name} (${reason})`,
      (p) => refreshLibraryMetadata(lib.id, false, p, { retryUnmatched: true }), `metadata-retry:${lib.id}`);
  }
}
