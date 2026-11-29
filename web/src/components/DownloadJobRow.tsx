import type { DownloadJob } from '../api/types';
import { mediaUrl } from '../api/client';
import { episodeCode, formatBytes, languageName } from '../utils/format';
import { ProgressBar } from './Feedback';
import { Icon } from './Icon';
import { Img } from './Img';

const STATUS: Record<DownloadJob['status'], string> = {
  queued: 'I kø',
  processing: 'Klargjør',
  ready: 'Klar',
  failed: 'Mislyktes',
};

function safeName(s: string): string {
  return s.replace(/[\\/:*?"<>|]+/g, '').trim() || 'video';
}

export function downloadFileName(job: DownloadJob): string {
  const it = job.item;
  const base =
    it.type === 'episode'
      ? `${it.showTitle ?? ''} ${episodeCode(it)?.replace(' · ', '') ?? ''} ${it.title}`
      : `${it.title}${it.year ? ` (${it.year})` : ''}`;
  return `${safeName(base)}.mp4`;
}

export function DownloadJobRow({ job, onDelete, compact }: { job: DownloadJob; onDelete?: () => void; compact?: boolean }) {
  const it = job.item;
  const fileHref = job.fileUrl ? mediaUrl(job.fileUrl) : null;
  const title = it.type === 'episode' ? [episodeCode(it), it.title].filter(Boolean).join(' – ') : it.title;
  return (
    <li className={`download-row ${compact ? 'download-row--compact' : ''}`}>
      {!compact && <Img src={it.thumbUrl ?? it.backdropUrl ?? it.posterUrl} title={it.title} width={300} className="download-row__thumb" />}
      <div className="download-row__main">
        <div className="download-row__title">{title}</div>
        <div className="download-row__meta">
          <span className={`status status--${job.status}`}>{STATUS[job.status]}</span>
          <span>{job.quality === 'original' ? 'Original' : job.quality}</span>
          {job.size != null && <span>{formatBytes(job.size)}</span>}
        </div>
        {(job.status === 'processing' || job.status === 'queued') && <ProgressBar value={job.progress} className="download-row__progress" />}
        {job.status === 'ready' && job.subtitles.length > 0 && (
          <div className="download-row__subs">
            {job.subtitles
              .filter((s) => s.textBased)
              .map((s) => (
                <a key={s.id} href={mediaUrl(`/api/subtitles/${encodeURIComponent(s.id)}.srt`) ?? '#'} download className="link-chip">
                  <Icon name="subtitles" size={14} /> {languageName(s.language)} .srt
                </a>
              ))}
          </div>
        )}
      </div>
      <div className="download-row__actions">
        {job.status === 'ready' && fileHref && (
          <a href={fileHref} download={downloadFileName(job)} className="btn btn--primary btn--sm" data-nav>
            <Icon name="download" size={16} /> Lagre fil
          </a>
        )}
        {job.status === 'processing' && <span className="muted tabular">{Math.round(job.progress * 100)} %</span>}
        {onDelete && (
          <button className="icon-btn" onClick={onDelete} aria-label="Slett nedlasting" title="Slett" data-nav>
            <Icon name="trash" size={18} />
          </button>
        )}
      </div>
    </li>
  );
}
