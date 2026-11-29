// Shared pieces for Sonarr/Radarr in the browse UI: status pills/dots, the «Sett opp Sonarr/Radarr» hint,
// and the movie / show sheets of «Søk og last ned» (docs/ARR.md).
import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { imageUrl } from '../../api/client';
import { arrApi, type ArrEpisode, type ArrMovieHit, type ArrShowDetail, type DownloadState, type EpisodeStatus, type RequestBody, type SearchStatus } from '../../api/arr';
import { useAuth } from '../../auth/AuthContext';
import { errorMessage, useAsync } from '../../utils/hooks';
import { formatDate, formatRuntime } from '../../utils/format';
import { ErrorState, PageLoader, ProgressBar, Spinner } from '../Feedback';
import { Icon } from '../Icon';
import { Img } from '../Img';
import { Modal } from '../Modal';
import { useToast } from '../Toast';
import '../../styles/arr.css';

export const ARR_ADMIN_HREF = '/admin/integrasjoner/nedlastere';

const SEARCH_LABEL: Record<SearchStatus, string> = {
  available: 'Tilgjengelig',
  requested: 'Forespurt',
  downloading: 'Laster ned',
  missing: 'Mangler',
  notRequested: 'Ikke lagt til',
};
const EP_LABEL: Record<EpisodeStatus, string> = {
  available: 'I biblioteket',
  downloading: 'Laster ned',
  queued: 'I kø',
  missing: 'Mangler',
  upcoming: 'Kommer',
  unmonitored: 'Ikke lastet ned',
};
const DL_LABEL: Record<DownloadState, string> = {
  available: 'I biblioteket',
  downloading: 'Laster ned',
  queued: 'I kø',
  missing: 'Mangler',
  upcoming: 'Kommer',
};

export function StatusPill({ status, progress }: { status: SearchStatus; progress?: number | null }) {
  return (
    <span className={`st-pill st-pill--${status}`}>
      <span className={`st-dot st-dot--${status}`} />
      {SEARCH_LABEL[status]}
      {status === 'downloading' && progress != null ? ` ${Math.round(progress * 100)} %` : ''}
    </span>
  );
}

export function EpisodeState({ status, progress }: { status: EpisodeStatus; progress?: number | null }) {
  return (
    <span className="ep-row__state">
      <span className={`st-dot st-dot--${status}`} />
      {EP_LABEL[status]}
      {status === 'downloading' && progress != null ? ` · ${Math.round(progress * 100)} %` : ''}
    </span>
  );
}

export function DownloadStateLabel({ state, progress }: { state: DownloadState; progress?: number | null }) {
  return (
    <span className="cal-row__state">
      <span className={`st-dot st-dot--${state}`} />
      {DL_LABEL[state]}
      {state === 'downloading' && progress != null ? ` · ${Math.round(progress * 100)} %` : ''}
    </span>
  );
}

/** Admins see how to set up Sonarr/Radarr when they're missing; everyone else sees nothing. */
export function ArrSetupHint({ what = 'kommende utgivelser, søk og nedlasting' }: { what?: string }) {
  const { user, system } = useAuth();
  if (!user?.isAdmin || system?.arr?.sonarr || system?.arr?.radarr) return null;
  return (
    <div className="arr-hint">
      <span className="arr-hint__icon">
        <Icon name="downloadCloud" size={22} />
      </span>
      <div>
        <b>Sett opp Sonarr/Radarr</b>
        <p>Koble til Sonarr og Radarr for {what}.</p>
      </div>
      <Link className="btn btn--secondary btn--sm btn--pill" to={ARR_ADMIN_HREF} data-nav>
        Sett opp
      </Link>
    </div>
  );
}

export function useArr() {
  const { system, user } = useAuth();
  const sonarr = !!system?.arr?.sonarr;
  const radarr = !!system?.arr?.radarr;
  const kid = !!user?.isKid;
  return {
    sonarr: sonarr && !kid,
    radarr: radarr && !kid,
    any: (sonarr || radarr) && !kid,
    /** «Last ned» is a request that waits for approval */
    needsApproval: !user?.isAdmin,
    requestsEnabled: !!system?.arr?.requests || !!user?.isAdmin,
  };
}

