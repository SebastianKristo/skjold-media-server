import { useEffect, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { SearchResponse } from '../api/types';
import { EmptyState, ErrorState, Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { MediaCard, PersonCard } from '../components/MediaCard';
import { Shelf } from '../components/Shelf';
import { posterVars, usePosterSize } from '../components/PageHeader';
import { errorMessage, useDebounced, useDocumentTitle } from '../utils/hooks';

export function SearchPage() {
  const [params, setParams] = useSearchParams();
  const [q, setQ] = useState(params.get('q') ?? '');
  const debounced = useDebounced(q.trim(), 300);
  const [res, setRes] = useState<SearchResponse | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const input = useRef<HTMLInputElement>(null);
  const written = useRef(params.get('q') ?? '');
  const urlQ = params.get('q') ?? '';
  useDocumentTitle('Søk');
  const [size] = usePosterSize();

  useEffect(() => {
    // On desktop the search pill in the top bar is used; only focus the page field when it's visible.
    if (input.current && input.current.offsetParent !== null) input.current.focus();
  }, []);

  // The top bar search writes ?q= directly – follow it.
  useEffect(() => {
    if (urlQ !== written.current && urlQ !== q.trim()) {
      written.current = urlQ;
      setQ(urlQ);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [urlQ]);

  useEffect(() => {
    written.current = debounced;
    if (debounced !== urlQ) setParams(debounced ? { q: debounced } : {}, { replace: true });
    if (!debounced) {
      setRes(null);
      setError(null);
      return;
    }
    const ctrl = new AbortController();
    setLoading(true);
    setError(null);
    api
      .search(debounced, ctrl.signal)
      .then((r) => {
        setRes(r);
        setLoading(false);
      })
      .catch((e: Error) => {
        if (e.name === 'AbortError') return;
        setError(errorMessage(e));
        setLoading(false);
      });
    return () => ctrl.abort();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [debounced]);

  const total = res ? res.movies.length + res.shows.length + res.episodes.length + res.people.length : 0;

  return (
    <div className="page page--padded-top search" style={posterVars(size)}>
      <h1 className="large-title">{debounced ? `Resultater for «${debounced}»` : 'Søk'}</h1>
      <div className="search__field glass">
        <Icon name="search" size={20} />
        <input
          ref={input}
          type="search"
          className="search__input"
          placeholder="Filmer, serier, episoder og personer"
          value={q}
          onChange={(e) => setQ(e.target.value)}
          aria-label="Søk"
          enterKeyHint="search"
        />
        {loading && <Spinner size={18} />}
        {q && !loading && (
          <button className="icon-btn icon-btn--sm" onClick={() => setQ('')} aria-label="Tøm søk">
            <Icon name="close" size={16} />
          </button>
        )}
      </div>

      {error && <ErrorState error={error} />}
      {!debounced && !res && (
        <EmptyState icon="search" title="Finn noe å se">
          Søk etter titler, skuespillere eller regissører.
        </EmptyState>
      )}
      {res && total === 0 && !loading && (
        <EmptyState icon="search" title={`Ingen treff for «${debounced}»`}>
          Sjekk stavemåten eller prøv et annet søkeord.
        </EmptyState>
      )}
      {res && (
        <div className="search__results">
          {res.movies.length > 0 && (
            <Shelf title="Filmer">
              {res.movies.map((it) => (
                <MediaCard key={it.id} item={it} />
              ))}
            </Shelf>
          )}
          {res.shows.length > 0 && (
            <Shelf title="Serier">
              {res.shows.map((it) => (
                <MediaCard key={it.id} item={it} />
              ))}
            </Shelf>
          )}
          {res.episodes.length > 0 && (
            <Shelf title="Episoder" variant="thumb">
              {res.episodes.map((it) => (
                <MediaCard key={it.id} item={it} variant="thumb" />
              ))}
            </Shelf>
          )}
          {res.people.length > 0 && (
            <Shelf title="Personer" variant="person">
              {res.people.map((p) => (
                <PersonCard key={p.id} id={p.id} name={p.name} role={p.knownFor} profileUrl={p.profileUrl} />
              ))}
            </Shelf>
          )}
        </div>
      )}
    </div>
  );
}
