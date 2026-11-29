import { useCallback, useEffect, useRef, useState } from 'react';
import { Link, useParams, useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { Genre, ItemSummary, ItemType, SortKey } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { EmptyState, ErrorState, PageLoader, Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { LibraryMenu } from '../components/LibraryMenu';
import { MediaCard } from '../components/MediaCard';
import { Menu } from '../components/Menu';
import { PageHeader, posterVars, usePosterSize } from '../components/PageHeader';
import { useShellData } from '../components/ShellData';
import { Shelf } from '../components/Shelf';
import { errorMessage, useDocumentTitle, useIntersection } from '../utils/hooks';
import { recentlyAired } from './HomePage';
import { readLocal, writeLocal } from '../utils/storage';
import { getWebPrefs } from '../utils/webPrefs';

const PAGE = 60;

const SORTS: { key: SortKey; label: string; order: 'asc' | 'desc' }[] = [
  { key: 'title', label: 'Tittel', order: 'asc' },
  { key: 'added', label: 'Dato lagt til', order: 'desc' },
  { key: 'year', label: 'Utgivelsesår', order: 'desc' },
  { key: 'rating', label: 'Vurdering', order: 'desc' },
  { key: 'played', label: 'Sist sett', order: 'desc' },
  { key: 'random', label: 'Tilfeldig', order: 'asc' },
];

type Tab = 'recommended' | 'library' | 'categories';
const TABS: { id: Tab; label: string }[] = [
  { id: 'recommended', label: 'Anbefalt' },
  { id: 'library', label: 'Bibliotek' },
  { id: 'categories', label: 'Kategorier' },
];
const FILTER_KEYS = ['genre', 'sort', 'order', 'unplayed', 'favorite'];

/** `/library/:id` */
export function LibraryRoute() {
  const { id = '' } = useParams();
  return <LibraryPage key={id} libraryId={id} />;
}

/** A single library (`libraryId`) or all libraries of a kind (`/movies`, `/shows`). */
export function LibraryPage({ libraryId, kind }: { libraryId?: string; kind?: 'movie' | 'show' }) {
  const { system } = useAuth();
  const { libraries } = useShellData();
  const [params, setParams] = useSearchParams();
  const lib = libraryId ? libraries?.find((l) => l.id === libraryId) : undefined;
  const type: 'movie' | 'show' = lib ? (lib.type === 'movies' ? 'movie' : 'show') : kind ?? 'movie';
  const title = lib?.name ?? (libraryId ? '' : type === 'movie' ? 'Filmer' : 'Serier');
  useDocumentTitle(title || 'Bibliotek');
  const [size, setSize] = usePosterSize();

  const explicitTab = params.get('tab') as Tab | null;
  // Skjold Web › Generelt «Husk valgt fane»: reopen the tab last used for this library
  const tabKey = `skjold.libTab.${libraryId ?? kind ?? 'movie'}`;
  const remembered = getWebPrefs().rememberTab ? readLocal<Tab | null>(tabKey, null) : null;
  const tab: Tab =
    explicitTab && TABS.some((t) => t.id === explicitTab)
      ? explicitTab
      : FILTER_KEYS.some((k) => params.has(k))
        ? 'library'
        : remembered && TABS.some((t) => t.id === remembered)
          ? remembered
          : 'recommended';

  const setTab = (next: Tab) => {
    if (getWebPrefs().rememberTab) writeLocal(tabKey, next);
    const sp = new URLSearchParams(params);
    sp.set('tab', next);
    if (next !== 'library') FILTER_KEYS.forEach((k) => sp.delete(k));
    setParams(sp, { replace: true });
  };

  if (libraryId && libraries && !lib) {
    return (
      <div className="page page--padded-top">
        <EmptyState icon="library" title="Biblioteket finnes ikke" action={<Link to="/" className="btn btn--primary" data-nav>Til forsiden</Link>} />
      </div>
    );
  }
  if (libraryId && !lib) return <PageLoader />;

  const sameType = libraries?.filter((l) => l.type === (type === 'movie' ? 'movies' : 'shows')).length ?? 0;

  return (
    <div className="library" style={posterVars(size)}>
      <PageHeader
        className="page"
        title={title}
        subtitle={lib ? system?.name || 'Skjold' : 'Alle biblioteker'}
        menu={<LibraryMenu library={lib} />}
        tabs={TABS}
        tab={tab}
        onTab={setTab}
        size={size}
        onSize={setSize}
        onGrid={() => setTab('library')}
        gridActive={tab === 'library'}
        gridLabel="Vis hele biblioteket"
      />

      {tab === 'recommended' && <Recommended type={type} libraryId={libraryId} filterShows={sameType > 1} />}
      {tab === 'library' && <LibraryGrid type={type} libraryId={libraryId} title={title} />}
      {tab === 'categories' && <Categories type={type} libraryId={libraryId} onPick={(g) => setParams({ tab: 'library', genre: g }, { replace: false })} />}
    </div>
  );
}

/* ───────────────────────────── Anbefalt */

interface Row {
  key: string;
  title: string;
  items: ItemSummary[];
  seeAll?: string;
}

function Recommended({ type, libraryId, filterShows }: { type: 'movie' | 'show'; libraryId?: string; filterShows: boolean }) {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const ctrl = new AbortController();
    const q = { libraryId, type: type as ItemType, limit: 30 };
    const base = `?tab=library`;
    let showIds: Promise<Set<string> | undefined> | null = null;
    const libraryShows = () =>
      (showIds ??=
        libraryId && filterShows ? api.items({ libraryId, type: 'show', limit: 500 }, ctrl.signal).then((r) => new Set(r.items.map((s) => s.id))) : Promise.resolve(undefined));

    const continueRow = async (): Promise<ItemSummary[]> => {
      if (type === 'movie') {
        const res = await api.items({ ...q, sort: 'played', order: 'desc', limit: 60 }, ctrl.signal);
        return res.items.filter((i) => i.userData.progress > 0.005 && !i.userData.played);
      }
      const home = await api.home();
      const seen = new Set<string>();
      let eps = [...home.continueWatching, ...home.nextUp].filter((i) => i.type === 'episode' && !seen.has(i.showId ?? i.id) && seen.add(i.showId ?? i.id));
      const ids = await libraryShows();
      if (ids) eps = eps.filter((e) => e.showId && ids.has(e.showId));
      return eps;
    };

    const genreRows = async (): Promise<Row[]> => {
      const genres = await api.genres(type, libraryId);
      const top = [...genres].sort((a, b) => b.count - a.count).filter((g) => g.count >= 2).slice(0, 4);
      const res = await Promise.all(top.map((g) => api.items({ ...q, genre: g.name, sort: 'random' }, ctrl.signal)));
      return top.map((g, i) => ({ key: `genre-${g.name}`, title: g.name, items: res[i].items, seeAll: `${base}&genre=${encodeURIComponent(g.name)}` }));
    };

    const defs: { key: string; title: string; load: () => Promise<ItemSummary[]>; seeAll?: string }[] = [
      { key: 'continue', title: 'Fortsett å se', load: continueRow },
      ...(type === 'show' ? [{ key: 'aired', title: 'Nylig sendte episoder', load: async () => recentlyAired(ctrl.signal, await libraryShows()) }] : []),
      { key: 'recent', title: 'Nylig lagt til', load: async () => (await api.items({ ...q, sort: 'added', order: 'desc' }, ctrl.signal)).items, seeAll: `${base}&sort=added` },
      {
        key: 'top',
        title: 'Høyest vurdert',
        load: async () => (await api.items({ ...q, sort: 'rating', order: 'desc' }, ctrl.signal)).items.filter((i) => (i.rating ?? 0) > 0),
        seeAll: `${base}&sort=rating`,
      },
    ];

    setRows(null);
    setError(null);
    Promise.allSettled([Promise.all(defs.map((d) => d.load().catch(() => [] as ItemSummary[]))), genreRows()]).then(([fixed, genres]) => {
      if (ctrl.signal.aborted) return;
      const out: Row[] = [];
      if (fixed.status === 'fulfilled') fixed.value.forEach((items, i) => items.length && out.push({ ...defs[i], items }));
      if (genres.status === 'fulfilled') out.push(...genres.value.filter((r) => r.items.length));
      if (!out.length && fixed.status === 'rejected') setError(errorMessage(fixed.reason));
      setRows(out);
    });
    return () => ctrl.abort();
  }, [type, libraryId, filterShows]);

  if (error) return <div className="page"><ErrorState error={error} /></div>;
  if (!rows) return <PageLoader />;
  if (!rows.length)
    return (
      <div className="page">
        <EmptyState icon={type === 'movie' ? 'film' : 'tv'} title="Ingenting her ennå">
          Biblioteket er tomt eller blir fortsatt skannet.
        </EmptyState>
      </div>
    );

  return (
    <div className="shelves">
      {rows.map((row) => (
        <Shelf key={row.key} title={row.title} seeAll={row.seeAll}>
          {row.items.map((it) => (
            <MediaCard key={it.id} item={it} />
          ))}
        </Shelf>
      ))}
    </div>
  );
}