/** Send a request, toast the outcome. */
export function useArrRequest() {
  const notify = useToast();
  const [busy, setBusy] = useState<string | null>(null);
  const send = async (key: string, body: RequestBody, okText = 'Lagt til for nedlasting') => {
    setBusy(key);
    try {
      const r = await arrApi.request(body);
      if (r.status === 'pending') notify('Forespørselen er sendt – en administrator må godkjenne den', 'success');
      else if (r.status === 'failed') notify(r.message ?? 'Nedlastingen kunne ikke startes', 'error');
      else notify(okText, 'success');
      return r;
    } catch (e) {
      notify(errorMessage(e), 'error');
      return null;
    } finally {
      setBusy(null);
    }
  };
  return { send, busy };
}

const releaseLabel = (iso: string | null) => (iso ? formatDate(iso, { day: 'numeric', month: 'short', year: 'numeric' }) : null);

/* ───────────────────────────── Movie sheet */
export function MovieSheet({ movie, onClose, onChanged }: { movie: ArrMovieHit; onClose: () => void; onChanged?: () => void }) {
  const navigate = useNavigate();
  const { send, busy } = useArrRequest();
  const arr = useArr();
  const [status, setStatus] = useState<SearchStatus>(movie.status);
  // admins can start a download that someone else has asked for (it is approved right away)
  const can = status === 'notRequested' || status === 'missing' || (status === 'requested' && !arr.needsApproval);
  const label = status === 'missing' ? 'Søk på nytt' : arr.needsApproval ? 'Be om film' : 'Last ned';
  return (
    <Modal title="Film" onClose={onClose} size="lg">
      <div className="arr-sheet">
        <div className="arr-sheet__hero">
          {movie.fanartUrl && <div className="arr-sheet__bg" style={{ backgroundImage: `url("${imageUrl(movie.fanartUrl)}")` }} />}
          <div className="arr-sheet__poster">
            <Img src={movie.posterUrl} title={movie.title} width={300} />
          </div>
          <div className="arr-sheet__info">
            <div className="arr-sheet__title">{movie.title}</div>
            <div className="arr-sheet__meta">
              {movie.year && <span>{movie.year}</span>}
              {movie.runtime && <span>· {formatRuntime(movie.runtime)}</span>}
              {movie.officialRating && <span className="pill">{movie.officialRating}</span>}
              <StatusPill status={status} />
            </div>
          </div>
        </div>
        <div className="arr-sheet__body">
          {movie.overview && <p className="arr-sheet__overview">{movie.overview}</p>}
          <div className="arr-sheet__actions">
            {movie.libraryItemId && (
              <button className="btn btn--white btn--pill" onClick={() => navigate(`/item/${encodeURIComponent(movie.libraryItemId!)}`)} data-nav>
                <Icon name="play" size={16} /> Åpne i biblioteket
              </button>
            )}
            {can && arr.requestsEnabled && (
              <button
                className="btn btn--primary btn--pill"
                disabled={!!busy}
                onClick={async () => {
                  const r = await send('movie', { kind: 'movie', tmdbId: movie.tmdbId });
                  if (r) {
                    setStatus(r.status === 'pending' ? 'requested' : r.status === 'failed' ? status : 'downloading');
                    onChanged?.();
                  }
                }}
                data-nav
              >
                {busy ? <Spinner size={16} /> : <Icon name="download" size={16} />} {label}
              </button>
            )}
            {status === 'requested' && <span className="arr-sheet__note">{arr.needsApproval ? 'Venter på godkjenning fra en administrator.' : 'Forespurt av en bruker – «Last ned» godkjenner den.'}</span>}
            {status === 'downloading' && <span className="arr-sheet__note">Lastes ned nå – følg med under Nedlastinger › På serveren.</span>}
            {!movie.libraryItemId && movie.digitalRelease && <span className="arr-sheet__note">Digital utgivelse {releaseLabel(movie.digitalRelease)}</span>}
          </div>
        </div>
      </div>
    </Modal>
  );
}

/* ───────────────────────────── Show sheet */
const epCode = (e: Pick<ArrEpisode, 'season' | 'episode'>) => `S${e.season} · E${e.episode}`;
const canDownload = (e: ArrEpisode) => e.status === 'missing' || e.status === 'unmonitored';

