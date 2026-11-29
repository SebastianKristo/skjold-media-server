// Detail pages for movies, shows, seasons and episodes, laid out like Plex Web:
// header row (library + server, ⋮ · image toggle, size slider, grid, ‹ list ›), artwork left, info right,
// then cast, seasons / episodes and «Lignende». The whole content area is tinted with the artwork's colours.
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react';
import { Link, Navigate, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { api } from '../../api/endpoints';
import type { Credit, ItemDetail, ItemSummary, Library, MediaSource, UserData } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { ErrorState, PageLoader, Spinner } from '../../components/Feedback';
import { Icon, type IconName } from '../../components/Icon';
import { Img } from '../../components/Img';
import { LibraryMenu } from '../../components/LibraryMenu';
import { MediaCard, PersonCard } from '../../components/MediaCard';
import { Menu, type MenuItem } from '../../components/Menu';
import { PageHeader, posterVars, usePosterSize } from '../../components/PageHeader';
import { playHref, resumePosition } from '../../components/PlayContext';
import { libraryHref, useShellData } from '../../components/ShellData';
import { Shelf } from '../../components/Shelf';
import { useToast } from '../../components/Toast';
import { UserAvatar } from '../../components/UserAvatar';
import { castItem, chromecastSupported, useCast } from '../../player/cast';
import { channelLabel, creditRole, crewGroups, episodeCode, formatDate, formatRating, formatRemaining, formatRuntime, languageName, mediaBadges, subtitleLabel } from '../../utils/format';
import { errorMessage, useAsync, useDocumentTitle } from '../../utils/hooks';
import { readLocal, writeLocal } from '../../utils/storage';
import { usePalette } from './artwork';
import { DownloadDialog } from './DownloadDialog';
import { EditMetadataDialog } from './EditMetadataDialog';
import { IdentifyDialog } from './IdentifyDialog';
import { RatingDialog } from './RatingDialog';
import { SegmentsDialog } from './SegmentsDialog';
import { SiblingStepper } from './SiblingStepper';
import { SubtitlesDialog } from './SubtitlesDialog';
import { admin } from '../../api/admin';
import { MissingEpisodes } from '../../components/arr/MissingEpisodes';

type Dialog = null | 'identify' | 'edit' | 'segments' | 'subtitles' | 'download' | 'rating';
const BACKDROP_KEY = 'skjold.detailBackdrop';

export function DetailPage() {
  const { id = '' } = useParams();
  const [params] = useSearchParams();
  const { data: item, error, loading, reload, setData } = useAsync((signal) => api.item(id, signal), [id]);
  useDocumentTitle(item?.type === 'episode' && item.showTitle ? `${item.showTitle} – ${item.title}` : item?.type === 'season' && item.showTitle ? `${item.showTitle} – ${item.title}` : item?.title);

  if (loading && !item) return <PageLoader />;
  if (error) return <div className="page page--padded-top"><ErrorState error={error} onRetry={reload} /></div>;
  if (!item) return null;
  // Old links (/item/<show>?season=<id>) open the season page.
  const legacySeason = item.type === 'show' ? params.get('season') : null;
  if (legacySeason) return <Navigate to={`/item/${encodeURIComponent(legacySeason)}`} replace />;
  return <DetailView key={item.id} item={item} reload={reload} setItem={(d) => setData(d)} />;
}

/** "720p (HEVC Main 10)" */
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

/** «Familie, Drama og mer» */
function genreLine(genres: string[]): string | null {
  if (!genres.length) return null;
  if (genres.length <= 2) return genres.join(' og ');
  return `${genres.slice(0, 2).join(', ')} og mer`;
}

/** The library an item lives in (ItemSummary has no libraryId): the only library of its kind, or looked up by title. */
function useItemLibrary(item: ItemDetail): Library | null {
  const { libraries } = useShellData();
  const [found, setFound] = useState<Library | null>(null);
  const kind = item.type === 'movie' ? 'movies' : 'shows';
  const rootId = item.type === 'movie' || item.type === 'show' ? item.id : item.showId;
  const rootTitle = item.type === 'movie' || item.type === 'show' ? item.title : item.showTitle;
  const candidates = useMemo(() => (libraries ?? []).filter((l) => l.type === kind), [libraries, kind]);
  useEffect(() => {
    if (candidates.length <= 1 || !rootId || !rootTitle) return;
    let alive = true;
    (async () => {
      for (const lib of candidates) {
        const res = await api.items({ libraryId: lib.id, type: kind === 'movies' ? 'movie' : 'show', search: rootTitle, limit: 50 }).catch(() => null);
        if (res?.items.some((i) => i.id === rootId)) {
          if (alive) setFound(lib);
          return;
        }
      }
    })();
    return () => {
      alive = false;
    };
  }, [candidates, rootId, rootTitle, kind]);
  return candidates.length === 1 ? candidates[0] : found;
}

function DetailView({ item, reload, setItem }: { item: ItemDetail; reload: () => void; setItem: (d: ItemDetail) => void }) {
  const { user, system } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const [dialog, setDialog] = useState<Dialog>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [subChoice, setSubChoice] = useState<'auto' | 'off' | string>('auto');
  const [size, setSize] = usePosterSize();
  const [showBackdrop, setShowBackdrop] = useState<boolean>(() => readLocal(BACKDROP_KEY, false));
  const [myRating, setMyRating] = useState<number | null>(null);
  const isAdmin = !!user?.isAdmin;
  // Biblioteker › Innstillinger «Tillat sletting av media»
  const [canDelete, setCanDelete] = useState(false);
  useEffect(() => {
    if (isAdmin) admin.settings().then((s) => setCanDelete(!!s.allowMediaDeletion), () => setCanDelete(false));
  }, [isAdmin]);
  const deleteMedia = async () => {
    if (!window.confirm(`Slette «${item.title}» fra disken? Filene slettes for godt og kan ikke gjenopprettes.`)) return;
    try {
      const r = await admin.deleteMedia(item.id);
      notify(`Slettet ${r.deleted} ${r.deleted === 1 ? 'fil' : 'filer'}`, 'success');
      navigate(item.showId && !isShow ? `/item/${encodeURIComponent(item.showId)}` : '/', { replace: true });
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  const isShow = item.type === 'show';
  const isSeason = item.type === 'season';
  const isEpisode = item.type === 'episode';
  const isMovie = item.type === 'movie';
  const library = useItemLibrary(item);
  const cast = useCast();

  useEffect(() => {
    const ctrl = new AbortController();
    api.rating(item.id, ctrl.signal).then((r) => setMyRating(r.rating), () => undefined);
    return () => ctrl.abort();
  }, [item.id]);

  // Open a dialog requested from a card menu (?action=edit|identify|download).
  useEffect(() => {
    const action = params.get('action');
    if (!action) return;
    const allowed: Record<string, boolean> = { edit: isAdmin, identify: isAdmin && (isMovie || isShow), download: true, subtitles: isMovie || isEpisode };
    if (allowed[action]) setDialog(action as Dialog);
    const next = new URLSearchParams(params);
    next.delete('action');
    setParams(next, { replace: true });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // ----- children: seasons (show) / episodes (season) -----
  const seasons = useMemo(() => item.seasons ?? [], [item.seasons]);
  const [episodes, setEpisodes] = useState<ItemSummary[] | null>(null);
  const [episodesError, setEpisodesError] = useState<string | null>(null);
  const loadEpisodes = useCallback(() => {
    if (!isSeason) return;
    setEpisodesError(null);
    api
      .children(item.id)
      .then((list) => setEpisodes(list.filter((e) => e.type === 'episode')))
      .catch((e) => setEpisodesError(errorMessage(e)));
  }, [isSeason, item.id]);
  useEffect(loadEpisodes, [loadEpisodes]);

  const similar = useAsync((signal) => (isMovie || isShow ? api.similar(item.id, signal) : Promise.resolve([])), [item.id]);

  // ----- play target -----
  const seasonTarget = episodes ? episodes.find((e) => !e.userData.played && e.userData.position > 0) ?? episodes.find((e) => !e.userData.played) ?? episodes[0] ?? null : null;
  const playTarget: ItemSummary | null = isShow ? item.nextUp : isSeason ? seasonTarget : item;
  const resumeAt = resumePosition(playTarget);
  const playLabel = resumeAt > 0 ? 'Fortsett' : 'Spill av';
  const sub = subChoice === 'auto' ? null : subChoice;
  // The gold button resumes directly (no dialog), like Plex.
  const playNow = (target: ItemSummary) => navigate(playHref(target.id, { t: resumePosition(target) > 0 ? undefined : 0, sub }));

  const updateUserData = (ud: UserData) => setItem({ ...item, userData: ud });

  const togglePlayed = async () => {
    setBusy('played');
    try {
      const ud = await api.setPlayed(item.id, !item.userData.played);
      updateUserData(ud);
      if (isShow || isSeason) {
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
      notify(item.userData.favorite ? 'Fjernet fra favoritter' : 'Lagt til i favoritter', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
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
  const { directors, writers, creators } = crewGroups(item.crew);
  // Shows from older data may only list writers: then they count as creators
  const showCreators = creators.length ? creators : isShow ? writers : [];
  const subtitleTracks = source?.subtitleTracks ?? [];
  const showId = isShow ? item.id : item.showId;
  const seasonId = isSeason ? item.id : item.seasonId;

  const menuItems: (MenuItem | 'separator')[] = [
    { label: 'Spill av fra start', icon: 'replay10', onSelect: () => playTarget && navigate(playHref(playTarget.id, { t: 0, sub })), hidden: !resumeAt || !playTarget },
    {
      label: cast.state === 'connected' ? `Spill av på ${cast.device ?? 'TV'}` : 'Spill av på TV',
      icon: 'cast',
      onSelect: () => playTarget && void castItem(playTarget, resumeAt, sub === 'off' ? null : sub),
      hidden: !playTarget || !chromecastSupported(),
    },
    { label: 'Gå til serie', icon: 'tv', onSelect: () => showId && navigate(`/item/${encodeURIComponent(showId)}`), hidden: !showId || isShow },
    { label: 'Gå til sesong', icon: 'list', onSelect: () => seasonId && navigate(`/item/${encodeURIComponent(seasonId)}`), hidden: !isEpisode || !seasonId },
    { label: 'Undertekster', icon: 'subtitles', onSelect: () => setDialog('subtitles'), hidden: !(isMovie || isEpisode) },
    ...(isAdmin
      ? ([
          'separator',
          { label: 'Fiks treff', icon: 'link', onSelect: () => setDialog('identify'), hidden: !(isMovie || isShow) },
          { label: 'Rediger metadata', icon: 'edit', onSelect: () => setDialog('edit') },
          { label: 'Oppdater metadata', icon: 'refresh', onSelect: refresh },
          { label: 'Rediger intro/rulletekst', icon: 'scissors', onSelect: () => setDialog('segments'), hidden: !(isMovie || isEpisode) },
          { label: 'Slett fra disk', icon: 'trash', danger: true, onSelect: () => void deleteMedia(), hidden: !canDelete },
        ] as (MenuItem | 'separator')[])
      : []),
  ];

  // ----- texts -----
  const mainTitle = (isEpisode || isSeason) && item.showTitle ? item.showTitle : item.title;
  const subtitle = isEpisode ? item.title : isSeason ? item.title || `Sesong ${item.seasonNumber}` : null;
  // Movies: release date in the meta row; episodes: «Sendt 20. november 2026» next to «Sesong X · Episode Y»
  const date = isMovie ? formatDate(item.premiereDate) : null;
  const airDate = isEpisode ? formatDate(item.premiereDate) : null;
  const year = isShow || isSeason ? item.year ?? (item.premiereDate ? Number(item.premiereDate.slice(0, 4)) : null) : null;
  const runtime = isMovie || isEpisode ? formatRuntime(item.runtime) : null;
  const rating = formatRating(item.rating);
  const remaining = (isMovie || isEpisode) && resumeAt > 0 ? formatRemaining(item) : null;
  const unplayed = (isShow || isSeason) && !item.userData.played ? item.unplayedCount ?? 0 : 0;
  const episodesCount = isSeason ? episodes?.length ?? item.childCount : null;

  const caption: ReactNode = isShow
    ? item.nextUp
      ? `Neste — ${episodeCode(item.nextUp)}`
      : item.userData.played
        ? <><Icon name="check" size={15} strokeWidth={2.6} /> Sett</>
        : null
    : isSeason
      ? seasonTarget && !item.userData.played
        ? `Neste — ${episodeCode(seasonTarget)}`
        : item.userData.played
          ? <><Icon name="check" size={15} strokeWidth={2.6} /> Sett</>
          : null
      : item.userData.played
        ? <><Icon name="check" size={15} strokeWidth={2.6} /> Sett</>
        : remaining;

  const art = isEpisode ? item.thumbUrl ?? item.backdropUrl : item.posterUrl;
  const artProgress = (isEpisode || isMovie) && !item.userData.played ? item.userData.progress : 0;
  const bgSrc = item.backdropUrl ?? (isEpisode ? item.thumbUrl : null) ?? item.posterUrl;
  const palette = usePalette(showBackdrop ? null : item.posterUrl ?? bgSrc);
  const bgStyle = palette ? ({ '--tint-a': palette.a, '--tint-b': palette.b, '--tint-c': palette.c } as CSSProperties) : undefined;

  const people: Credit[] = useMemo(() => {
    const seen = new Set<string>();
    return [...item.cast.slice(0, 40), ...directors, ...writers, ...creators].filter((c) => {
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

  const titleLink = (isEpisode || isSeason) && item.showId ? `/item/${encodeURIComponent(item.showId)}` : null;

  return (
    <div className={`detail ${showBackdrop ? 'detail--backdrop' : ''}`} style={posterVars(size)}>
      <div className="detail__bg" aria-hidden style={bgStyle}>
        {showBackdrop && <Img src={bgSrc} title={item.title} width={1280} showTitle={false} eager />}
        <div className="detail__bg-tint" />
      </div>

      <div className="detail__content">
        <PageHeader
          className="page"
          title={library ? <Link to={libraryHref(library)}>{library.name}</Link> : isMovie ? 'Filmer' : 'Serier'}
          subtitle={system?.name || 'Skjold'}
          menu={<LibraryMenu library={library} />}
          size={size}
          onSize={setSize}
          onGrid={library ? () => navigate(libraryHref(library, 'library')) : undefined}
          gridLabel="Vis hele biblioteket"
          extra={
            <>
              {(isEpisode || isSeason) && <SiblingStepper item={item} />}
              <button
                className={`phead__icon ${showBackdrop ? 'is-on' : ''}`}
                onClick={() =>
                  setShowBackdrop((b) => {
                    writeLocal(BACKDROP_KEY, !b);
                    return !b;
                  })
                }
                aria-pressed={showBackdrop}
                aria-label={showBackdrop ? 'Vis fargetone i bakgrunnen' : 'Vis bakgrunnsbilde'}
                title={showBackdrop ? 'Vis fargetone i bakgrunnen' : 'Vis bakgrunnsbilde'}
                data-nav
              >
                <Icon name="image" size={20} />
              </button>
            </>
          }
        />

        <div className="detail__top page">
          <div className={`detail__art ${isEpisode ? 'detail__art--wide' : ''}`}>
            <div className="detail__poster">
              <Img src={art} title={isEpisode ? item.title : mainTitle} width={isEpisode ? 780 : 500} eager />
              {item.userData.played ? (
                <span className="card__corner detail__corner" title="Sett">
                  <Icon name="check" size={17} strokeWidth={3} />
                </span>
              ) : unplayed > 0 ? (
                <span className="card__corner detail__corner">{unplayed}</span>
              ) : null}
              {artProgress > 0.005 && (
                <span className="card__progress" aria-hidden>
                  <span style={{ width: `${Math.min(100, artProgress * 100)}%` }} />
                </span>
              )}
              {playTarget && (
                <button className="detail__art-play" onClick={() => playNow(playTarget)} aria-label={`${playLabel} ${mainTitle}`} tabIndex={-1}>
                  <Icon name="play" size={30} />
                </button>
              )}
            </div>
            {caption && <div className="detail__caption">{caption}</div>}
          </div>

          <div className="detail__info">
            <h1 className="detail__title">{titleLink ? <Link to={titleLink}>{mainTitle}</Link> : mainTitle}</h1>
            {subtitle && <h2 className="detail__subtitle">{subtitle}</h2>}
            {isEpisode && (item.seasonNumber != null || item.episodeNumber != null || airDate) && (
              <div className="detail__se">
                {(item.seasonNumber != null || item.episodeNumber != null) && (
                  <span>
                    {item.seasonNumber != null && (item.seasonId ? <Link to={`/item/${encodeURIComponent(item.seasonId)}`}>Sesong {item.seasonNumber}</Link> : `Sesong ${item.seasonNumber}`)}
                    {item.seasonNumber != null && item.episodeNumber != null && ' · '}
                    {item.episodeNumber != null && `Episode ${item.episodeNumber}${item.episodeEnd && item.episodeEnd !== item.episodeNumber ? `–${item.episodeEnd}` : ''}`}
                  </span>
                )}
                {airDate && <span className="detail__aired">Sendt {airDate}</span>}
                {remaining && <span className="detail__left">{remaining}</span>}
              </div>
            )}
            <div className="detail__meta">
              {item.officialRating && <span className="age-box">{item.officialRating}</span>}
              {date && <span>{date}</span>}
              {year && <span>{year}</span>}
              {runtime && <span>{runtime}</span>}
              {isMovie && remaining && <span className="detail__left">{remaining}</span>}
              {episodesCount != null && episodesCount > 0 && <span>{`${episodesCount} ${episodesCount === 1 ? 'episode' : 'episoder'}`}</span>}
              {isShow && item.childCount ? <span>{`${item.childCount} ${item.childCount === 1 ? 'sesong' : 'sesonger'}`}</span> : null}
            </div>
            {genreLine(item.genres) && <div className="detail__genres">{genreLine(item.genres)}</div>}

            <div className="detail__ratings">
              {rating && (
                <span className="rating-chip" title="Snittvurdering fra TMDB" aria-label={`Vurdering ${rating} av 10`}>
                  <span className="rating-chip__star">★</span> {rating}
                </span>
              )}
              {item.rating ? (
                <span className="rating-chip" title="Publikumsvurdering på TMDB">
                  <span className="rating-chip__src">TMDB</span> {Math.round(item.rating * 10)} %
                </span>
              ) : null}
              {myRating != null && (
                <span className="rating-chip rating-chip--mine" title="Din vurdering">
                  <span className="rating-chip__src">Din</span>
                  <span className="rating-chip__stars" aria-label={`${myRating / 2} av 5 stjerner`}>
                    {'★'.repeat(Math.round(myRating / 2))}
                    <span className="rating-chip__off">{'★'.repeat(5 - Math.round(myRating / 2))}</span>
                  </span>
                </span>
              )}
              {qualityBadges.map((b) => (
                <span key={b} className="qbadge qbadge--inline">
                  {b}
                </span>
              ))}
              <button className="rate-pill" onClick={() => setDialog('rating')} data-nav>
                <Icon name="star" size={15} /> {myRating != null ? 'Endre vurdering' : 'Gi vurdering'}
              </button>
            </div>

            <div className="detail__actions">
              {playTarget ? (
                <button className="btn btn--play" onClick={() => playNow(playTarget)} data-nav>
                  <Icon name="play" size={20} />
                  {playLabel}
                </button>
              ) : isSeason && !episodes ? (
                <button className="btn btn--play" disabled>
                  <Spinner size={18} />
                </button>
              ) : null}
              <ActionButton
                icon="bookmark"
                filled={item.userData.favorite}
                on={item.userData.favorite}
                label={item.userData.favorite ? 'Fjern fra favoritter' : 'Legg til i favoritter'}
                onClick={toggleFavorite}
                disabled={busy === 'fav'}
              />
              {isShow && item.trailerUrl && (
                <a href={item.trailerUrl} target="_blank" rel="noreferrer" className="dbtn" title="Trailer" aria-label="Trailer" data-nav>
                  <Icon name="trailer" size={24} />
                </a>
              )}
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
              {isAdmin && <ActionButton icon="pencil" label="Rediger" onClick={() => setDialog('edit')} />}
              <ActionButton icon="share" label="Del – kopier lenke" onClick={share} />
              {isMovie && item.trailerUrl && (
                <a href={item.trailerUrl} target="_blank" rel="noreferrer" className="dbtn" title="Trailer" aria-label="Trailer" data-nav>
                  <Icon name="trailer" size={24} />
                </a>
              )}
              <Menu label="Flere valg" items={menuItems} buttonClassName="dbtn" align="left" trigger={<Icon name="dots" size={26} />} />
              {busy === 'refresh' && <Spinner size={20} />}
            </div>

            {item.tagline && <p className="detail__tagline">{item.tagline}</p>}
            {item.overview && <Overview text={item.overview} />}

            <YourActivity item={item} remaining={remaining} />

            {(isMovie || isEpisode) && (
              <dl className="tech">
                <div className="tech__col">
                  {directors.length > 0 && <TechRow label="Regi">{people2links(directors.slice(0, 3))}</TechRow>}
                  {writers.length > 0 && <TechRow label="Manus">{people2links(writers.slice(0, 4))}</TechRow>}
                  {isEpisode && creators.length > 0 && <TechRow label="Skapt av">{people2links(creators.slice(0, 3))}</TechRow>}
                  {item.studios.length > 0 && <TechRow label={isEpisode ? 'Kanal' : 'Studio'}>{item.studios.slice(0, 3).join(', ')}</TechRow>}
                </div>
                <div className="tech__col">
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
                </div>
              </dl>
            )}
            {(isShow || isSeason) && (showCreators.length > 0 || item.studios.length > 0 || item.status || item.premiereDate) && (
              <dl className="tech">
                <div className="tech__col">
                  {showCreators.length > 0 && <TechRow label="Skapt av">{people2links(showCreators.slice(0, 4))}</TechRow>}
                  {item.studios.length > 0 && <TechRow label="Kanal">{item.studios.slice(0, 3).join(', ')}</TechRow>}
                </div>
                <div className="tech__col">
                  {isShow && item.status && <TechRow label="Status">{item.status === 'Ended' ? 'Avsluttet' : item.status === 'Returning Series' ? 'Pågående' : item.status}</TechRow>}
                  {item.premiereDate && <TechRow label={isShow ? 'Første episode' : 'Premiere'}>{formatDate(item.premiereDate)}</TechRow>}
                </div>
              </dl>
            )}
          </div>
        </div>

        {isShow && seasons.length > 0 && (
          <Shelf title="Sesonger">
            {seasons.map((s) => (
              <MediaCard key={s.id} item={{ ...s, showTitle: s.showTitle ?? item.title }} />
            ))}
          </Shelf>
        )}

        {isShow && <MissingEpisodes item={item} />}

        {isSeason && (
          <section className="page season-eps">
            <h2 className="shelf__title">{episodes ? `${episodes.length} ${episodes.length === 1 ? 'episode' : 'episoder'}` : 'Episoder'}</h2>
            {episodesError && <ErrorState error={episodesError} onRetry={loadEpisodes} />}
            {!episodes && !episodesError && <PageLoader />}
            {episodes && episodes.length === 0 && <p className="muted">Ingen episoder i denne sesongen.</p>}
            {episodes && episodes.length > 0 && (
              <div className="episode-grid">
                {episodes.map((ep) => (
                  <MediaCard key={ep.id} item={ep} variant="thumb" inSeason note={ep.userData.played ? null : formatRemaining(ep)} />
                ))}
              </div>
            )}
          </section>
        )}

        {people.length > 0 && (
          <Shelf title="Skuespillere og team" variant="person">
            {people.map((c) => (
              <PersonCard key={c.personId + c.role} id={c.personId} name={c.name} role={creditRole(c, roleLabel)} profileUrl={c.profileUrl} />
            ))}
          </Shelf>
        )}

        {similar.data && similar.data.length > 0 && (
          <Shelf title="Lignende">
            {similar.data.map((s) => (
              <MediaCard key={s.id} item={s} />
            ))}
          </Shelf>
        )}
      </div>

      {dialog === 'identify' && <IdentifyDialog item={item} onClose={() => setDialog(null)} onDone={(d) => { setItem(d); setDialog(null); }} />}
      {dialog === 'edit' && <EditMetadataDialog item={item} onClose={() => setDialog(null)} onDone={(d) => { setItem(d); setDialog(null); }} />}
      {dialog === 'segments' && <SegmentsDialog item={item} onClose={() => setDialog(null)} onSaved={() => { setDialog(null); reload(); }} />}
      {dialog === 'subtitles' && <SubtitlesDialog item={item} onClose={() => setDialog(null)} onChanged={reload} />}
      {dialog === 'download' && <DownloadDialog item={item} season={null} onClose={() => setDialog(null)} />}
      {dialog === 'rating' && <RatingDialog itemId={item.id} title={isEpisode || isSeason ? `${mainTitle} – ${subtitle}` : mainTitle} rating={myRating} onClose={() => setDialog(null)} onSaved={setMyRating} />}
    </div>
  );
}

const ROLE_NB: Record<string, string> = { Director: 'Regi', Writer: 'Manus', Screenplay: 'Manus', Creator: 'Skapt av', Skaper: 'Skapt av', Producer: 'Produsent', 'Executive Producer': 'Utøvende produsent', Novel: 'Roman' };
const roleLabel = (r: string) => ROLE_NB[r] ?? r;

/** «Aktivitet fra deg»: avatar + last watched / play count / progress. */
function YourActivity({ item, remaining }: { item: ItemDetail; remaining: string | null }) {
  const { user } = useAuth();
  const ud = item.userData;
  const parts: string[] = [];
  if (item.type === 'show' || item.type === 'season') {
    if (ud.played) parts.push('Du har sett alt');
    else if (ud.progress > 0) parts.push(`${Math.round(ud.progress * 100)} % sett`);
    if (ud.lastPlayedAt) parts.push(`sist sett ${formatDate(ud.lastPlayedAt, { day: 'numeric', month: 'long', year: 'numeric' })}`);
  } else {
    if (ud.lastPlayedAt) parts.push(`${ud.played ? 'Sett' : 'Sist spilt av'} ${formatDate(ud.lastPlayedAt, { day: 'numeric', month: 'long', year: 'numeric' })}`);
    if (ud.playCount > 0) parts.push(`spilt av ${ud.playCount} ${ud.playCount === 1 ? 'gang' : 'ganger'}`);
    if (remaining) parts.push(remaining);
  }
  if (!parts.length) parts.push('Ikke sett ennå');
  const text = parts.join(' · ');
  return (
    <section className="you">
      <h3 className="you__title">Aktivitet fra deg</h3>
      <div className="you__row">
        <UserAvatar user={user} />
        <span className="you__text">{text.charAt(0).toUpperCase() + text.slice(1)}</span>
      </div>
    </section>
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

function ActionButton({ icon, label, onClick, on, filled, disabled }: { icon: IconName; label: string; onClick: () => void; on?: boolean; filled?: boolean; disabled?: boolean }) {
  return (
    <button className={`dbtn ${on ? 'is-on' : ''}`} onClick={onClick} disabled={disabled} aria-label={label} title={label} aria-pressed={on === undefined ? undefined : on} data-nav>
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
