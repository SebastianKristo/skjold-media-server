import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Link, Navigate, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { api } from '../../api/endpoints';
import type { Credit, ItemDetail, ItemSummary, MediaSource, UserData } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { ErrorState, PageLoader, Spinner } from '../../components/Feedback';
import { Icon, type IconName } from '../../components/Icon';
import { Img } from '../../components/Img';
import { MediaCard, PersonCard } from '../../components/MediaCard';
import { Menu, type MenuItem } from '../../components/Menu';
import { Shelf } from '../../components/Shelf';
import { useToast } from '../../components/Toast';
import {
  channelLabel,
  episodeCode,
  formatBytes,
  formatDate,
  formatRating,
  formatRemaining,
  formatRuntime,
  languageName,
  mediaBadges,
  subtitleLabel,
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
  useDocumentTitle(item?.type === 'episode' && item.showTitle ? `${item.showTitle} – ${item.title}` : item?.title);

  if (loading && !item) return <PageLoader />;
  if (error) return <div className="page page--padded-top"><ErrorState error={error} onRetry={reload} /></div>;
  if (!item) return null;
  if (item.type === 'season' && item.showId) {
    return <Navigate to={`/item/${encodeURIComponent(item.showId)}?season=${encodeURIComponent(item.id)}`} replace />;
  }
  return <DetailView key={item.id} item={item} reload={reload} setItem={(d) => setData(d)} />;
}

/** "1080p (HEVC Main 10)" */
function videoLabel(src: MediaSource | undefined): string | null {
  const v = src?.video;
  if (!v) return null;
  const h = Math.max(v.height, Math.round((v.width * 9) / 16));
  const res = v.width >= 3200 || h >= 2000 ? '4K' : h >= 1400 ? '1440p' : h >= 1000 ? '1080p' : h >= 700 ? '720p' : h >= 560 ? '576p' : `${v.height}p`;
  const codecs: Record<string, string> = { hevc: 'HEVC', h265: 'HEVC', h264: 'H.264', avc: 'H.264', av1: 'AV1', vp9: 'VP9', mpeg2video: 'MPEG-2', mpeg4: 'MPEG-4' };
  const codec = codecs[v.codec.toLowerCase()] ?? v.codec.toUpperCase();
  const extra = [codec, v.profile, v.hdr !== 'SDR' ? (v.hdr === 'DV' ? 'Dolby Vision' : v.hdr) : null].filter(Boolean);
  return `${res} (${extra.join(' ')})`;
}

/** "Engelsk (EAC3 5.1)" */
function audioLabel(src: MediaSource | undefined): string | null {
  const a = src?.audioTracks.find((t) => t.default) ?? src?.audioTracks[0];
  if (!a) return null;
  const atmos = /atmos/i.test(a.title ?? '') ? ' + Atmos' : '';
  return `${languageName(a.language)} (${a.codec.toUpperCase()} ${channelLabel(a.channels)}${atmos})`;
}

