import { memo, useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemSummary, UserData } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { formatRemaining, itemHref } from '../utils/format';
import { errorMessage } from '../utils/hooks';
import { ProgressBar } from './Feedback';
import { Icon } from './Icon';
import { Img } from './Img';
import { Menu, type MenuItem } from './Menu';
import { useToast } from './Toast';

type Variant = 'poster' | 'thumb';

interface Props {
  item: ItemSummary;
  variant?: Variant;
  /** Override link target (e.g. straight to the player for "Fortsett å se"). */
  to?: string;
  /** Replaces the first subtitle line (null hides it). */
  subtitle?: string | null;
  /** Extra muted line, e.g. «Neste episode» (landscape cards). Defaults to time left when in progress. */
  note?: string | null;
  showProgress?: boolean;
}

function seasonsLabel(n: number): string {
  return `${n} ${n === 1 ? 'sesong' : 'sesonger'}`;
}

/** Title + muted lines under the artwork (Plex/Silo style). */
function cardText(item: ItemSummary, variant: Variant): { title: string; lines: string[] } {
  if (item.type === 'episode') {
    const title = item.showTitle || item.title;
    if (variant === 'thumb') {
      const se = [item.seasonNumber != null ? `Sesong ${item.seasonNumber}` : null, item.episodeNumber != null ? `Episode ${item.episodeNumber}` : null]
        .filter(Boolean)
        .join(' ');
      return { title, lines: [[se, item.showTitle ? item.title : null].filter(Boolean).join(' • ')] };
    }
    const code = [item.seasonNumber != null ? `S${item.seasonNumber}` : null, item.episodeNumber != null ? `E${item.episodeNumber}` : null]
      .filter(Boolean)
      .join(' · ');
    return { title, lines: [item.showTitle ? item.title : null, code].filter(Boolean) as string[] };
  }
  if (item.type === 'season') {
    return { title: item.showTitle || item.title, lines: [item.showTitle ? item.title : item.seasonNumber != null ? `Sesong ${item.seasonNumber}` : ''].filter(Boolean) };
  }
  if (item.type === 'show') {
    return { title: item.title, lines: item.childCount ? [seasonsLabel(item.childCount)] : item.year ? [String(item.year)] : [] };
  }
  return { title: item.title, lines: item.year ? [String(item.year)] : [] };
}

export const MediaCard = memo(function MediaCard({ item, variant = 'poster', to, subtitle, note, showProgress = true }: Props) {
  const { user } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const [ud, setUd] = useState<UserData>(item.userData);
  useEffect(() => setUd(item.userData), [item.userData]);

  const text = cardText(item, variant);
  const lines = subtitle !== undefined ? [subtitle, ...text.lines.slice(1)].filter(Boolean) as string[] : text.lines;
  const progress = ud?.progress ?? 0;
  const inProgress = showProgress && (item.type === 'movie' || item.type === 'episode') && progress > 0.005 && !ud.played;
  const remaining = inProgress ? formatRemaining({ ...item, userData: ud }) : null;
  const noteLine = note !== undefined ? note : variant === 'thumb' ? remaining : null;
  const img = variant === 'poster' ? item.posterUrl ?? item.thumbUrl : item.thumbUrl ?? item.backdropUrl ?? item.posterUrl;
  const href = to ?? itemHref(item);
  const detailHref = itemHref(item);
  const badges = (item.badges ?? []).slice(0, 2);
  const isAdmin = !!user?.isAdmin;
  const unplayed = !ud.played && (item.type === 'show' || item.type === 'season') ? item.unplayedCount ?? 0 : 0;

  const togglePlayed = async () => {
    try {
      setUd(await api.setPlayed(item.id, !ud.played));
      notify(ud.played ? 'Markert som usett' : 'Markert som sett', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  const toggleFav = async () => {
    try {
      setUd(await api.setFavorite(item.id, !ud.favorite));
      notify(ud.favorite ? 'Fjernet fra favoritter' : 'Lagt til i favoritter', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  const withAction = (action: string) => `${detailHref}?action=${action}`;

  const menu: MenuItem[] = [
    { label: ud.played ? 'Marker som usett' : 'Marker som sett', icon: 'checkCircle', onSelect: togglePlayed },
    { label: ud.favorite ? 'Fjern fra favoritter' : 'Legg til i favoritter', icon: 'heart', onSelect: toggleFav },
    { label: 'Fiks treff', icon: 'link', onSelect: () => navigate(withAction('identify')), hidden: !isAdmin || item.type === 'episode' || item.type === 'season' },
    { label: 'Last ned', icon: 'download', onSelect: () => navigate(withAction('download')) },
  ];

  const label = [text.title, ...lines].filter(Boolean).join(', ');

  return (
    <div className={`card card--${variant}`}>
      <div className="card__art">
        <Link to={href} className="card__link" data-nav aria-label={label}>
          <Img src={img} title={text.title} width={variant === 'poster' ? 342 : 560} />
          {badges.length > 0 && (
            <div className="card__quality" aria-hidden>
              {badges.map((b) => (
                <span key={b} className="qbadge">
                  {b}
                </span>
              ))}
            </div>
          )}
          {ud.played ? (
            <span className="card__corner" title="Sett">
              <Icon name="check" size={14} strokeWidth={3} />
            </span>
          ) : unplayed > 0 ? (
            <span className="card__corner" title={`${unplayed} usette`}>
              {unplayed}
            </span>
          ) : null}
          {inProgress && <ProgressBar value={progress} className="card__progress" />}
        </Link>
        <div className="card__hover">
          <button
            type="button"
            className="card__play"
            tabIndex={-1}
            aria-label={`Spill av ${text.title}`}
            title="Spill av"
            onClick={() => navigate(`/play/${encodeURIComponent(item.id)}`)}
          >
            <Icon name="play" size={variant === 'poster' ? 22 : 26} />
          </button>
          {isAdmin && (
            <button
              type="button"
              className="card__tool card__tool--edit"
              tabIndex={-1}
              aria-label="Rediger metadata"
              title="Rediger metadata"
              onClick={() => navigate(withAction('edit'))}
            >
              <Icon name="pencil" size={16} />
            </button>
          )}
          <div className="card__tool card__tool--more">
            <Menu
              label={`Flere valg for ${text.title}`}
              tooltip={false}
              portal
              dataNav={false}
              buttonClassName="card__tool-btn"
              trigger={<Icon name="moreVertical" size={18} strokeWidth={3.2} />}
              items={menu}
            />
          </div>
        </div>
      </div>
      <Link to={href} className="card__meta" tabIndex={-1} aria-hidden>
        <div className="card__title" title={text.title}>
          {text.title}
        </div>
        {lines.map((l, i) => (
          <div key={i} className="card__sub">
            {l}
          </div>
        ))}
        {noteLine && <div className="card__sub card__note">{noteLine}</div>}
      </Link>
    </div>
  );
});

export function PersonCard({
  id,
  name,
  role,
  profileUrl,
}: {
  id: string;
  name: string;
  role?: string | null;
  profileUrl: string | null;
}) {
  return (
    <Link to={`/person/${encodeURIComponent(id)}`} className="pcard" data-nav aria-label={[name, role].filter(Boolean).join(', ')}>
      <div className="pcard__art">
        <Img src={profileUrl} title={name} width={342} round />
      </div>
      <div className="pcard__name">{name}</div>
      {role && <div className="pcard__role">{role}</div>}
    </Link>
  );
}
