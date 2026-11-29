import { useParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import { EmptyState, ErrorState, PageLoader } from '../components/Feedback';
import { Img } from '../components/Img';
import { MediaCard } from '../components/MediaCard';
import { formatDate } from '../utils/format';
import { useAsync, useDocumentTitle } from '../utils/hooks';
import { posterVars, usePosterSize } from '../components/PageHeader';
import { useState } from 'react';

export function PersonPage() {
  const { id = '' } = useParams();
  const { data: p, error, loading, reload } = useAsync((signal) => api.person(id, signal), [id]);
  const [expanded, setExpanded] = useState(false);
  useDocumentTitle(p?.name);
  const [size] = usePosterSize();

  if (loading && !p) return <PageLoader />;
  if (error) return <div className="page page--padded-top"><ErrorState error={error} onRetry={reload} /></div>;
  if (!p) return null;

  const age = (() => {
    if (!p.birthday) return null;
    const b = new Date(p.birthday);
    const end = p.deathday ? new Date(p.deathday) : new Date();
    let a = end.getFullYear() - b.getFullYear();
    if (end < new Date(end.getFullYear(), b.getMonth(), b.getDate())) a--;
    return isNaN(a) ? null : a;
  })();

  const movies = p.items.filter((i) => i.type === 'movie');
  const shows = p.items.filter((i) => i.type !== 'movie');
  const bio = p.biography ?? '';
  const long = bio.length > 600;

  return (
    <div className="page page--padded-top person" style={posterVars(size)}>
      <header className="person__header">
        <div className="person__photo">
          <Img src={p.profileUrl} title={p.name} width={400} round eager />
        </div>
        <div className="person__info">
          <h1 className="large-title">{p.name}</h1>
          <dl className="facts facts--inline">
            {p.knownFor && (
              <div className="fact">
                <dt>Kjent for</dt>
                <dd>{p.knownFor === 'Acting' ? 'Skuespill' : p.knownFor === 'Directing' ? 'Regi' : p.knownFor === 'Writing' ? 'Manus' : p.knownFor}</dd>
              </div>
            )}
            {p.birthday && (
              <div className="fact">
                <dt>Født</dt>
                <dd>
                  {formatDate(p.birthday)}
                  {!p.deathday && age != null ? ` (${age} år)` : ''}
                  {p.placeOfBirth ? ` · ${p.placeOfBirth}` : ''}
                </dd>
              </div>
            )}
            {p.deathday && (
              <div className="fact">
                <dt>Død</dt>
                <dd>
                  {formatDate(p.deathday)}
                  {age != null ? ` (${age} år)` : ''}
                </dd>
              </div>
            )}
          </dl>
          {bio && (
            <div className="person__bio">
              <p className={!expanded && long ? 'clamp-6' : ''}>{bio}</p>
              {long && (
                <button className="link-btn" onClick={() => setExpanded((e) => !e)}>
                  {expanded ? 'Vis mindre' : 'Les mer'}
                </button>
              )}
            </div>
          )}
        </div>
      </header>

      {p.items.length === 0 && <EmptyState icon="film" title="Ingen titler i biblioteket" />}
      {movies.length > 0 && (
        <section className="person__section">
          <h2 className="section-title">Filmer i biblioteket</h2>
          <div className="poster-grid">
            {movies.map((it) => (
              <MediaCard key={it.id} item={it} subtitle={[it.year, it.role].filter(Boolean).join(' · ')} />
            ))}
          </div>
        </section>
      )}
      {shows.length > 0 && (
        <section className="person__section">
          <h2 className="section-title">Serier i biblioteket</h2>
          <div className="poster-grid">
            {shows.map((it) => (
              <MediaCard key={it.id} item={it} subtitle={it.role || (it.year ? String(it.year) : null)} />
            ))}
          </div>
        </section>
      )}
    </div>
  );
}