/* ───────────────────────────── Bibliotek (grid with filter/sort bar) */

function LibraryGrid({ type, libraryId, title }: { type: 'movie' | 'show'; libraryId?: string; title: string }) {
  const [params, setParams] = useSearchParams();
  const genre = params.get('genre') ?? '';
  const sort = (params.get('sort') as SortKey | null) ?? 'title';
  const sortDef = SORTS.find((s) => s.key === sort) ?? SORTS[0];
  const order = (params.get('order') as 'asc' | 'desc' | null) ?? sortDef.order;
  const unplayed = params.get('unplayed') === '1';
  const favorite = params.get('favorite') === '1';

  const [genres, setGenres] = useState<Genre[]>([]);
  const [items, setItems] = useState<ItemSummary[]>([]);
  const [total, setTotal] = useState<number | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const reqId = useRef(0);

  useEffect(() => {
    api.genres(type, libraryId).then(setGenres).catch(() => setGenres([]));
  }, [type, libraryId]);

  const load = useCallback(
    async (offset: number) => {
      const id = ++reqId.current;
      setLoading(true);
      setError(null);
      try {
        const res = await api.items({ type, genre: genre || undefined, sort, order, unplayed, favorite, libraryId, limit: PAGE, offset });
        if (id !== reqId.current) return;
        setItems((prev) => (offset === 0 ? res.items : [...prev, ...res.items]));
        setTotal(res.total);
      } catch (e) {
        if (id !== reqId.current) return;
        setError(errorMessage(e));
      } finally {
        if (id === reqId.current) setLoading(false);
      }
    },
    [type, genre, sort, order, unplayed, favorite, libraryId],
  );

  useEffect(() => {
    setItems([]);
    setTotal(null);
    void load(0);
  }, [load]);

  const hasMore = total != null && items.length < total;
  const sentinel = useIntersection(() => {
    if (!loading && hasMore && !error) void load(items.length);
  }, hasMore && !loading);

  const update = (patch: Record<string, string | null>) => {
    const next = new URLSearchParams(params);
    next.set('tab', 'library');
    for (const [k, v] of Object.entries(patch)) {
      if (v == null || v === '') next.delete(k);
      else next.set(k, v);
    }
    setParams(next, { replace: true });
  };

  const filterLabel = unplayed ? 'Usett' : favorite ? 'Favoritter' : 'Alle';

  return (
    <div className="page lib-grid">
      <div className="lib-toolbar" role="toolbar" aria-label="Filtre og sortering">
        <Menu
          label="Filter"
          align="left"
          tooltip={false}
          buttonClassName="dropdown"
          trigger={
            <>
              {filterLabel}
              <Icon name="caretDown" size={16} />
            </>
          }
          items={[
            { label: 'Alle', checked: !unplayed && !favorite, onSelect: () => update({ unplayed: null, favorite: null }) },
            { label: 'Usett', checked: unplayed, onSelect: () => update({ unplayed: '1', favorite: null }) },
            { label: 'Favoritter', checked: favorite, onSelect: () => update({ favorite: '1', unplayed: null }) },
          ]}
        />
        {genres.length > 0 && (
          <Menu
            label="Sjanger"
            align="left"
            tooltip={false}
            buttonClassName={`dropdown ${genre ? 'is-set' : ''}`}
            trigger={
              <>
                {genre || 'Alle sjangre'}
                <Icon name="caretDown" size={16} />
              </>
            }
            items={[
              { label: 'Alle sjangre', checked: !genre, onSelect: () => update({ genre: null }) },
              ...genres.map((g) => ({ label: `${g.name} (${g.count})`, checked: genre === g.name, onSelect: () => update({ genre: g.name }) })),
            ]}
          />
        )}
        <Menu
          label="Sorter"
          align="left"
          tooltip={false}
          buttonClassName="dropdown"
          trigger={
            <>
              Etter {sortDef.label.toLowerCase()}
              <Icon name="caretDown" size={16} />
            </>
          }
          items={SORTS.map((s) => ({ label: s.label, checked: s.key === sort, onSelect: () => update({ sort: s.key === 'title' ? null : s.key, order: null }) }))}
        />
        {sort !== 'random' && (
          <button
            className="phead__icon"
            onClick={() => update({ order: order === 'asc' ? 'desc' : 'asc' })}
            aria-label={order === 'asc' ? 'Stigende rekkefølge' : 'Synkende rekkefølge'}
            title={order === 'asc' ? 'Stigende' : 'Synkende'}
            data-nav
          >
            <Icon name="sort" size={18} style={{ transform: order === 'asc' ? undefined : 'scaleY(-1)' }} />
          </button>
        )}
        {(genre || unplayed || favorite) && (
          <button className="lib-toolbar__clear" onClick={() => update({ genre: null, unplayed: null, favorite: null })} data-nav>
            Nullstill
          </button>
        )}
        {total != null && <span className="lib-toolbar__count">{total.toLocaleString('nb-NO')}</span>}
      </div>

      {items.length === 0 && loading && <PageLoader />}
      {items.length === 0 && error && <ErrorState error={error} onRetry={() => load(0)} />}
      {items.length === 0 && !loading && !error && total === 0 && (
        <EmptyState icon={type === 'movie' ? 'film' : 'tv'} title="Ingen treff">
          {genre || unplayed || favorite ? 'Prøv å fjerne noen filtre.' : `Ingen titler i ${title || 'biblioteket'} ennå.`}
        </EmptyState>
      )}

      {items.length > 0 && (
        <div className="poster-grid">
          {items.map((it) => (
            <MediaCard key={it.id} item={it} />
          ))}
        </div>
      )}
      <div ref={sentinel} className="grid-sentinel">
        {loading && items.length > 0 && <Spinner />}
        {error && items.length > 0 && (
          <button className="btn btn--secondary" onClick={() => load(items.length)}>
            Last flere
          </button>
        )}
      </div>
    </div>
  );
}

