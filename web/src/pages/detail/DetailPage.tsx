import { useCallback, useEffect, useMemo, useState } from 'react';
import { Link, Navigate, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { api } from '../../api/endpoints';
import type { ItemDetail, ItemSummary, UserData } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { ErrorState, PageLoader, Pill, ProgressBar, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Img } from '../../components/Img';
import { MediaCard, PersonCard } from '../../components/MediaCard';
import { Menu, type MenuItem } from '../../components/Menu';
import { Shelf } from '../../components/Shelf';
import { useToast } from '../../components/Toast';
import {
  episodeCode,
  formatBytes,
  formatClock,
  formatDate,
  formatRating,
  formatRuntime,
  mediaBadges,
} from '../../utils/format';
import { errorMessage, useAsync, useDocumentTitle } from '../../utils/hooks';
import { DownloadDialog } from './DownloadDialog';
import { EditMetadataDialog } from './EditMetadataDialog';
import { EpisodeList } from './EpisodeList';
import { IdentifyDialog } from './IdentifyDialog';
import { SegmentsDialog } from './SegmentsDialog';
import { SubtitlesDialog } from './SubtitlesDialog';

type Dialog = null | 'identify' | 'edit' | 'segments' | 'subtitles' | 'download';

export function DetailPage() {
  const { id = '' } = useParams();
  const { data: item, error, loading, reload, setData } = useAsync((signal) => api.item(id, signal), [id]);
  useDocumentTitle(item?.title);

  if (loading && !item) return <PageLoader />;
  if (error) return <div className="page page--padded-top"><ErrorState error={error} onRetry={reload} /></div>;
  if (!item) return null;
  if (item.type === 'season' && item.showId) {
    return <Navigate to={`/item/${encodeURIComponent(item.showId)}?season=${encodeURIComponent(item.id)}`} replace />;
  }
  return <DetailView key={item.id} item={item} reload={reload} setItem={(d) => setData(d)} />;
}

function DetailView({ item, reload, setItem }: { item: ItemDetail; reload: () => void; setItem: (d: ItemDetail) => void }) {
  const { user } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const [dialog, setDialog] = useState<Dialog>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const isAdmin = !!user?.isAdmin;
  const isShow = item.type === 'show';

  // ----- seasons / episodes -----
  const seasons = item.seasons ?? [];
  const defaultSeason =
    seasons.find((s) => s.id === item.nextUp?.seasonId) ??
    seasons.find((s) => (s.unplayedCount ?? 0) > 0 && (s.seasonNumber ?? 0) > 0) ??
    seasons.find((s) => (s.seasonNumber ?? 0) > 0) ??
    seasons[0];
  const seasonId = params.get('season') ?? defaultSeason?.id ?? null;
  const season = seasons.find((s) => s.id === seasonId) ?? null;
  const [episodes, setEpisodes] = useState<ItemSummary[] | null>(null);
  const [episodesError, setEpisodesError] = useState<string | null>(null);

  const loadEpisodes = useCallback(() => {
    if (!isShow || !seasonId) return;
    setEpisodesError(null);
    api
      .children(seasonId)
      .then(setEpisodes)
      .catch((e) => setEpisodesError(errorMessage(e)));
  }, [isShow, seasonId]);
  useEffect(() => {
    setEpisodes(null);
    loadEpisodes();
  }, [loadEpisodes]);

  const similar = useAsync((signal) => (item.type === 'episode' ? Promise.resolve([]) : api.similar(item.id, signal)), [item.id]);

  // ----- play target -----
  const playTarget: ItemSummary | null = isShow ? item.nextUp ?? episodes?.[0] ?? null : item;
  const resumePos = playTarget && !playTarget.userData.played ? playTarget.userData.position : 0;
  const canResume = resumePos > 30;

  const updateUserData = (ud: UserData) => setItem({ ...item, userData: ud });

  const togglePlayed = async () => {
    setBusy('played');
    try {
      const ud = await api.setPlayed(item.id, !item.userData.played);
      updateUserData(ud);
      if (isShow) {
        loadEpisodes();
        reload();
      }
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const toggleFavorite = async () => {
    setBusy('fav');
    try {
      updateUserData(await api.setFavorite(item.id, !item.userData.favorite));
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const toggleEpisodePlayed = async (ep: ItemSummary) => {
    try {
      const ud = await api.setPlayed(ep.id, !ep.userData.played);
      setEpisodes((eps) => eps?.map((e) => (e.id === ep.id ? { ...e, userData: ud } : e)) ?? null);
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  const refresh = async () => {
    setBusy('refresh');
    try {
      setItem(await api.refresh(item.id));
      notify('Metadata oppdatert', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const source = item.mediaSources[0];
  const badges = mediaBadges(source);
  const directors = item.crew.filter((c) => /direct|regi/i.test(c.role));
  const writers = item.crew.filter((c) => /writ|screenplay|manus|creator|skaper/i.test(c.role));

  const pills = [
    item.type === 'episode' ? episodeCode(item) : null,
    item.year ? String(item.year) : null,
    formatRating(item.rating) ? `★ ${formatRating(item.rating)}` : null,
    item.type !== 'show' ? formatRuntime(item.runtime) : item.childCount ? `${item.childCount} ${item.childCount === 1 ? 'sesong' : 'sesonger'}` : null,
    item.officialRating,
  ].filter(Boolean) as string[];

  const menuItems: (MenuItem | 'separator')[] = useMemo(
    () => [
      { label: 'Undertekster', icon: 'subtitles', onSelect: () => setDialog('subtitles'), hidden: isShow },
      { label: item.userData.played ? 'Merk som usett' : 'Merk som sett', icon: 'check', onSelect: togglePlayed },
      ...(isAdmin
        ? ([
            'separator',
            { label: 'Fiks treff', icon: 'link', onSelect: () => setDialog('identify'), hidden: item.type === 'episode' },
            { label: 'Rediger metadata', icon: 'edit', onSelect: () => setDialog('edit') },
            { label: 'Oppdater metadata', icon: 'refresh', onSelect: refresh },
            { label: 'Rediger intro/rulletekst', icon: 'scissors', onSelect: () => setDialog('segments') },
          ] as (MenuItem | 'separator')[])
        : []),
    ],
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [isAdmin, isShow, item],
  );

  return (
    <div className="detail">
      <div className="detail__backdrop" aria-hidden>
        <Img src={item.backdropUrl ?? item.thumbUrl} title={item.title} width={1920} showTitle={false} eager />
        <div className="detail__scrim" />
      </div>

      <div className="detail__content">
        <div className="detail__hero">
          {item.type !== 'episode' && (
            <div className="detail__poster">
              <Img src={item.posterUrl} title={item.title} width={500} eager />
            </div>
          )}
          <div className="detail__info">
            {item.type === 'episode' && item.showId && (
              <Link to={`/item/${encodeURIComponent(item.showId)}${item.seasonId ? `?season=${encodeURIComponent(item.seasonId)}` : ''}`} className="detail__show-link">
                {item.showTitle}
              </Link>
            )}
            {item.logoUrl && item.type !== 'episode' ? (
              <>
                <Img src={item.logoUrl} title={item.title} width={800} className="detail__logo" showTitle={false} eager />
                <h1 className="sr-only">{item.title}</h1>
              </>
            ) : (
              <h1 className="detail__title">{item.title}</h1>
            )}
            <div className="pills">
              {pills.map((p) => (
                <Pill key={p}>{p}</Pill>
              ))}
              {badges.map((b) => (
                <Pill key={b} accent>
                  {b}
                </Pill>
              ))}
              {item.genres.length > 0 && <span className="detail__genres">{item.genres.join(', ')}</span>}
            </div>

            <div className="detail__actions">
              {playTarget ? (
                <button className="btn btn--primary btn--lg detail__play" onClick={() => navigate(`/play/${encodeURIComponent(playTarget.id)}`)} data-nav>
                  <Icon name="play" size={20} />
                  <span>
                    {canResume ? 'Fortsett' : 'Spill av'}
                    {isShow && playTarget.type === 'episode' && <span className="detail__play-ep"> {episodeCode(playTarget)}</span>}
                  </span>
                  {canResume && playTarget.runtime ? (
                    <span className="detail__play-progress">
                      <ProgressBar value={playTarget.userData.progress} />
                      <span className="tabular">{formatClock(resumePos)}</span>
                    </span>
                  ) : null}
                </button>
              ) : isShow && !episodes ? (
                <button className="btn btn--primary btn--lg" disabled>
                  <Spinner size={18} />
                </button>
              ) : null}
              {canResume && playTarget && (
                <button className="btn btn--glass" onClick={() => navigate(`/play/${encodeURIComponent(playTarget.id)}?t=0`)} data-nav>
                  <Icon name="replay10" size={18} /> Fra start
                </button>
              )}
              {item.trailerUrl && (
                <a href={item.trailerUrl} target="_blank" rel="noreferrer" className="icon-btn icon-btn--glass icon-btn--lg" title="Trailer" aria-label="Trailer" data-nav>
                  <Icon name="film" size={22} />
                </a>
              )}
              <button
                className={`icon-btn icon-btn--glass icon-btn--lg ${item.userData.played ? 'is-on' : ''}`}
                onClick={togglePlayed}
                disabled={busy === 'played'}
                aria-pressed={item.userData.played}
                title={item.userData.played ? 'Sett – merk som usett' : 'Merk som sett'}
                aria-label={item.userData.played ? 'Merk som usett' : 'Merk som sett'}
                data-nav
              >
                <Icon name="check" size={22} strokeWidth={2.4} />
              </button>
              <button
                className={`icon-btn icon-btn--glass icon-btn--lg ${item.userData.favorite ? 'is-fav' : ''}`}
                onClick={toggleFavorite}
                disabled={busy === 'fav'}
                aria-pressed={item.userData.favorite}
                title={item.userData.favorite ? 'Fjern fra favoritter' : 'Legg til i favoritter'}
                aria-label={item.userData.favorite ? 'Fjern fra favoritter' : 'Legg til i favoritter'}
                data-nav
              >
                <Icon name="heart" size={22} filled={item.userData.favorite} />
              </button>
              <button className="icon-btn icon-btn--glass icon-btn--lg" onClick={() => setDialog('download')} title="Last ned" aria-label="Last ned" data-nav>
                <Icon name="download" size={22} />
              </button>
              <Menu label="Flere valg" items={menuItems} buttonClassName="icon-btn icon-btn--glass icon-btn--lg" align="left" />
              {busy === 'refresh' && <Spinner size={20} />}
            </div>

            {item.tagline && <p className="detail__tagline">{item.tagline}</p>}
            {item.overview && <p className="detail__overview">{item.overview}</p>}
            {(directors.length > 0 || writers.length > 0) && (
              <dl className="detail__crew">
                {directors.length > 0 && (
                  <div>
                    <dt>Regi</dt>
                    <dd>{directors.map((c) => <Link key={c.personId + c.role} to={`/person/${encodeURIComponent(c.personId)}`}>{c.name}</Link>)}</dd>
                  </div>
                )}
                {writers.length > 0 && (
                  <div>
                    <dt>{isShow ? 'Skapt av' : 'Manus'}</dt>
                    <dd>{writers.slice(0, 4).map((c) => <Link key={c.personId + c.role} to={`/person/${encodeURIComponent(c.personId)}`}>{c.name}</Link>)}</dd>
                  </div>
                )}
              </dl>
            )}
          </div>
        </div>

        {isShow && seasons.length > 0 && (
          <section className="seasons">
            <div className="seasons__picker" role="tablist" aria-label="Sesonger">
              {seasons.map((s) => (
                <button
                  key={s.id}
                  role="tab"
                  aria-selected={s.id === seasonId}
                  className={`season-tab ${s.id === seasonId ? 'is-active' : ''}`}
                  onClick={() => setParams({ season: s.id }, { replace: true })}
                  data-nav
                >
                  {s.title || `Sesong ${s.seasonNumber}`}
                  {s.unplayedCount ? <span className="season-tab__count">{s.unplayedCount}</span> : null}
                </button>
              ))}
            </div>
            {episodesError && <ErrorState error={episodesError} onRetry={loadEpisodes} />}
            {!episodes && !episodesError && <PageLoader />}
            {episodes && episodes.length === 0 && <p className="muted">Ingen episoder i denne sesongen.</p>}
            {episodes && episodes.length > 0 && <EpisodeList episodes={episodes} onTogglePlayed={toggleEpisodePlayed} />}
          </section>
        )}

        {item.cast.length > 0 && (
          <Shelf title="Skuespillere" variant="person">
            {item.cast.slice(0, 30).map((c) => (
              <PersonCard key={c.personId + c.role} id={c.personId} name={c.name} role={c.role} profileUrl={c.profileUrl} />
            ))}
          </Shelf>
        )}

        {similar.data && similar.data.length > 0 && (
          <Shelf title="Mer som dette">
            {similar.data.map((s) => (
              <MediaCard key={s.id} item={s} />
            ))}
          </Shelf>
        )}

        <section className="detail__facts">
          <h2 className="section-title">Informasjon</h2>
          <dl className="facts">
            {item.originalTitle && item.originalTitle !== item.title && (
              <Fact label="Originaltittel">{item.originalTitle}</Fact>
            )}
            {item.premiereDate && <Fact label={isShow ? 'Første episode' : 'Premiere'}>{formatDate(item.premiereDate)}</Fact>}
            {item.status && <Fact label="Status">{item.status === 'Ended' ? 'Avsluttet' : item.status === 'Returning Series' ? 'Pågående' : item.status}</Fact>}
            {item.studios.length > 0 && <Fact label="Studio">{item.studios.join(', ')}</Fact>}
            {source?.video && (
              <Fact label="Video">
                {source.video.codec.toUpperCase()} · {source.video.width}×{source.video.height}
                {source.video.hdr !== 'SDR' ? ` · ${source.video.hdr}` : ''}
              </Fact>
            )}
            {source && (
              <Fact label="Fil">
                {source.container.toUpperCase()} · {formatBytes(source.size)}
                {source.bitrate ? ` · ${(source.bitrate / 1_000_000).toFixed(1)} Mbps` : ''}
              </Fact>
            )}
            {item.externalIds.imdb && (
              <Fact label="IMDb">
                <a href={`https://www.imdb.com/title/${item.externalIds.imdb}/`} target="_blank" rel="noreferrer">
                  {item.externalIds.imdb}
                </a>
              </Fact>
            )}
          </dl>
        </section>
      </div>

      {dialog === 'identify' && <IdentifyDialog item={item} onClose={() => setDialog(null)} onDone={(d) => { setItem(d); setDialog(null); }} />}
      {dialog === 'edit' && <EditMetadataDialog item={item} onClose={() => setDialog(null)} onDone={(d) => { setItem(d); setDialog(null); }} />}
      {dialog === 'segments' && <SegmentsDialog item={item} onClose={() => setDialog(null)} onSaved={() => { setDialog(null); reload(); }} />}
      {dialog === 'subtitles' && <SubtitlesDialog item={item} onClose={() => setDialog(null)} onChanged={reload} />}
      {dialog === 'download' && <DownloadDialog item={item} season={season} onClose={() => setDialog(null)} />}
    </div>
  );
}

function Fact({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="fact">
      <dt>{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}
