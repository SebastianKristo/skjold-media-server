import { useEffect, useState, type ReactNode } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { HomeRow, ItemSummary, Library, PlaybackSession } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { Banner } from '../components/Banner';
import { EmptyState, ErrorState, PageLoader } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { MediaCard } from '../components/MediaCard';
import { PageHeader, posterVars, usePosterSize } from '../components/PageHeader';
import { libraryHref, useShellData } from '../components/ShellData';
import { Shelf } from '../components/Shelf';
import { episodeCode, formatRelative, itemHref } from '../utils/format';
import { useAsync, useDocumentTitle } from '../utils/hooks';
import { readLocal, writeLocal } from '../utils/storage';

type Tab = 'home' | 'activity';
const TABS: { id: Tab; label: string }[] = [
  { id: 'home', label: 'Hjem' },
  { id: 'activity', label: 'Aktivitet' },
];
const WRAP_KEY = 'skjold.homeGrid';

const isoDay = (d: Date) => d.toISOString().slice(0, 10);

/** «Fortsett å se» = in-progress items + next episodes (one per show), newest first – like Plex' On Deck. */
function continueItems(cw: ItemSummary[], next: ItemSummary[]): ItemSummary[] {
  const seen = new Set<string>();
  const out: ItemSummary[] = [];
  for (const it of [...cw, ...next]) {
    const key = it.type === 'episode' ? it.showId ?? it.id : it.id;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(it);
  }
  return out;
}

/** Episodes aired in the last 30 days (GET /api/calendar), newest first; falls back to recently added episodes. */
export async function recentlyAired(signal?: AbortSignal, showIds?: Set<string>): Promise<ItemSummary[]> {
  const to = new Date();
  const from = new Date(Date.now() - 30 * 86400_000);
  let eps: ItemSummary[];
  try {
    const cal = await api.calendar(isoDay(from), isoDay(to), undefined, signal);
    // library episodes only – Sonarr/Radarr entries (docs/ARR.md) are upcoming releases, not playable items
    eps = cal.days.flatMap((d) => d.items).filter((i) => !(i as { source?: string }).source || (i as { source?: string }).source === 'library').reverse();
  } catch (e) {
    if ((e as Error).name === 'AbortError') throw e;
    eps = (await api.items({ type: 'episode', sort: 'added', order: 'desc', limit: 30 }, signal)).items;
  }
  if (showIds) eps = eps.filter((e) => e.showId && showIds.has(e.showId));
  return eps.slice(0, 40);
}

export function HomePage() {
  const [params, setParams] = useSearchParams();
  const tab: Tab = params.get('tab') === 'activity' ? 'activity' : 'home';
  const [size, setSize] = usePosterSize();
  const [wrap, setWrap] = useState<boolean>(() => readLocal(WRAP_KEY, false));
  useDocumentTitle(tab === 'activity' ? 'Aktivitet' : 'Hjem');

  return (
    <div className="home" style={posterVars(size)}>
      <PageHeader
        className="page"
        title="Hjem"
        tabs={TABS}
        tab={tab}
        onTab={(t) => setParams(t === 'home' ? {} : { tab: t }, { replace: true })}
        size={size}
        onSize={setSize}
        onGrid={() =>
          setWrap((w) => {
            writeLocal(WRAP_KEY, !w);
            return !w;
          })
        }
        gridActive={wrap}
        gridLabel={wrap ? 'Vis som rader' : 'Vis som rutenett'}
      />
      {tab === 'home' ? <HomeHubs wrap={wrap} /> : <ActivityTab />}
    </div>
  );
}

interface Hub {
  key: string;
  kind?: 'movies' | 'shows';
  title: string;
  items: ItemSummary[];
  seeAll?: string;
}

/**
 * Hjem-seksjoner (Administrer › Biblioteker): the server sends the enabled sections in order (`sectionOrder`) and has
 * already removed disabled rows. «Neste episode» is merged into «Fortsett å se» here.
 */
function orderBlocks(order: string[] | undefined, blocks: { continueWatching: ReactNode; recentMovies: ReactNode[]; recentShows: ReactNode[]; rows: ReactNode[] }, rows: HomeRow[]): ReactNode[] {
  const ord = order ?? ['continueWatching', 'recentMovies', 'recentShows', ...rows.map((r) => r.reason)];
  const out: ReactNode[] = [];
  let cw = false;
  const used = new Set<number>();
  for (const id of ord) {
    if (id === 'continueWatching' || id === 'nextUp') {
      if (!cw) out.push(blocks.continueWatching);
      cw = true;
    } else if (id === 'recentMovies') out.push(...blocks.recentMovies);
    else if (id === 'recentShows') out.push(...blocks.recentShows);
    else
      rows.forEach((r, i) => {
        if (r.reason === id && !used.has(i)) {
          used.add(i);
          out.push(blocks.rows[i]);
        }
      });
  }
  rows.forEach((r, i) => !used.has(i) && !ord.includes(r.reason) && out.push(blocks.rows[i]));
  return out;
}

