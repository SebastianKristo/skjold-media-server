import { Link } from 'react-router-dom';
import type { ItemSummary } from '../../api/types';
import { ProgressBar } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Img } from '../../components/Img';
import { formatDate, formatRuntime } from '../../utils/format';

export function EpisodeList({ episodes, onTogglePlayed }: { episodes: ItemSummary[]; onTogglePlayed: (ep: ItemSummary) => void }) {
  return (
    <ol className="episodes">
      {episodes.map((ep) => {
        const progress = ep.userData.played ? 0 : ep.userData.progress;
        return (
          <li key={ep.id} className="episode">
            <Link to={`/play/${encodeURIComponent(ep.id)}`} className="episode__thumb" data-nav aria-label={`Spill av ${ep.title}`}>
              <Img src={ep.thumbUrl ?? ep.backdropUrl} title={ep.title} width={400} />
              <span className="episode__play">
                <Icon name="play" size={24} />
              </span>
              {progress > 0.005 && <ProgressBar value={progress} className="card__progress" />}
            </Link>
            <div className="episode__body">
              <div className="episode__head">
                <span className="episode__num">{ep.episodeNumber ?? '–'}</span>
                <Link to={`/item/${encodeURIComponent(ep.id)}`} className="episode__title">
                  {ep.title}
                </Link>
                <button
                  className={`icon-btn icon-btn--sm ${ep.userData.played ? 'is-on' : ''}`}
                  onClick={() => onTogglePlayed(ep)}
                  aria-pressed={ep.userData.played}
                  aria-label={ep.userData.played ? 'Merk som usett' : 'Merk som sett'}
                  title={ep.userData.played ? 'Sett' : 'Merk som sett'}
                  data-nav
                >
                  <Icon name="check" size={16} strokeWidth={2.6} />
                </button>
              </div>
              <div className="episode__meta">
                {[formatRuntime(ep.runtime), formatDate(ep.premiereDate ?? null, { day: 'numeric', month: 'short', year: 'numeric' })].filter(Boolean).join(' · ')}
              </div>
              {ep.overview && <p className="episode__overview">{ep.overview}</p>}
            </div>
          </li>
        );
      })}
    </ol>
  );
}
