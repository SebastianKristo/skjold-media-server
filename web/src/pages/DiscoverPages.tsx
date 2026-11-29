import { useCallback, useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemSummary } from '../api/types';
import { EmptyState, ErrorState, PageLoader, Spinner } from '../components/Feedback';
import { MediaCard } from '../components/MediaCard';
import { Shelf } from '../components/Shelf';
import { errorMessage, useAsync, useDocumentTitle, useIntersection } from '../utils/hooks';

/** «For deg»: the server's recommendation rows. */
export function ForYouPage() {
  const { data, error, loading, reload } = useAsync(() => api.home(), []);
  useDocumentTitle('For deg');
  const rows = data?.rows.filter((r) => r.items.length) ?? [];

  return (
    <div className="page--padded-top discover">
      <header className="page page-intro">
        <h1 className="large-title">For deg</h1>
        <p className="muted">Forslag basert på det du har sett, favorittene dine og sjangrene du liker.</p>
      </header>
      {loading && !data && <PageLoader />}
      {error && (
        <div className="page">
          <ErrorState error={error} onRetry={reload} />
        </div>
      )}
      {data && rows.length === 0 && (
        <div className="page">
          <EmptyState icon="sparkles" title="Ingen forslag ennå" action={<Link to="/" className="btn btn--secondary" data-nav>Til forsiden</Link>}>
            Se noen filmer eller serier, så får du personlige anbefalinger her.
          </EmptyState>
        </div>
      )}
      <div className="shelves">
        {rows.map((row) => (
          <Shelf key={`${row.reason}-${row.title}`} title={row.title}>
            {row.items.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        ))}
      </div>
    </div>
  );
}

const PAGE = 60;

/** «Favoritter»: everything the user has marked as a favourite. */
export function FavoritesPage() {
  useDocumentTitle('Favoritter');
  const [items, setItems] = useState<ItemSummary[]>([]);
  const [total, setTotal] = useState<number | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const reqId = useRef(0);

  const load = useCallback(async (offset: number) => {
    const id = ++reqId.current;
    setLoading(true);
    setError(null);
    try {
      const res = await api.items({ favorite: true, type: ['movie', 'show', 'season', 'episode'], sort: 'title', order: 'asc', limit: PAGE, offset });
      if (id !== reqId.current) return;
      setItems((prev) => (offset === 0 ? res.items : [...prev, ...res.items]));
      setTotal(res.total);
    } catch (e) {
      if (id === reqId.current) setError(errorMessage(e));
    } finally {
      if (id === reqId.current) setLoading(false);
    }
  }, []);

  useEffect(() => {
    void load(0);
  }, [load]);

  const hasMore = total != null && items.length < total;
  const sentinel = useIntersection(() => {
    if (!loading && hasMore && !error) void load(items.length);
  }, hasMore && !loading);

  return (
    <div className="page page--padded-top favorites">
      <header className="page-header">
        <h1 className="large-title">Favoritter</h1>
        {total != null && total > 0 && <span className="page-header__count">{total.toLocaleString('nb-NO')} titler</span>}
      </header>
      {items.length === 0 && loading && <PageLoader />}
      {items.length === 0 && error && <ErrorState error={error} onRetry={() => load(0)} />}
      {items.length === 0 && !loading && !error && total === 0 && (
        <EmptyState icon="heart" title="Ingen favoritter ennå">
          Trykk på hjertet på en film eller serie for å samle den her.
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
      </div>
    </div>
  );
}