function HomeHubs({ wrap }: { wrap: boolean }) {
  const { user, system } = useAuth();
  const { libraries } = useShellData();
  const { data, error, loading, reload } = useAsync(() => api.home(), []);
  const [libRows, setLibRows] = useState<Hub[] | null>(null);
  const [aired, setAired] = useState<ItemSummary[]>([]);
  const [tmdbMissing, setTmdbMissing] = useState(false);
  const jellyfin = system?.engine?.mode === 'jellyfin';

  useEffect(() => {
    // Jellyfin fetches metadata itself – the TMDB key only matters for the builtin engine.
    if (!user?.isAdmin || jellyfin) return setTmdbMissing(false);
    api
      .settings()
      .then((s) => setTmdbMissing(!s.tmdbApiKey?.trim()))
      .catch(() => undefined);
  }, [user?.isAdmin, jellyfin]);

  useEffect(() => {
    if (!libraries) return;
    const ctrl = new AbortController();
    Promise.all(
      libraries.map(async (lib: Library): Promise<Hub> => {
        const res = await api.items({ libraryId: lib.id, type: lib.type === 'shows' ? 'show' : 'movie', sort: 'added', order: 'desc', limit: 30 }, ctrl.signal).catch(() => ({ items: [] as ItemSummary[], total: 0 }));
        return { key: `lib-${lib.id}`, kind: lib.type, title: `Nylig lagt til i ${lib.name}`, items: res.items, seeAll: `${libraryHref(lib, 'library')}&sort=added` };
      }),
    ).then((rows) => !ctrl.signal.aborted && setLibRows(rows));
    if (libraries.some((l) => l.type === 'shows')) recentlyAired(ctrl.signal).then(setAired, () => setAired([]));
    return () => ctrl.abort();
  }, [libraries]);

  if (loading && !data) return <PageLoader />;
  if (error) return <div className="page"><ErrorState error={error} onRetry={reload} /></div>;
  if (!data) return null;

  const cont = continueItems(data.continueWatching, data.nextUp);
  const rows: HomeRow[] = data.rows.filter((r) => r.items.length);
  const empty = !cont.length && !rows.length && !(libRows ?? []).some((r) => r.items.length) && !data.recentMovies.length && !data.recentShows.length;

  if (empty && libRows) {
    return (
      <div className="page">
        <EmptyState
          icon="library"
          title="Biblioteket er tomt"
          action={
            user?.isAdmin ? (
              <Link to="/admin/biblioteker/biblioteker" className="btn btn--primary" data-nav>
                Legg til bibliotek
              </Link>
            ) : undefined
          }
        >
          {user?.isAdmin ? 'Legg til en mappe med filmer eller serier for å komme i gang.' : 'Ingen filmer eller serier er lagt til ennå.'}
        </EmptyState>
      </div>
    );
  }

  return (
    <div className="shelves">
      {tmdbMissing && (
        <div className="page home__banner">
          <Banner
            id="tmdb"
            icon="sparkles"
            title="Få plakater, beskrivelser og skuespillere"
            text="Legg inn en gratis TMDB-nøkkel, så henter Skjold metadata automatisk."
            cta="Legg inn nøkkel"
            to="/admin/integrasjoner/leverandorer"
          />
        </div>
      )}
      {orderBlocks(data.sectionOrder, {
        continueWatching: cont.length > 0 && (
          <Shelf key="cw" title="Fortsett å se" wrap={wrap}>
            {cont.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        ),
        // Hjem-seksjoner (admin): «Nylig lagt til – filmer / serier» switch the per-library rows of that type
        recentMovies: (libRows ?? []).filter((r) => r.items.length && r.kind === 'movies').map((r) => (
          <Shelf key={r.key} title={r.title} seeAll={r.seeAll} wrap={wrap}>
            {r.items.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        )),
        recentShows: [
          ...(libRows ?? []).filter((r) => r.items.length && r.kind === 'shows').map((r) => (
            <Shelf key={r.key} title={r.title} seeAll={r.seeAll} wrap={wrap}>
              {r.items.map((it) => (
                <MediaCard key={it.id} item={it} />
              ))}
            </Shelf>
          )),
          aired.length > 0 && (
            <Shelf key="aired" title="Nylig sendte episoder" wrap={wrap}>
              {aired.map((it) => (
                <MediaCard key={it.id} item={it} />
              ))}
            </Shelf>
          ),
        ],
        rows: rows.map((row) => (
          <Shelf key={`${row.reason}-${row.title}`} title={row.title} seeAll={row.reason === 'favorites' ? '/favorites' : undefined} wrap={wrap}>
            {row.items.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        )),
      }, rows)}
    </div>
  );
}

/* ───────────────────────────── Aktivitet: what's playing, recently watched and recently added on this server */

function ActivityTab() {
  const { user } = useAuth();
  const watched = useAsync((signal) => api.items({ type: ['movie', 'episode'], sort: 'played', order: 'desc', limit: 40 }, signal), []);
  const added = useAsync((signal) => api.items({ type: ['movie', 'episode'], sort: 'added', order: 'desc', limit: 30 }, signal), []);
  const [sessions, setSessions] = useState<PlaybackSession[] | null>(null);
  useEffect(() => {
    if (user?.isAdmin) api.sessions().then(setSessions, () => setSessions([]));
  }, [user?.isAdmin]);

  const plays = (watched.data?.items ?? []).filter((i) => i.userData.lastPlayedAt).sort((a, b) => (b.userData.lastPlayedAt! > a.userData.lastPlayedAt! ? 1 : -1));
  const playing = (sessions ?? []).filter((s) => s.active !== false);

  if ((watched.loading && !watched.data) || (added.loading && !added.data)) return <PageLoader />;
  if (watched.error && added.error) return <div className="page"><ErrorState error={watched.error} onRetry={watched.reload} /></div>;

  return (
    <div className="page activity-page">
      {user?.isAdmin && (
        <ActivitySection title="Spilles nå" empty="Ingen spiller noe akkurat nå." wide>
          {playing.map((s) => (
            <Link key={s.id} to={`/item/${encodeURIComponent(s.itemId)}`} className="act-row" data-nav>
              <span className="act-row__icon">
                <Icon name="play" size={16} />
              </span>
              <span className="act-row__main">
                <span className="act-row__title">{s.title ?? 'Ukjent'}</span>
                <span className="act-row__sub">{[s.user, s.device].filter(Boolean).join(' · ')}</span>
              </span>
              <span className="act-row__time">{s.method === 'direct' ? 'Direkte' : s.method === 'remux' ? 'Remux' : 'Omkoding'}</span>
            </Link>
          ))}
        </ActivitySection>
      )}
      <ActivitySection title="Nylig sett" empty="Du har ikke sett noe ennå.">
        {plays.map((it) => (
          <ActivityItem key={it.id} item={it} when={formatRelative(it.userData.lastPlayedAt)} verb={it.userData.played ? 'Sett' : 'Påbegynt'} />
        ))}
      </ActivitySection>
      <ActivitySection title="Nylig lagt til" empty="Ingenting er lagt til ennå.">
        {(added.data?.items ?? []).map((it) => (
          <ActivityItem key={it.id} item={it} when={formatRelative(it.addedAt)} verb="Lagt til" />
        ))}
      </ActivitySection>
    </div>
  );
}

function ActivitySection({ title, empty, children, wide }: { title: string; empty: string; children: ReactNode[]; wide?: boolean }) {
  return (
    <section className={`act-section ${wide ? 'act-section--wide' : ''}`}>
      <h2 className="shelf__title">{title}</h2>
      {children.length ? <div className="act-list">{children}</div> : <p className="muted act-empty">{empty}</p>}
    </section>
  );
}

function ActivityItem({ item, when, verb }: { item: ItemSummary; when: string | null; verb: string }) {
  const title = item.type === 'episode' ? item.showTitle ?? item.title : item.title;
  const sub = item.type === 'episode' ? [item.title, episodeCode(item)].filter(Boolean).join(' · ') : item.year ? String(item.year) : '';
  return (
    <Link to={itemHref(item)} className="act-row" data-nav>
      <span className="act-row__art">
        <Img src={item.posterUrl ?? item.thumbUrl} title={title} width={92} showTitle={false} />
      </span>
      <span className="act-row__main">
        <span className="act-row__title">{title}</span>
        {sub && <span className="act-row__sub">{sub}</span>}
      </span>
      <span className="act-row__time">
        {verb}
        {when ? ` ${when}` : ''}
      </span>
    </Link>
  );
}
