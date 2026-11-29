import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { HomeRow, ItemSummary } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { Banner } from '../components/Banner';
import { EmptyState, ErrorState, PageLoader } from '../components/Feedback';
import { Hero } from '../components/Hero';
import { MediaCard } from '../components/MediaCard';
import { libraryHref, useShellData } from '../components/ShellData';
import { Shelf } from '../components/Shelf';
import { formatRemaining } from '../utils/format';
import { useAsync, useDocumentTitle } from '../utils/hooks';

function playHref(item: ItemSummary) {
  return `/play/${encodeURIComponent(item.id)}`;
}

function rowSeeAll(row: HomeRow): string | undefined {
  if (row.reason === 'favorites') return '/favorites';
  return undefined;
}

export function HomePage() {
  const { user } = useAuth();
  const { libraries } = useShellData();
  const { data, error, loading, reload } = useAsync(() => api.home(), []);
  const [tmdbMissing, setTmdbMissing] = useState(false);
  useDocumentTitle('Hjem');

  useEffect(() => {
    if (!user?.isAdmin) return;
    api
      .settings()
      .then((s) => setTmdbMissing(!s.tmdbApiKey?.trim()))
      .catch(() => undefined);
  }, [user?.isAdmin]);

  if (loading && !data) return <PageLoader />;
  if (error) return <div className="page page--padded-top"><ErrorState error={error} onRetry={reload} /></div>;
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

  const movieLib = libraries?.filter((l) => l.type === 'movies');
  const showLib = libraries?.filter((l) => l.type === 'shows');
  const moviesAll = movieLib?.length === 1 ? `${libraryHref(movieLib[0], 'library')}&sort=added` : '/movies?tab=library&sort=added';
  const showsAll = showLib?.length === 1 ? `${libraryHref(showLib[0], 'library')}&sort=added` : '/shows?tab=library&sort=added';

  return (
    <div className="home page--padded-top">
      {data.featured.length > 0 && (
        <div className="page">
          <Hero items={data.featured} />
        </div>
      )}
      <div className="page home__banner">
        {tmdbMissing ? (
          <Banner
            id="tmdb"
            icon="sparkles"
            title="Få plakater, beskrivelser og skuespillere"
            text="Legg inn en gratis TMDB-nøkkel, så henter Skjold metadata automatisk."
            cta="Legg inn nøkkel"
            to="/settings?tab=server"
          />
        ) : (
          <Banner
            id="discover"
            icon="sparkles"
            title="Finn noe nytt å se"
            text="Anbefalinger basert på det du har sett, favorittene dine og sjangrene du liker."
            cta="Se forslag"
            to="/discover"
          />
        )}
      </div>
      <div className="shelves">
        {data.continueWatching.length > 0 && (
          <Shelf title="Fortsett å se" variant="thumb">
            {data.continueWatching.map((it) => (
              <MediaCard key={it.id} item={it} variant="thumb" to={playHref(it)} note={formatRemaining(it)} />
            ))}
          </Shelf>
        )}
        {data.nextUp.length > 0 && (
          <Shelf title="Neste episode" variant="thumb">
            {data.nextUp.map((it) => (
              <MediaCard key={it.id} item={it} variant="thumb" to={playHref(it)} note="Neste episode" />
            ))}
          </Shelf>
        )}
        {data.recentMovies.length > 0 && (
          <Shelf title="Nylig lagt til – Filmer" seeAll={moviesAll}>
            {data.recentMovies.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        )}
        {data.recentShows.length > 0 && (
          <Shelf title="Nylig lagt til – Serier" seeAll={showsAll}>
            {data.recentShows.map((it) => (
              <MediaCard key={it.id} item={it} />
            ))}
          </Shelf>
        )}
        {data.rows
          .filter((r) => r.items.length)
          .map((row) => (
            <Shelf key={`${row.reason}-${row.title}`} title={row.title} seeAll={rowSeeAll(row)}>
              {row.items.map((it) => (
                <MediaCard key={it.id} item={it} />
              ))}
            </Shelf>
          ))}
      </div>
    </div>
  );
}