/* ───────────────────────────── Kategorier */

function Categories({ type, libraryId, onPick }: { type: 'movie' | 'show'; libraryId?: string; onPick: (genre: string) => void }) {
  const [genres, setGenres] = useState<Genre[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    setGenres(null);
    api
      .genres(type, libraryId)
      .then(setGenres)
      .catch((e) => setError(errorMessage(e)));
  }, [type, libraryId]);

  if (error) return <div className="page"><ErrorState error={error} /></div>;
  if (!genres) return <PageLoader />;
  if (!genres.length)
    return (
      <div className="page">
        <EmptyState icon="tag" title="Ingen sjangre ennå">
          Sjangre hentes fra metadata. Legg inn en TMDB-nøkkel for å få dem automatisk.
        </EmptyState>
      </div>
    );
  return (
    <div className="page">
      <div className="genre-grid">
        {genres.map((g) => (
          <button key={g.name} className="genre-tile" onClick={() => onPick(g.name)} data-nav aria-label={`${g.name}, ${g.count} titler`}>
            <Img src={g.backdropUrl} title={g.name} width={640} showTitle={false} />
            <span className="genre-tile__scrim" aria-hidden />
            <span className="genre-tile__text" aria-hidden>
              <span className="genre-tile__name">{g.name}</span>
              <span className="genre-tile__count">
                {g.count} {g.count === 1 ? 'tittel' : 'titler'}
              </span>
            </span>
          </button>
        ))}
      </div>
    </div>
  );
}
