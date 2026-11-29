// «Søk og last ned» (docs/ARR.md §3–4): search Sonarr/Radarr, Filmer/Serier, result cards with status pills,
// movie sheet with «Last ned» and show sheet with seasons / episodes. Below: the user's own requests.
import { useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { arrApi, type ArrMovieHit, type ArrRequest, type ArrShowHit } from '../api/arr';
import { ArrSetupHint, MovieSheet, ShowSheet, StatusPill, useArr } from '../components/arr/ArrBits';
import { EmptyState, ErrorState, PageLoader } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { useToast } from '../components/Toast';
import { formatRelative } from '../utils/format';
import { errorMessage, useAsync, useDebounced, useDocumentTitle } from '../utils/hooks';
import '../styles/arr.css';

type Kind = 'movie' | 'show';

const REQ_LABEL: Record<ArrRequest['status'], string> = { pending: 'Venter', approved: 'Godkjent', declined: 'Avslått', done: 'Ferdig', failed: 'Feilet' };
const REQ_TONE: Record<ArrRequest['status'], string> = { pending: 'requested', approved: 'downloading', declined: 'declined', done: 'available', failed: 'failed' };

export function ArrSearchPage() {
  useDocumentTitle('Søk og last ned');
  const arr = useArr();
  const [params, setParams] = useSearchParams();
  const [text, setText] = useState(params.get('q') ?? '');
  const kind: Kind = params.get('type') === 'movie' ? 'movie' : params.get('type') === 'show' ? 'show' : arr.radarr ? 'movie' : 'show';
  const q = useDebounced(text.trim(), 350);
  const [sheet, setSheet] = useState<null | { movie: ArrMovieHit } | { show: ArrShowHit }>(null);

  useEffect(() => {
    const next = new URLSearchParams(params);
    if (q) next.set('q', q);
    else next.delete('q');
    if (next.toString() !== params.toString()) setParams(next, { replace: true });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [q]);
  const setKind = (k: Kind) => {
    const next = new URLSearchParams(params);
    next.set('type', k);
    setParams(next, { replace: true });
  };

  const results = useAsync((signal) => (q && arr.any ? arrApi.search(q, kind, signal) : Promise.resolve(null)), [q, kind, arr.any]);
  const mine = useAsync(() => (arr.any ? arrApi.requests({ mine: true }) : Promise.resolve([] as ArrRequest[])), [arr.any]);

  if (!arr.any) {
    return (
      <div className="page page--padded-top arr-search">
        <header className="page-header">
          <h1 className="large-title">Søk og last ned</h1>
        </header>
        <ArrSetupHint what="å søke etter filmer og serier og laste dem ned" />
        <EmptyState icon="downloadCloud" title="Ikke tilgjengelig">
          Sonarr og Radarr er ikke satt opp på denne serveren.
        </EmptyState>
      </div>
    );
  }

  const list = kind === 'movie' ? results.data?.movies ?? [] : results.data?.shows ?? [];
  return (
    <div className="page page--padded-top arr-search">
      <header className="page-header">
        <h1 className="large-title">Søk og last ned</h1>
      </header>
      <label className="arr-search__bar">
        <Icon name="search" size={22} />
        <input autoFocus value={text} onChange={(e) => setText(e.target.value)} placeholder={kind === 'movie' ? 'Søk etter filmer …' : 'Søk etter serier …'} aria-label="Søk etter filmer og serier" data-nav />
        {text && (
          <button className="icon-btn" onClick={() => setText('')} aria-label="Tøm søket">
            <Icon name="close" size={18} />
          </button>
        )}
      </label>
      <div className="arr-search__tools">
        <div className="segmented" role="tablist" aria-label="Type">
          {arr.radarr && (
            <button role="tab" aria-selected={kind === 'movie'} className={kind === 'movie' ? 'is-active' : ''} onClick={() => setKind('movie')} data-nav>
              <Icon name="film" size={16} /> Filmer
            </button>
          )}
          {arr.sonarr && (
            <button role="tab" aria-selected={kind === 'show'} className={kind === 'show' ? 'is-active' : ''} onClick={() => setKind('show')} data-nav>
              <Icon name="tv" size={16} /> Serier
            </button>
          )}
        </div>
        {arr.needsApproval && <span className="muted" style={{ fontSize: 13 }}>Forespørsler må godkjennes av en administrator.</span>}
      </div>

      {q && results.loading && !results.data && <PageLoader />}
      {results.error && <ErrorState error={results.error} onRetry={results.reload} />}
      {results.data?.errors?.map((e) => (
        <p key={e.kind} className="muted">{e.error}</p>
      ))}
      {q && results.data && list.length === 0 && (
        <EmptyState icon="search" title="Ingen treff">
          Fant ingen {kind === 'movie' ? 'filmer' : 'serier'} for «{q}».
        </EmptyState>
      )}
      {list.length > 0 && (
        <div className="arr-grid">
          {kind === 'movie'
            ? (list as ArrMovieHit[]).map((m) => <ResultCard key={m.tmdbId} title={m.title} meta={[m.year, m.officialRating].filter(Boolean).join(' · ')} poster={m.posterUrl} status={m.status} onOpen={() => setSheet({ movie: m })} />)
            : (list as ArrShowHit[]).map((s) => (
                <ResultCard
                  key={s.tvdbId}
                  title={s.title}
                  meta={[s.year, s.network, s.seasonCount ? `${s.seasonCount} ${s.seasonCount === 1 ? 'sesong' : 'sesonger'}` : null].filter(Boolean).join(' · ')}
                  poster={s.posterUrl}
                  status={s.status}
                  onOpen={() => setSheet({ show: s })}
                />
              ))}
        </div>
      )}

      {!q && <MyRequests data={mine.data} loading={mine.loading} reload={mine.reload} />}

      {sheet && 'movie' in sheet && <MovieSheet movie={sheet.movie} onClose={() => setSheet(null)} onChanged={() => (results.reload(), mine.reload())} />}
      {sheet && 'show' in sheet && <ShowSheet tvdbId={sheet.show.tvdbId} onClose={() => setSheet(null)} onChanged={() => (results.reload(), mine.reload())} />}
    </div>
  );
}

function ResultCard({ title, meta, poster, status, onOpen }: { title: string; meta: string; poster: string | null; status: ArrMovieHit['status']; onOpen: () => void }) {
  return (
    <button className="arr-card" onClick={onOpen} data-nav>
      <div className="arr-card__art">
        <Img src={poster} title={title} width={360} showTitle={false} />
        <StatusPill status={status} />
      </div>
      <div className="arr-card__title">{title}</div>
      {meta && <div className="arr-card__meta">{meta}</div>}
    </button>
  );
}

function MyRequests({ data, loading, reload }: { data: ArrRequest[] | undefined; loading: boolean; reload: () => void }) {
  const notify = useToast();
  const list = useMemo(() => (data ?? []).slice(0, 20), [data]);
  if (loading && !data) return null;
  if (!list.length)
    return (
      <EmptyState icon="downloadCloud" title="Finn noe å se">
        Søk etter en film eller serie som ikke finnes i biblioteket, og trykk «Last ned».
      </EmptyState>
    );
  return (
    <>
      <h2 className="arr-section-title">Dine forespørsler</h2>
      <div className="req-list">
        {list.map((r) => (
          <div className="req-row" key={r.id}>
            <div className="req-row__poster">
              <Img src={r.posterUrl} title={r.title} width={100} showTitle={false} />
            </div>
            <div style={{ minWidth: 0 }}>
              <div className="req-row__title">{r.title}{r.year ? ` (${r.year})` : ''}</div>
              <div className="req-row__sub">
                {r.summary} · {formatRelative(r.createdAt)}
                {r.message ? ` · ${r.message}` : ''}
              </div>
            </div>
            <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
              <span className={`st-pill st-pill--${REQ_TONE[r.status]}`}>
                <span className={`st-dot st-dot--${REQ_TONE[r.status]}`} />
                {REQ_LABEL[r.status]}
              </span>
              {r.status === 'pending' && (
                <button className="icon-btn" aria-label={`Trekk tilbake ${r.title}`} onClick={() => arrApi.withdraw(r.id).then(reload, (e) => notify(errorMessage(e), 'error'))} data-nav>
                  <Icon name="close" size={18} />
                </button>
              )}
            </div>
          </div>
        ))}
      </div>
    </>
  );
}