export function EpisodeRow({ ep, busy, onDownload }: { ep: ArrEpisode; busy: boolean; onDownload?: () => void }) {
  return (
    <div className="ep-row">
      <span className="ep-row__code">{epCode(ep)}</span>
      <div style={{ minWidth: 0 }}>
        <div className="ep-row__title">{ep.title || `Episode ${ep.episode}`}</div>
        {ep.airDateUtc && <div className="ep-row__date">{formatDate(ep.airDateUtc, { day: 'numeric', month: 'short', year: 'numeric' })}</div>}
      </div>
      <div className="ep-row__right">
        <EpisodeState status={ep.status} progress={ep.progress} />
        {onDownload && canDownload(ep) && (
          <button className="btn btn--secondary btn--sm btn--pill" disabled={busy} onClick={onDownload} data-nav aria-label={`Last ned ${epCode(ep)}`}>
            {busy ? <Spinner size={14} /> : <Icon name="download" size={14} />} Last ned
          </button>
        )}
      </div>
    </div>
  );
}

export function ShowSheet({ tvdbId, onClose, onChanged }: { tvdbId: number | string; onClose: () => void; onChanged?: () => void }) {
  const { data, error, loading, reload } = useAsync((signal) => arrApi.show(tvdbId, signal), [tvdbId]);
  return (
    <Modal title="Serie" onClose={onClose} size="lg">
      {loading && !data && <PageLoader />}
      {error && <ErrorState error={error} onRetry={reload} />}
      {data && <ShowSheetBody show={data} reload={reload} onChanged={onChanged} />}
    </Modal>
  );
}

