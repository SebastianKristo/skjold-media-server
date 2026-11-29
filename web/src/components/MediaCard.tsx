import { memo } from 'react';
import { Link } from 'react-router-dom';
import type { ItemSummary } from '../api/types';
import { episodeCode, formatRemaining, itemHref } from '../utils/format';
import { ProgressBar } from './Feedback';
import { Icon } from './Icon';
import { Img } from './Img';

type Variant = 'poster' | 'thumb';

interface Props {
  item: ItemSummary;
  variant?: Variant;
  /** Override link target (e.g. straight to the player for "Fortsett å se"). */
  to?: string;
  subtitle?: string | null;
  showProgress?: boolean;
}

function defaultSubtitle(item: ItemSummary, variant: Variant): string | null {
  if (item.type === 'episode') {
    const code = episodeCode(item);
    if (variant === 'thumb') return [code, item.title].filter(Boolean).join(' – ');
    return code;
  }
  if (item.type === 'show' && item.childCount) return `${item.childCount} ${item.childCount === 1 ? 'sesong' : 'sesonger'}`;
  if (item.type === 'season' && item.childCount) return `${item.childCount} episoder`;
  return item.year ? String(item.year) : null;
}

export const MediaCard = memo(function MediaCard({ item, variant = 'poster', to, subtitle, showProgress = true }: Props) {
  const title = variant === 'thumb' && item.type === 'episode' && item.showTitle ? item.showTitle : item.title;
  const sub = subtitle !== undefined ? subtitle : defaultSubtitle(item, variant);
  const progress = item.userData?.progress ?? 0;
  const inProgress = showProgress && progress > 0.005 && !item.userData.played;
  const img =
    variant === 'poster'
      ? item.posterUrl
      : item.thumbUrl ?? item.backdropUrl ?? item.posterUrl;
  const remaining = inProgress && variant === 'thumb' ? formatRemaining(item) : null;

  return (
    <Link to={to ?? itemHref(item)} className={`card card--${variant}`} data-nav aria-label={[title, sub].filter(Boolean).join(', ')}>
      <div className="card__art">
        <Img src={img} title={title} width={variant === 'poster' ? 342 : 480} />
        {variant === 'thumb' && <div className="card__play"><Icon name="play" size={26} /></div>}
        {item.userData?.played && (
          <span className="card__badge card__badge--played" title="Sett">
            <Icon name="check" size={14} strokeWidth={3} />
          </span>
        )}
        {!item.userData?.played && item.unplayedCount != null && item.unplayedCount > 0 && item.type !== 'episode' && (
          <span className="card__badge card__badge--count" title={`${item.unplayedCount} usette`}>
            {item.unplayedCount}
          </span>
        )}
        {item.userData?.favorite && (
          <span className="card__fav" title="Favoritt">
            <Icon name="heart" size={14} filled />
          </span>
        )}
        {inProgress && <ProgressBar value={progress} className="card__progress" />}
      </div>
      <div className="card__meta">
        <div className="card__title">{title}</div>
        {(sub || remaining) && <div className="card__sub">{remaining ?? sub}</div>}
      </div>
    </Link>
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
    <Link to={`/person/${encodeURIComponent(id)}`} className="card card--person" data-nav aria-label={[name, role].filter(Boolean).join(', ')}>
      <div className="card__art">
        <Img src={profileUrl} title={name} width={185} round />
      </div>
      <div className="card__meta">
        <div className="card__title">{name}</div>
        {role && <div className="card__sub">{role}</div>}
      </div>
    </Link>
  );
}
