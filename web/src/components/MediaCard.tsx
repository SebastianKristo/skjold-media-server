import { memo, useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemSummary, UserData } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { episodeCode, formatRemaining, formatRuntime, itemHref, starRating } from '../utils/format';
import { errorMessage } from '../utils/hooks';
import { Icon } from './Icon';
import { Img } from './Img';
import { Menu, type MenuItem } from './Menu';
import { usePlay } from './PlayContext';
import { useSelection } from './Selection';
import { useToast } from './Toast';

type Variant = 'poster' | 'thumb';

interface Props {
  item: ItemSummary;
  variant?: Variant;
  /** Override the link target. */
  to?: string;
  /** Replaces the caption lines under the title (null hides them). */
  subtitle?: string | null;
  /** Extra muted line under the caption. */
  note?: string | null;
  showProgress?: boolean;
  /** Thumb cards inside a season: title = episode title, «Episode 3 · 39 min». */
  inSeason?: boolean;
}

/** Caption under the artwork (Plex): title, then muted lines. Episodes and posters carry a subtle «★ 7,3». */
function caption(item: ItemSummary, variant: Variant, inSeason?: boolean): { title: string; lines: string[] } {
  const code = episodeCode(item);
  const star = starRating(item.rating);
  const join = (...parts: (string | null | undefined)[]) => parts.filter(Boolean).join(' · ');
  if (item.type === 'episode') {
    if (variant === 'thumb') {
      if (inSeason) {
        const n = item.episodeNumber != null ? `Episode ${item.episodeNumber}${item.episodeEnd && item.episodeEnd !== item.episodeNumber ? `–${item.episodeEnd}` : ''}` : null;
        return { title: item.title, lines: [join(n, formatRuntime(item.runtime), star)] };
      }
      // «Neste episode» / «Fortsett»: show + code, then runtime and rating
      return { title: item.title, lines: [join(item.showTitle, code), join(formatRuntime(item.runtime), star)].filter(Boolean) };
    }
    return { title: item.showTitle || item.title, lines: [item.showTitle ? item.title : null, join(code, star)].filter(Boolean) as string[] };
  }
  if (item.type === 'season') {
    const name = item.title || (item.seasonNumber != null ? `Sesong ${item.seasonNumber}` : 'Sesong');
    const count = item.childCount ?? null;
    return { title: name, lines: count ? [`${count} ${count === 1 ? 'episode' : 'episoder'}`] : [] };
  }
  if (item.type === 'show') {
    const first = item.year ? String(item.year) : item.childCount ? `${item.childCount} ${item.childCount === 1 ? 'sesong' : 'sesonger'}` : null;
    const line = join(first, star);
    return { title: item.title, lines: line ? [line] : [] };
  }
  const line = join(item.year ? String(item.year) : null, star);
  return { title: item.title, lines: line ? [line] : [] };
}

