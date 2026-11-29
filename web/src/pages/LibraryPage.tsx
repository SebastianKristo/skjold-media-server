import { useCallback, useEffect, useRef, useState, type CSSProperties } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { Genre, ItemSummary, ItemType, SortKey } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { EmptyState, ErrorState, PageLoader, Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { MediaCard } from '../components/MediaCard';
import { Menu } from '../components/Menu';
import { useShellData } from '../components/ShellData';
import { Shelf } from '../components/Shelf';
import { useToast } from '../components/Toast';
import { formatRemaining } from '../utils/format';
import { errorMessage, useDocumentTitle, useIntersection } from '../utils/hooks';
import { readLocal, writeLocal } from '../utils/storage';

const PAGE = 60;

const SORTS: { key: SortKey; label: string; order: 'asc' | 'desc' }[] = [
  { key: 'title', label: 'Tittel', order: 'asc' },
  { key: 'added', label: 'Nylig lagt til', order: 'desc' },
  { key: 'year', label: 'Utgivelsesår', order: 'desc' },
  { key: 'rating', label: 'Vurdering', order: 'desc' },
  { key: 'played', label: 'Nylig sett', order: 'desc' },
  { key: 'random', label: 'Tilfeldig', order: 'asc' },
];

type Tab = 'recommended' | 'library' | 'categories';
const TABS: { id: Tab; label: string }[] = [
  { id: 'recommended', label: 'Anbefalt' },
  { id: 'library', label: 'Bibliotek' },
  { id: 'categories', label: 'Kategorier' },
];
const FILTER_KEYS = ['genre', 'sort', 'order', 'unplayed', 'favorite'];

const SIZE_KEY = 'skjold.posterSize';
const SIZE_MIN = 110;
const SIZE_MAX = 260;

/** `/library/:id` */
export function LibraryRoute() {
  const { id = '' } = useParams();
  return <LibraryPage key={id} libraryId={id} />;
}

/** A single library (`libraryId`) or all libraries of a kind (`/movies`, `/shows`). */
export function LibraryPage({ libraryId, kind }: { libraryId?: string; kind?: 'movie' | 'show' }) {
  const { user, system } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const { libraries } = useShellData();
  const [params, setParams] = useSearchParams();
  const lib = libraryId ? libraries?.find((l) => l.id === libraryId) : undefined;
  const type: 'movie' | 'show' = lib ? (lib.type === 'movies' ? 'movie' : 'show') : kind ?? 'movie';
  const title = lib?.name ?? (libraryId ? '' : type === 'movie' ? 'Filmer' : 'Serier');
  useDocumentTitle(title || 'Bibliotek');

  const [size, setSize] = useState<number>(() => readLocal(SIZE_KEY, 168));

  const explicitTab = params.get('tab') as Tab | null;
  const tab: Tab =
    explicitTab && TABS.some((t) => t.id === explicitTab)
      ? explicitTab
      : FILTER_KEYS.some((k) => params.has(k))
        ? 'library'
        : 'recommended';

  const setTab = (next: Tab) => {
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
  const scan = async (full: boolean) => {
    if (!libraryId) return;
    try {
      await api.scanLibrary(libraryId, full);
      notify(full ? 'Oppdaterer all metadata …' : 'Skanner biblioteket …', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  return (
    <div className="library page--padded-top" style={{ '--poster-w': `${size}px` } as CSSProperties}>
      <header className="lib-header page">
        <div className="lib-header__id">
          <div>
            <h1 className="lib-header__title">{title}</h1>
            <div className="lib-header__server">{lib ? system?.name || 'Skjold' : 'Alle biblioteker'}</div>
          </div>
          {user?.isAdmin && libraryId && (
            <Menu
              label="Bibliotekvalg"
              align="left"
              buttonClassName="icon-btn lib-header__more"
              trigger={<Icon name="moreVertical" size={20} strokeWidth={3.2} />}
              items={[
                { label: 'Skann biblioteket', icon: 'refresh', onSelect: () => void scan(false) },
                { label: 'Oppdater all metadata', icon: 'download', onSelect: () => void scan(true) },
                'separator',
                { label: 'Administrer biblioteker', icon: 'settings', onSelect: () => navigate('/settings?tab=libraries') },
              ]}
            />
          )}
        </div>
        <nav className="lib-tabs" role="tablist" aria-label="Visning">
          {TABS.map((t) => (
            <button
              key={t.id}
              role="tab"
              aria-selected={tab === t.id}
              className={`lib-tab ${tab === t.id ? 'is-active' : ''}`}
              onClick={() => setTab(t.id)}
              data-nav
            >
              {t.label}
            </button>
          ))}
        </nav>
        <div className="lib-header__tools">
          <label className="size-slider" title="Plakatstørrelse">
            <span className="sr-only">Plakatstørrelse</span>
            <input
              type="range"
              min={SIZE_MIN}
              max={SIZE_MAX}
              step={2}
              value={size}
              style={{ '--fill': `${((size - SIZE_MIN) / (SIZE_MAX - SIZE_MIN)) * 100}%` } as CSSProperties}
              onChange={(e) => {
                const v = Number(e.target.value);
                setSize(v);
                writeLocal(SIZE_KEY, v);
              }}
            />
          </label>
          <button className="icon-btn lib-header__grid" onClick={() => setTab('library')} aria-label="Rutenett" title="Rutenett" data-nav>
            <Icon name="grid" size={20} />
          </button>
        </div>
      </header>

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
  thumb?: boolean;
}

function Recommended({ type, libraryId, filterShows }: { type: 'movie' | 'show'; libraryId?: string; filterShows: boolean }) {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const ctrl = new AbortController();
    const q = { libraryId, type: type as ItemType, limit: 30 };
    const base = `?tab=library`;

    const continueRow = async (): Promise<ItemSummary[]> => {
      if (type === 'movie') {
        const res = await api.items({ ...q, sort: 'played', order: 'desc', limit: 60 }, ctrl.signal);
        return res.items.filter((i) => i.userData.progress > 0.005 && !i.userData.played);
      }
      const home = await api.home();
      const seen = new Set<string>();
      let eps = [...home.continueWatching, ...home.nextUp].filter((i) => i.type === 'episode' && !seen.has(i.showId ?? i.id) && seen.add(i.showId ?? i.id));
      if (libraryId && filterShows) {
        const shows = await api.items({ libraryId, type: 'show', limit: 1000 }, ctrl.signal);
        const ids = new Set(shows.items.map((s) => s.id));
        eps = eps.filter((e) => e.showId && ids.has(e.showId));
      }
      return eps;
    };

    const rediscover = async (): Promise<ItemSummary[]> => {
      const res = await api.items({ ...q, sort: 'played', order: 'desc', limit: 80 }, ctrl.signal);
      const played = res.items.filter((i) => i.userData.played || (i.userData.playCount ?? 0) > 0).reverse();
      if (played.length >= 4) return played.slice(0, 30);
      return (await api.items({ ...q, sort: 'random' }, ctrl.signal)).items;
    };

    const defs: { key: string; title: string; load: () => Promise<ItemSummary[]>; seeAll?: string; thumb?: boolean }[] = [
      { key: 'continue', title: 'Fortsett å se', load: continueRow, thumb: type === 'show' },
      { key: 'recent', title: 'Nylig lagt til', load: async () => (await api.items({ ...q, sort: 'added', order: 'desc' }, ctrl.signal)).items, seeAll: `${base}&sort=added` },
      { key: 'start', title: 'Start å se', load: async () => (await api.items({ ...q, unplayed: true, sort: 'random' }, ctrl.signal)).items, seeAll: `${base}&unplayed=1` },
      {
        key: 'top',
        title: 'Høyest rangert',
        load: async () => (await api.items({ ...q, sort: 'rating', order: 'desc' }, ctrl.signal)).items.filter((i) => (i.rating ?? 0) > 0),
        seeAll: `${base}&sort=rating`,
      },
      { key: 'rediscover', title: 'Gjenoppdag', load: rediscover, seeAll: `${base}&sort=played` },
    ];

    setRows(null);
    setError(null);
    Promise.allSettled(defs.map((d) => d.load())).then((results) => {
      if (ctrl.signal.aborted) return;
      const out: Row[] = [];
      results.forEach((r, i) => {
        if (r.status === 'fulfilled' && r.value.length) out.push({ ...defs[i], items: r.value });
      });
      const failed = results.find((r) => r.status === 'rejected') as PromiseRejectedResult | undefined;
      if (!out.length && failed) setError(errorMessage(failed.reason));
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
        <Shelf key={row.key} title={row.title} seeAll={row.seeAll} variant={row.thumb ? 'thumb' : 'poster'}>
          {row.items.map((it) =>
            row.thumb ? (
              <MediaCard key={it.id} item={it} variant="thumb" to={`/play/${encodeURIComponent(it.id)}`} note={formatRemaining(it) ?? 'Neste episode'} />
            ) : (
              <MediaCard key={it.id} item={it} />
            ),
          )}
        </Shelf>
      ))}
    </div>
  );
}

/* ───────────────────────────── Bibliotek (grid) */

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

  return (
    <div className="page lib-grid">
      <div className="lib-toolbar">
        <div className="chips" role="toolbar" aria-label="Filtre">
          <button className={`chip ${unplayed ? 'is-active' : ''}`} aria-pressed={unplayed} onClick={() => update({ unplayed: unplayed ? null : '1' })} data-nav>
            Usett
          </button>
          <button className={`chip ${favorite ? 'is-active' : ''}`} aria-pressed={favorite} onClick={() => update({ favorite: favorite ? null : '1' })} data-nav>
            <Icon name="heart" size={14} filled={favorite} /> Favoritter
          </button>
          <span className="chips__sep" aria-hidden />
          <button className={`chip ${!genre ? 'is-active' : ''}`} aria-pressed={!genre} onClick={() => update({ genre: null })} data-nav>
            Alle sjangre
          </button>
          {genres.map((g) => (
            <button
              key={g.name}
              className={`chip ${genre === g.name ? 'is-active' : ''}`}
              aria-pressed={genre === g.name}
              onClick={() => update({ genre: genre === g.name ? null : g.name })}
              data-nav
            >
              {g.name}
              <span className="chip__count">{g.count}</span>
            </button>
          ))}
        </div>
        <div className="lib-toolbar__right">
          {total != null && <span className="lib-toolbar__count">{total.toLocaleString('nb-NO')} titler</span>}
          <Menu
            label="Sorter"
            buttonClassName="btn btn--secondary btn--sm"
            trigger={
              <>
                <Icon name="sort" size={16} />
                {sortDef.label}
              </>
            }
            items={SORTS.map((s) => ({
              label: s.label,
              checked: s.key === sort,
              onSelect: () => update({ sort: s.key === 'title' ? null : s.key, order: null }),
            }))}
          />
          {sort !== 'random' && (
            <button
              className="icon-btn"
              onClick={() => update({ order: order === 'asc' ? 'desc' : 'asc' })}
              aria-label={order === 'asc' ? 'Stigende rekkefølge' : 'Synkende rekkefølge'}
              title={order === 'asc' ? 'Stigende' : 'Synkende'}
              data-nav
            >
              <Icon name="chevronDown" size={18} style={{ transform: order === 'asc' ? 'rotate(180deg)' : undefined }} />
            </button>
          )}
        </div>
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
              <span className="genre-tile__count">{g.count} {g.count === 1 ? 'tittel' : 'titler'}</span>
            </span>
          </button>
        ))}
      </div>
    </div>
  );
}
