import { Link } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemSummary } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { EmptyState, ErrorState, PageLoader } from '../components/Feedback';
import { Hero } from '../components/Hero';
import { MediaCard } from '../components/MediaCard';
import { Shelf } from '../components/Shelf';
import { episodeCode } from '../utils/format';
import { useAsync, useDocumentTitle } from '../utils/hooks';

function playHref(item: ItemSummary) {
  return `/play/${encodeURIComponent(item.id)}`;
}

export function HomePage() {
  const { user } = useAuth();
  const { data, error, loading, reload } = useAsync((signal) => {
    void signal;
    return api.home();
  }, []);
  useDocumentTitle('Hjem');

  if (loading && !data) return <PageLoader />;
  if (error) return <div className="page"><ErrorState error={error} onRetry={reload} /></div>;
  if (!data) return null;

  const empty =
    !data.featured.length &&
    !data.continueWatching.length &&
    !data.recentMovies.length &&
    !data.recentShows.length &&
    !data.rows.some((r) => r.items.length);

  if (empty) {
    return (
      <div className="page page--padded-top">
        <EmptyState
          icon="library"
          title="Biblioteket er tomt"
          action={
            user?.isAdmin ? (
              <Link to="/settings?tab=libraries" className="btn btn--primary" data-nav>
                Legg til bibliotek
              </Link>
            ) : undefined
          }
        >
          {user?.isAdmin
            ? 'Legg til en mappe med filmer eller serier for å komme i gang.'
            : 'Ingen filmer eller serier er lagt til ennå.'}
        </EmptyState>
      </div>
    );
  }

  return (
    <div className={`home ${data.featured.length ? 'home--hero' : 'page--padded-top'}`}>
      <Hero items={data.featured} />
      <div className="shelves">
        {data.continueWatching.length > 0 && (
          <Shelf title="Fortsett å se" variant="thumb">
            {data.continueWatching.map((it) => (
              <MediaCard key={it.id} item={it} variant="thumb" to={playHref(it)} />
            ))}
          </Shelf>
        )}
        {data.nextUp.length > 0 && (
          <Shelf title="Neste episode" variant="thumb">
            {data.nextUp.map((it) => (
              <MediaCard
                key={it.id}
                item={it}
                variant="thumb"
                to={playHref(it)}
                subtitle={[episodeCode(it), it.title].filter(Boolean).join(' – ')}
              />
            ))}
          </Shelf>
        )}
        {data.recentMovies.length > 0 && (
          <Shelf title="Nylig lagt til – Filmer" seeAll="/movies?sort=added">
            {data.recentMovies.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        )}
        {data.recentShows.length > 0 && (
          <Shelf title="Nylig lagt til – Serier" seeAll="/shows?sort=added">
            {data.recentShows.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        )}
        {data.rows
          .filter((r) => r.items.length)
          .map((row) => (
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