export const MediaCard = memo(function MediaCard({ item, variant = 'poster', to, subtitle, note, showProgress = true, inSeason }: Props) {
  const { user } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const { play } = usePlay();
  const sel = useSelection();
  const [ud, setUd] = useState<UserData>(item.userData);
  useEffect(() => setUd(item.userData), [item.userData]);

  const text = caption(item, variant, inSeason);
  const lines = subtitle !== undefined ? ([subtitle].filter(Boolean) as string[]) : text.lines;
  const progress = ud?.progress ?? 0;
  const inProgress = showProgress && (item.type === 'movie' || item.type === 'episode') && progress > 0.005 && !ud.played;
  // Episodes on poster rows show the series poster (Plex: «grandparent» art).
  const showPoster = item.type === 'episode' && item.showId ? `/api/images/items/${encodeURIComponent(item.showId)}/poster` : null;
  const img = variant === 'poster' ? showPoster ?? item.posterUrl ?? item.thumbUrl : item.thumbUrl ?? item.backdropUrl ?? item.posterUrl;
  const href = to ?? itemHref(item);
  const detailHref = itemHref(item);
  // Only notable formats as pills (Silo): 4K, HDR, Dolby Vision, Atmos.
  const badges = (item.badges ?? []).filter((b) => /^(4K|UHD|HDR.*|DV|DOLBY.*|ATMOS)$/i.test(b)).slice(0, 2);
  const isAdmin = !!user?.isAdmin;
  const unplayed = !ud.played && (item.type === 'show' || item.type === 'season') ? item.unplayedCount ?? 0 : 0;
  const selected = sel.selected.has(item.id);

  const togglePlayed = async () => {
    try {
      setUd(await api.setPlayed(item.id, !ud.played));
      notify(ud.played ? 'Merket som usett' : 'Merket som sett', 'success');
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
  const withAction = (action: string) => `${detailHref}${detailHref.includes('?') ? '&' : '?'}action=${action}`;
  const playable = { ...item, userData: ud };

  const menu: (MenuItem | 'separator')[] = [
    { label: 'Spill av', icon: 'play', onSelect: () => play(playable) },
    { label: ud.played ? 'Merk som usett' : 'Merk som sett', icon: 'checkCircle', onSelect: togglePlayed },
    { label: ud.favorite ? 'Fjern fra favoritter' : 'Legg til i favoritter', icon: 'bookmark', onSelect: toggleFav },
    { label: 'Last ned', icon: 'download', onSelect: () => navigate(withAction('download')) },
    { label: 'Gå til serie', icon: 'tv', onSelect: () => item.showId && navigate(`/item/${encodeURIComponent(item.showId)}`), hidden: !item.showId },
    { label: 'Gå til sesong', icon: 'list', onSelect: () => item.seasonId && navigate(`/item/${encodeURIComponent(item.seasonId)}`), hidden: !item.seasonId || item.type !== 'episode' },
    ...(isAdmin
      ? ([
          'separator',
          { label: 'Fiks treff', icon: 'link', onSelect: () => navigate(withAction('identify')), hidden: item.type === 'episode' || item.type === 'season' },
          { label: 'Rediger', icon: 'pencil', onSelect: () => navigate(withAction('edit')) },
        ] as (MenuItem | 'separator')[])
      : []),
  ];

  const label = [text.title, ...lines].filter(Boolean).join(', ');
  const remaining = inProgress ? formatRemaining({ ...item, userData: ud }) : null;

  return (
    <div className={`card card--${variant} ${selected ? 'is-selected' : ''} ${sel.active ? 'is-selecting' : ''}`}>
      <div className="card__art">
        <Link
          to={href}
          className="card__link"
          data-nav
          aria-label={label}
          onClick={(e) => {
            if (sel.active) {
              e.preventDefault();
              sel.toggle(item);
            }
          }}
        >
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
              <Icon name="check" size={15} strokeWidth={3} />
            </span>
          ) : unplayed > 0 ? (
            <span className="card__corner" title={`${unplayed} usette`}>
              {unplayed}
            </span>
          ) : null}
          {inProgress && (
            <span className="card__progress" aria-hidden>
              <span style={{ width: `${Math.min(100, Math.max(2, progress * 100))}%` }} />
            </span>
          )}
        </Link>
        <div className="card__hover">
          <button type="button" className="card__play" tabIndex={-1} aria-label={`Spill av ${text.title}`} title="Spill av" onClick={() => play(playable)}>
            <Icon name="play" size={variant === 'poster' ? 24 : 28} />
          </button>
          <button
            type="button"
            className={`card__select ${selected ? 'is-on' : ''}`}
            tabIndex={-1}
            aria-pressed={selected}
            aria-label={selected ? `Fjern ${text.title} fra valget` : `Velg ${text.title}`}
            title={selected ? 'Fjern fra valget' : 'Velg'}
            onClick={() => sel.toggle(item)}
          >
            {selected && <Icon name="check" size={14} strokeWidth={3.2} />}
          </button>
          {isAdmin && (
            <button type="button" className="card__tool card__tool--edit" tabIndex={-1} aria-label="Rediger" title="Rediger" onClick={() => navigate(withAction('edit'))}>
              <Icon name="pencil" size={17} />
            </button>
          )}
          <div className="card__tool card__tool--more">
            <Menu label={`Flere valg for ${text.title}`} tooltip={false} portal dataNav={false} buttonClassName="card__tool-btn" trigger={<Icon name="moreVertical" size={19} />} items={menu} />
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
        {(note !== undefined ? note : variant === 'thumb' ? remaining : null) && <div className="card__sub card__note">{note !== undefined ? note : remaining}</div>}
      </Link>
    </div>
  );
});

export function PersonCard({ id, name, role, profileUrl }: { id: string; name: string; role?: string | null; profileUrl: string | null }) {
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
