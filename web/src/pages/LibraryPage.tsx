import { useCallback, useEffect, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { Genre, ItemSummary, Library, SortKey } from '../api/types';
import { EmptyState, ErrorState, PageLoader, Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { MediaCard } from '../components/MediaCard';
import { Menu } from '../components/Menu';
import { errorMessage, useDocumentTitle, useIntersection } from '../utils/hooks';

const PAGE = 60;

const SORTS: { key: SortKey; label: string; order: 'asc' | 'desc' }[] = [
  { key: 'title', label: 'Tittel', order: 'asc' },
  { key: 'added', label: 'Nylig lagt til', order: 'desc' },
  { key: 'year', label: 'Utgivelsesår', order: 'desc' },
  { key: 'rating', label: 'Vurdering', order: 'desc' },
  { key: 'played', label: 'Nylig sett', order: 'desc' },
  { key: 'random', label: 'Tilfeldig', order: 'asc' },
];

export function LibraryPage({ kind }: { kind: 'movie' | 'show' }) {
  const [params, setParams] = useSearchParams();
  const title = kind === 'movie' ? 'Filmer' : 'Serier';
  useDocumentTitle(title);

  const genre = params.get('genre') ?? '';
  const sort = (params.get('sort') as SortKey | null) ?? 'title';
  const sortDef = SORTS.find((s) => s.key === sort) ?? SORTS[0];
  const order = (params.get('order') as 'asc' | 'desc' | null) ?? sortDef.order;
  const unplayed = params.get('unplayed') === '1';
  const favorite = params.get('favorite') === '1';
  const libraryId = params.get('library') ?? '';

  const [genres, setGenres] = useState<Genre[]>([]);
  const [libraries, setLibraries] = useState<Library[]>([]);
  const [items, setItems] = useState<ItemSummary[]>([]);
  const [total, setTotal] = useState<number | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const reqId = useRef(0);

  useEffect(() => {
    api.genres(kind).then(setGenres).catch(() => setGenres([]));
    api
      .libraries()
      .then((libs) => setLibraries(libs.filter((l) => l.type === (kind === 'movie' ? 'movies' : 'shows'))))
      .catch(() => setLibraries([]));
  }, [kind]);

  const load = useCallback(
    async (offset: number) => {
      const id = ++reqId.current;
      setLoading(true);
      setError(null);
      try {
        const res = await api.items({
          type: kind,
          genre: genre || undefined,
          sort,
          order,
          unplayed,
          favorite,
          libraryId: libraryId || undefined,
          limit: PAGE,
          offset,
        });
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
    [kind, genre, sort, order, unplayed, favorite, libraryId],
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
    for (const [k, v] of Object.entries(patch)) {
      if (v == null || v === '') next.delete(k);
      else next.set(k, v);
    }
    setParams(next, { replace: true });
  };

  return (
    <div className="page page--padded-top library">
      <header className="page-header">
        <h1 className="large-title">{title}</h1>
        {total != null && <span className="page-header__count">{total.toLocaleString('nb-NO')} titler</span>}
        <div className="page-header__actions">
          {libraries.length > 1 && (
            <Menu
              label="Bibliotek"
              buttonClassName="btn btn--glass btn--sm"
              trigger={
                <>
                  <Icon name="library" size={16} />
                  {libraries.find((l) => l.id === libraryId)?.name ?? 'Alle bibliotek'}
                </>
              }
              items={[
                { label: 'Alle bibliotek', onSelect: () => update({ library: null }), checked: !libraryId },
                ...libraries.map((l) => ({ label: l.name, onSelect: () => update({ library: l.id }), checked: l.id === libraryId })),
              ]}
            />
          )}
          <Menu
            label="Sorter"
            buttonClassName="btn btn--glass btn--sm"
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
              className="icon-btn icon-btn--glass"
              onClick={() => update({ order: order === 'asc' ? 'desc' : 'asc' })}
              aria-label={order === 'asc' ? 'Stigende rekkefølge' : 'Synkende rekkefølge'}
              title={order === 'asc' ? 'Stigende' : 'Synkende'}
              data-nav
            >
              <Icon name="chevronDown" size={18} style={{ transform: order === 'asc' ? 'rotate(180deg)' : undefined }} />
            </button>
          )}
        </div>
      </header>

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

      {items.length === 0 && loading && <PageLoader />}
      {items.length === 0 && error && <ErrorState error={error} onRetry={() => load(0)} />}
      {items.length === 0 && !loading && !error && total === 0 && (
        <EmptyState icon={kind === 'movie' ? 'film' : 'tv'} title="Ingen treff">
          {genre || unplayed || favorite ? 'Prøv å fjerne noen filtre.' : `Ingen ${title.toLowerCase()} i biblioteket ennå.`}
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