function DetailView({ item, reload, setItem }: { item: ItemDetail; reload: () => void; setItem: (d: ItemDetail) => void }) {
  const { user } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const [dialog, setDialog] = useState<Dialog>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [subChoice, setSubChoice] = useState<'auto' | 'off' | string>('auto');
  const isAdmin = !!user?.isAdmin;
  const isShow = item.type === 'show';
  const isEpisode = item.type === 'episode';

  // Open a dialog requested from a card menu (?action=edit|identify|download).
  useEffect(() => {
    const action = params.get('action');
    if (!action) return;
    const allowed: Record<string, boolean> = { edit: isAdmin, identify: isAdmin && !isEpisode, download: true, subtitles: !isShow };
    if (allowed[action]) setDialog(action as Dialog);
    const next = new URLSearchParams(params);
    next.delete('action');
    setParams(next, { replace: true });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // ----- seasons / episodes -----
  const seasons = item.seasons ?? [];
  const defaultSeason =
    seasons.find((s) => s.id === item.nextUp?.seasonId) ??
    seasons.find((s) => (s.unplayedCount ?? 0) > 0 && (s.seasonNumber ?? 0) > 0) ??
    seasons.find((s) => (s.seasonNumber ?? 0) > 0) ??
    seasons[0];
  const explicitSeason = params.get('season');
  const seasonId = explicitSeason ?? defaultSeason?.id ?? null;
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

  const similar = useAsync((signal) => (isEpisode ? Promise.resolve([]) : api.similar(item.id, signal)), [item.id]);

  // ----- play target -----
  const playTarget: ItemSummary | null = isShow ? item.nextUp ?? episodes?.[0] ?? null : item;
  const resumePos = playTarget && !playTarget.userData.played ? playTarget.userData.position : 0;
  const canResume = resumePos > 30;
  const firstSeasonNo = seasons.find((s) => (s.seasonNumber ?? 0) > 0)?.seasonNumber ?? seasons[0]?.seasonNumber ?? 1;
  const startedShow = isShow && !!item.nextUp && !(item.nextUp.seasonNumber === firstSeasonNo && (item.nextUp.episodeNumber ?? 1) <= 1);
  const playLabel = canResume ? 'Fortsett' : startedShow ? 'Neste episode' : 'Spill av';
  const subQuery = subChoice === 'auto' ? '' : `sub=${encodeURIComponent(subChoice)}`;
  const playHref = (target: ItemSummary, fromStart = false) =>
    `/play/${encodeURIComponent(target.id)}${[fromStart ? 't=0' : '', subQuery].filter(Boolean).length ? `?${[fromStart ? 't=0' : '', subQuery].filter(Boolean).join('&')}` : ''}`;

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

  const share = async () => {
    const url = window.location.origin + `/item/${encodeURIComponent(item.id)}`;
    try {
      await navigator.clipboard.writeText(url);
      notify('Lenken er kopiert', 'success');
    } catch {
      notify(url);
    }
  };

  const source = item.mediaSources[0];
  const qualityBadges = item.badges?.length ? item.badges : mediaBadges(source);
  const directors = item.crew.filter((c) => /direct|regi/i.test(c.role));
  const writers = item.crew.filter((c) => /writ|screenplay|manus|creator|skaper/i.test(c.role));
  const subtitleTracks = source?.subtitleTracks ?? [];

  const menuItems: (MenuItem | 'separator')[] = useMemo(
    () => [
      { label: 'Spill av fra start', icon: 'replay10', onSelect: () => playTarget && navigate(playHref(playTarget, true)), hidden: !canResume || !playTarget },
      { label: 'Undertekster', icon: 'subtitles', onSelect: () => setDialog('subtitles'), hidden: isShow },
      ...(isAdmin
        ? ([
            'separator',
            { label: 'Fiks treff', icon: 'link', onSelect: () => setDialog('identify'), hidden: isEpisode },
            { label: 'Rediger metadata', icon: 'edit', onSelect: () => setDialog('edit') },
            { label: 'Oppdater metadata', icon: 'refresh', onSelect: refresh },
            { label: 'Rediger intro/rulletekst', icon: 'scissors', onSelect: () => setDialog('segments') },
          ] as (MenuItem | 'separator')[])
        : []),
    ],
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [isAdmin, isShow, item, canResume, playTarget, subChoice],
  );

  // ----- header texts -----
  const mainTitle = isEpisode && item.showTitle ? item.showTitle : item.title;
  const subtitle = isEpisode ? item.title : isShow && explicitSeason && season ? season.title || `Sesong ${season.seasonNumber}` : null;
  const runtime = isShow ? (item.childCount ? `${item.childCount} ${item.childCount === 1 ? 'sesong' : 'sesonger'}` : null) : formatRuntime(item.runtime);
  const date = formatDate(item.premiereDate) ?? (item.year ? String(item.year) : null);
  const rating = formatRating(item.rating);

  const caption: ReactNode = isShow
    ? item.nextUp
      ? `Neste – ${episodeCode(item.nextUp)}`
      : item.userData.played
        ? <><Icon name="check" size={15} strokeWidth={2.6} /> Sett</>
        : null
    : item.userData.played
      ? <><Icon name="check" size={15} strokeWidth={2.6} /> Sett</>
      : canResume
        ? formatRemaining(item)
        : null;

  const art = isEpisode ? item.thumbUrl ?? item.backdropUrl : item.posterUrl;
  const bg = item.backdropUrl ?? (isEpisode ? item.thumbUrl : null) ?? item.posterUrl;
  const unplayed = isShow && !item.userData.played ? item.unplayedCount ?? 0 : 0;

  const people: Credit[] = useMemo(() => {
    const seen = new Set<string>();
    return [...item.cast.slice(0, 40), ...directors, ...writers].filter((c) => {
      const k = c.personId + '|' + c.role;
      if (seen.has(k)) return false;
      seen.add(k);
      return true;
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [item]);

  const subLabel =
    subChoice === 'off'
      ? 'Av'
      : subChoice === 'auto'
        ? user?.preferences.subtitleMode === 'off' || !subtitleTracks.length
          ? 'Av'
          : 'Auto'
        : subtitleLabel(subtitleTracks.find((t) => t.id === subChoice) ?? subtitleTracks[0]);

  return (
    <div className="detail">
      <div className="detail__bg" aria-hidden>
        <Img src={bg} title={item.title} width={780} showTitle={false} eager />
        <div className="detail__bg-tint" />
      </div>

      <div className="detail__content">
        <div className="detail__top page">
          <div className={`detail__art ${isEpisode ? 'detail__art--wide' : ''}`}>
            <div className="detail__poster">
              <Img src={art} title={item.title} width={isEpisode ? 780 : 500} eager />
              {unplayed > 0 && <span className="card__corner detail__corner">{unplayed}</span>}
            </div>
            {caption && <div className="detail__caption">{caption}</div>}
          </div>

          <div className="detail__info">
            {isEpisode && item.showId ? (
              <h1 className="detail__title">
                <Link to={`/item/${encodeURIComponent(item.showId)}${item.seasonId ? `?season=${encodeURIComponent(item.seasonId)}` : ''}`}>{mainTitle}</Link>
              </h1>
            ) : (
              <h1 className="detail__title">{mainTitle}</h1>
            )}
            {subtitle && <div className="detail__subtitle">{subtitle}</div>}
            {isEpisode && (item.seasonNumber != null || item.episodeNumber != null) && (
              <div className="detail__se">
                {item.seasonNumber != null && <span>Sesong {item.seasonNumber}</span>}
                {item.episodeNumber != null && (
                  <span>
                    Episode {item.episodeNumber}
                    {item.episodeEnd && item.episodeEnd !== item.episodeNumber ? `–${item.episodeEnd}` : ''}
                  </span>
                )}
              </div>
            )}
            <div className="detail__meta">
              {item.officialRating && <span className="age-box">{item.officialRating}</span>}
              {date && <span>{date}</span>}
              {runtime && <span>{runtime}</span>}
              {item.genres.length > 0 && <span className="detail__genres">{item.genres.slice(0, 3).join(', ')}</span>}
            </div>
            {(rating || qualityBadges.length > 0) && (
              <div className="detail__ratings">
                {rating && (
                  <span className="rating-chip" title="Vurdering fra TMDB">
                    <Icon name="star" size={15} filled className="rating-chip__star" />
                    {rating}
                    <span className="rating-chip__src">TMDB</span>
                  </span>
                )}
                {qualityBadges.map((b) => (
                  <span key={b} className="qbadge qbadge--inline">
                    {b}
                  </span>
                ))}
              </div>
            )}

            <div className="detail__actions">
              {playTarget ? (
                <button className="btn btn--play" onClick={() => navigate(playHref(playTarget))} data-nav>
                  <Icon name="play" size={20} />
                  {playLabel}
                  {isShow && playTarget.type === 'episode' && <span className="btn--play__ep">{episodeCode(playTarget)}</span>}
                </button>
              ) : isShow && !episodes ? (
                <button className="btn btn--play" disabled>
                  <Spinner size={18} />
                </button>
              ) : null}
              <ActionButton
                icon="heart"
                filled={item.userData.favorite}
                on={item.userData.favorite}
                label={item.userData.favorite ? 'Fjern fra favoritter' : 'Legg til i favoritter'}
                onClick={toggleFavorite}
                disabled={busy === 'fav'}
              />
              <button
                className={`dbtn ${item.userData.played ? 'is-on' : ''}`}
                onClick={togglePlayed}
                disabled={busy === 'played'}
                aria-pressed={item.userData.played}
                aria-label={item.userData.played ? 'Merk som usett' : 'Merk som sett'}
                title={item.userData.played ? 'Sett – merk som usett' : 'Merk som sett'}
                data-nav
              >
                {item.userData.played ? <CheckFilled /> : <Icon name="checkCircle" size={26} />}
              </button>
              <ActionButton icon="download" label="Last ned" onClick={() => setDialog('download')} />
              {isAdmin && <ActionButton icon="pencil" label="Rediger metadata" onClick={() => setDialog('edit')} />}
              <ActionButton icon="share" label="Del – kopier lenke" onClick={share} />
              {item.trailerUrl && (
                <a href={item.trailerUrl} target="_blank" rel="noreferrer" className="dbtn" title="Trailer" aria-label="Trailer" data-nav>
                  <Icon name="film" size={24} />
                </a>
              )}
              <Menu label="Flere valg" items={menuItems} buttonClassName="dbtn" align="left" trigger={<Icon name="more" size={26} strokeWidth={3} />} />
              {busy === 'refresh' && <Spinner size={20} />}
            </div>

            {item.tagline && <p className="detail__tagline">{item.tagline}</p>}
            {item.overview && <Overview text={item.overview} />}

            <dl className="tech">
              <div className="tech__col">
                {isShow ? (
                  <>
                    {writers.length > 0 && <TechRow label="Skapt av">{people2links(writers.slice(0, 4))}</TechRow>}
                    {item.studios.length > 0 && <TechRow label="Studio">{item.studios.slice(0, 3).join(', ')}</TechRow>}
                  </>
                ) : (
                  <>
                    {directors.length > 0 && <TechRow label="Regi">{people2links(directors.slice(0, 3))}</TechRow>}
                    {writers.length > 0 && <TechRow label="Manus">{people2links(writers.slice(0, 4))}</TechRow>}
                  </>
                )}
              </div>
              <div className="tech__col">
                {isShow ? (
                  <>
                    {item.status && (
                      <TechRow label="Status">{item.status === 'Ended' ? 'Avsluttet' : item.status === 'Returning Series' ? 'Pågående' : item.status}</TechRow>
                    )}
                    {item.premiereDate && <TechRow label="Første episode">{formatDate(item.premiereDate)}</TechRow>}
                  </>
                ) : (
                  <>
                    {videoLabel(source) && <TechRow label="Video">{videoLabel(source)}</TechRow>}
                    {audioLabel(source) && <TechRow label="Lyd">{audioLabel(source)}</TechRow>}
                    {source && (
                      <TechRow label="Undertekster">
                        <Menu
                          label="Velg undertekster for neste avspilling"
                          buttonClassName="sub-pick"
                          align="left"
                          tooltip={false}
                          trigger={
                            <>
                              {subLabel}
                              <Icon name="caretDown" size={16} />
                            </>
                          }
                          items={[
                            { label: 'Automatisk (fra innstillinger)', checked: subChoice === 'auto', onSelect: () => setSubChoice('auto') },
                            { label: 'Av', checked: subChoice === 'off', onSelect: () => setSubChoice('off') },
                            ...subtitleTracks.map((t) => ({ label: subtitleLabel(t), checked: subChoice === t.id, onSelect: () => setSubChoice(t.id) })),
                          ]}
                        />
                      </TechRow>
                    )}
                  </>
                )}
              </div>
            </dl>
          </div>
        </div>

        {people.length > 0 && (
          <Shelf title="Skuespillere og team" variant="person">
            {people.map((c) => (
              <PersonCard key={c.personId + c.role} id={c.personId} name={c.name} role={c.role} profileUrl={c.profileUrl} />
            ))}
          </Shelf>
        )}

        {isShow && seasons.length > 0 && (
          <section className="seasons page">
            {seasons.length > 1 && (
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
            )}
            <h2 className="shelf__title seasons__title">
              {episodes ? `${episodes.length} ${episodes.length === 1 ? 'episode' : 'episoder'}` : 'Episoder'}
              {seasons.length === 1 && season && <span className="seasons__name">{season.title || `Sesong ${season.seasonNumber}`}</span>}
            </h2>
            {episodesError && <ErrorState error={episodesError} onRetry={loadEpisodes} />}
            {!episodes && !episodesError && <PageLoader />}
            {episodes && episodes.length === 0 && <p className="muted">Ingen episoder i denne sesongen.</p>}
            {episodes && episodes.length > 0 && <EpisodeList episodes={episodes} onTogglePlayed={toggleEpisodePlayed} />}
          </section>
        )}

        {similar.data && similar.data.length > 0 && (
          <Shelf title="Mer som dette">
            {similar.data.map((s) => (
              <MediaCard key={s.id} item={s} />
            ))}
          </Shelf>
        )}

        {(source || item.originalTitle || item.externalIds.imdb) && (
          <section className="detail__facts page">
            <h2 className="shelf__title">Informasjon</h2>
            <dl className="facts">
              {item.originalTitle && item.originalTitle !== item.title && <Fact label="Originaltittel">{item.originalTitle}</Fact>}
              {!isShow && item.studios.length > 0 && <Fact label="Studio">{item.studios.join(', ')}</Fact>}
              {source && (
                <Fact label="Fil">
                  {source.container.toUpperCase()} · {formatBytes(source.size)}
                  {source.bitrate ? ` · ${(source.bitrate / 1_000_000).toLocaleString('nb-NO', { maximumFractionDigits: 1 })} Mbps` : ''}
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
        )}
      </div>

      {dialog === 'identify' && <IdentifyDialog item={item} onClose={() => setDialog(null)} onDone={(d) => { setItem(d); setDialog(null); }} />}
      {dialog === 'edit' && <EditMetadataDialog item={item} onClose={() => setDialog(null)} onDone={(d) => { setItem(d); setDialog(null); }} />}
      {dialog === 'segments' && <SegmentsDialog item={item} onClose={() => setDialog(null)} onSaved={() => { setDialog(null); reload(); }} />}
      {dialog === 'subtitles' && <SubtitlesDialog item={item} onClose={() => setDialog(null)} onChanged={reload} />}
      {dialog === 'download' && <DownloadDialog item={item} season={season} onClose={() => setDialog(null)} />}
    </div>
  );
}

function people2links(list: Credit[]): ReactNode {
  return list.map((c, i) => (
    <span key={c.personId + c.role}>
      {i > 0 && ', '}
      <Link to={`/person/${encodeURIComponent(c.personId)}`}>{c.name}</Link>
    </span>
  ));
}

function ActionButton({
  icon,
  label,
  onClick,
  on,
  filled,
  disabled,
}: {
  icon: IconName;
  label: string;
  onClick: () => void;
  on?: boolean;
  filled?: boolean;
  disabled?: boolean;
}) {
  return (
    <button
      className={`dbtn ${on ? 'is-on' : ''}`}
      onClick={onClick}
      disabled={disabled}
      aria-label={label}
      title={label}
      aria-pressed={on === undefined ? undefined : on}
      data-nav
    >
      <Icon name={icon} size={24} filled={filled} />
    </button>
  );
}

function CheckFilled() {
  return (
    <svg width={26} height={26} viewBox="0 0 24 24" aria-hidden="true">
      <circle cx="12" cy="12" r="10" fill="currentColor" />
      <path d="M7.6 12.3l2.9 2.9 5.6-5.6" fill="none" stroke="var(--check-ink, #141416)" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

function Overview({ text }: { text: string }) {
  const ref = useRef<HTMLParagraphElement>(null);
  const [open, setOpen] = useState(false);
  const [overflows, setOverflows] = useState(false);

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const measure = () => {
      if (open) return;
      setOverflows(el.scrollHeight > el.clientHeight + 2);
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, [text, open]);

  return (
    <div className="overview">
      <p ref={ref} className={`overview__text ${open ? 'is-open' : ''}`} id="overview-text">
        {text}
      </p>
      {(overflows || open) && (
        <button className="overview__toggle" onClick={() => setOpen((o) => !o)} aria-expanded={open} aria-controls="overview-text" data-nav>
          {open ? 'Mindre' : 'Mer'}
          <Icon name={open ? 'chevronUp' : 'chevronDown'} size={16} strokeWidth={2.4} />
        </button>
      )}
    </div>
  );
}

function TechRow({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="tech__row">
      <dt>{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="fact">
      <dt>{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}