function ShowSheetBody({ show, reload, onChanged }: { show: ArrShowDetail; reload: () => void; onChanged?: () => void }) {
  const navigate = useNavigate();
  const arr = useArr();
  const { send, busy } = useArrRequest();
  const regular = useMemo(() => show.seasons.filter((s) => s.seasonNumber > 0), [show.seasons]);
  const complete = (n: number) => {
    const s = show.seasons.find((x) => x.seasonNumber === n);
    return !!s && s.episodeCount > 0 && s.availableCount >= s.episodeCount;
  };
  const [checked, setChecked] = useState<Set<number>>(() => new Set(regular.filter((s) => !complete(s.seasonNumber) && !s.monitored).map((s) => s.seasonNumber)));
  const [mode, setMode] = useState<'seasons' | 'future'>('seasons');
  const [open, setOpen] = useState<number | null>(() => regular.find((s) => s.missingCount > 0)?.seasonNumber ?? regular[regular.length - 1]?.seasonNumber ?? null);
  useEffect(() => setChecked((c) => new Set([...c].filter((n) => regular.some((s) => s.seasonNumber === n)))), [regular]);

  const allOn = regular.length > 0 && regular.every((s) => checked.has(s.seasonNumber));
  const toggle = (n: number) =>
    setChecked((c) => {
      setMode('seasons');
      const next = new Set(c);
      if (next.has(n)) next.delete(n);
      else next.add(n);
      return next;
    });

  const done = () => {
    reload();
    onChanged?.();
  };
  const submit = async () => {
    const seasons = mode === 'future' ? 'future' : allOn ? 'all' : [...checked].sort((a, b) => a - b);
    const r = await send('show', { kind: 'show', tvdbId: show.tvdbId, seasons }, mode === 'future' ? 'Nye episoder lastes ned når de kommer' : 'Sesongene lastes ned');
    if (r) done();
  };
  const count = mode === 'future' ? 0 : checked.size;
  const verb = arr.needsApproval ? 'Be om' : 'Last ned';
  const mainLabel = mode === 'future' ? `${verb} nye episoder` : count === 0 ? 'Velg sesonger' : allOn ? `${verb} alle sesonger` : count === 1 ? `${verb} sesong ${[...checked][0]}` : `${verb} ${count} sesonger`;

  return (
    <div className="arr-sheet">
      <div className="arr-sheet__hero">
        {show.fanartUrl && <div className="arr-sheet__bg" style={{ backgroundImage: `url("${imageUrl(show.fanartUrl)}")` }} />}
        <div className="arr-sheet__poster">
          <Img src={show.posterUrl} title={show.title} width={300} />
        </div>
        <div className="arr-sheet__info">
          <div className="arr-sheet__title">{show.title}</div>
          <div className="arr-sheet__meta">
            {show.year && <span>{show.year}</span>}
            {show.network && <span>· {show.network}</span>}
            {show.officialRating && <span className="pill">{show.officialRating}</span>}
            <span>· {regular.length} {regular.length === 1 ? 'sesong' : 'sesonger'}</span>
            {show.missingCount > 0 && <span className="st-pill st-pill--missing"><span className="st-dot st-dot--missing" />{show.missingCount} mangler</span>}
          </div>
          {show.libraryItemId && (
            <button className="btn btn--white btn--sm btn--pill" onClick={() => navigate(`/item/${encodeURIComponent(show.libraryItemId!)}`)} data-nav>
              <Icon name="play" size={14} /> Åpne i biblioteket
            </button>
          )}
        </div>
      </div>
      <div className="arr-sheet__body">
        {show.overview && <p className="arr-sheet__overview">{show.overview}</p>}
        {arr.requestsEnabled && (
          <div className="season-tools">
            <button className={`chip chip--sm ${allOn && mode === 'seasons' ? 'is-active' : ''}`} onClick={() => (setMode('seasons'), setChecked(allOn ? new Set() : new Set(regular.map((s) => s.seasonNumber))))} data-nav>
              Alle sesonger
            </button>
            <button className={`chip chip--sm ${mode === 'future' ? 'is-active' : ''}`} onClick={() => setMode((m) => (m === 'future' ? 'seasons' : 'future'))} data-nav>
              Kun nye
            </button>
            <span className="spacer" />
            <button className="btn btn--primary btn--sm btn--pill" disabled={!!busy || (mode === 'seasons' && count === 0)} onClick={() => void submit()} data-nav>
              {busy === 'show' ? <Spinner size={14} /> : <Icon name="download" size={14} />} {mainLabel}
            </button>
          </div>
        )}
        {mode === 'future' && <p className="arr-sheet__note" style={{ margin: '0 0 12px' }}>Bare episoder som sendes fra nå av lastes ned automatisk.</p>}
        {show.episodesSource === 'none' && <p className="arr-sheet__note" style={{ margin: '0 0 12px' }}>Episodelisten vises når serien er lagt til i Sonarr.</p>}
        <div className="season-list">
          {show.seasons.map((s) => {
            const isOpen = open === s.seasonNumber;
            const full = complete(s.seasonNumber);
            return (
              <div className="season-row" key={s.seasonNumber}>
                <div className="season-row__head">
                  <button
                    className={`check ${checked.has(s.seasonNumber) && mode === 'seasons' ? 'is-on' : ''}`}
                    role="checkbox"
                    aria-checked={checked.has(s.seasonNumber) && mode === 'seasons'}
                    aria-label={`Velg ${s.title}`}
                    disabled={s.seasonNumber === 0 || !arr.requestsEnabled}
                    onClick={() => toggle(s.seasonNumber)}
                    data-nav
                  >
                    <Icon name="check" size={14} strokeWidth={3} />
                  </button>
                  <div>
                    <div className="season-row__name">{s.title}</div>
                    <div className="season-row__count">
                      {s.episodeCount ? `${s.availableCount} av ${s.episodeCount} episoder i biblioteket` : 'Ingen episoder ennå'}
                      {s.monitored && !full ? ' · følges' : ''}
                    </div>
                  </div>
                  {full ? <span className="st-pill st-pill--available"><span className="st-dot st-dot--available" />Komplett</span> : <span />}
                  <button className={`season-row__toggle ${isOpen ? 'is-open' : ''}`} onClick={() => setOpen(isOpen ? null : s.seasonNumber)} aria-expanded={isOpen} aria-label={isOpen ? 'Skjul episoder' : 'Vis episoder'} data-nav>
                    <Icon name="chevronDown" size={18} />
                  </button>
                </div>
                {isOpen && s.episodes.length > 0 && (
                  <div className="ep-list">
                    {s.episodes.map((e) => (
                      <EpisodeRow
                        key={`${e.season}:${e.episode}`}
                        ep={e}
                        busy={busy === `ep:${e.season}:${e.episode}`}
                        onDownload={arr.requestsEnabled ? () => void send(`ep:${e.season}:${e.episode}`, { kind: 'episodes', tvdbId: show.tvdbId, episodes: [{ season: e.season, episode: e.episode }] }, `${epCode(e)} lastes ned`).then((r) => r && done()) : undefined}
                      />
                    ))}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
}

/** Small progress bar used by queue / calendar rows */
export function ArrProgress({ value }: { value: number }) {
  return <ProgressBar value={value} />;
}
