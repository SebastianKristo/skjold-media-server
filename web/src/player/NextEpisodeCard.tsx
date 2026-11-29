import type { ItemSummary } from '../api/types';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { episodeCode, formatRuntime, starRating } from '../utils/format';

export function NextEpisodeCard({
  episode,
  countdown,
  total,
  onPlay,
  onDismiss,
}: {
  episode: ItemSummary;
  countdown: number | null;
  total: number;
  onPlay: () => void;
  onDismiss: () => void;
}) {
  const pct = countdown != null && total > 0 ? (countdown / total) * 100 : 0;
  return (
    <div className="next-card glass" role="dialog" aria-label="Neste episode">
      <div className="next-card__thumb">
        <Img src={episode.thumbUrl ?? episode.backdropUrl} title={episode.title} width={400} />
      </div>
      <div className="next-card__body">
        <div className="next-card__label">Neste episode</div>
        <div className="next-card__title">
          {episodeCode(episode) && <span className="muted">{episodeCode(episode)} · </span>}
          {episode.title}
        </div>
        {(formatRuntime(episode.runtime) || starRating(episode.rating)) && (
          <div className="next-card__meta">{[formatRuntime(episode.runtime), starRating(episode.rating)].filter(Boolean).join(' · ')}</div>
        )}
        <div className="next-card__actions">
          <button className="btn btn--primary btn--sm next-card__play" onClick={onPlay} autoFocus>
            {countdown != null && <span className="next-card__fill" style={{ width: `${100 - pct}%` }} aria-hidden />}
            <Icon name="play" size={14} />
            <span>{countdown != null ? `Spill av om ${countdown}` : 'Spill av nå'}</span>
          </button>
          <button className="btn btn--glass btn--sm" onClick={onDismiss}>
            Se rulletekst
          </button>
        </div>
      </div>
    </div>
  );
}
