import { useState } from 'react';
import { Link } from 'react-router-dom';
import { api } from '../../api/endpoints';
import type { DownloadJob, ItemDetail, ItemSummary, QualityId } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { DownloadJobRow } from '../../components/DownloadJobRow';
import { Spinner } from '../../components/Feedback';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { audioTrackLabel, formatBytes } from '../../utils/format';
import { errorMessage, useInterval } from '../../utils/hooks';

export function DownloadDialog({ item, season, onClose }: { item: ItemDetail; season?: ItemSummary | null; onClose: () => void }) {
  const { qualities } = useAuth();
  const notify = useToast();
  const [quality, setQuality] = useState<QualityId>(qualities.some((q) => q.id === '1080p-4') ? '1080p-4' : qualities[0].id);
  const audioTracks = item.mediaSources[0]?.audioTracks ?? [];
  const [audioIndex, setAudioIndex] = useState<number | undefined>(audioTracks.find((a) => a.default)?.index);
  const [scope, setScope] = useState<'show' | 'season'>(season ? 'season' : 'show');
  const [jobs, setJobs] = useState<DownloadJob[] | null>(null);
  const [busy, setBusy] = useState(false);

  const targetId = item.type === 'show' && scope === 'season' && season ? season.id : item.id;
  const source = item.mediaSources[0];
  const est = (() => {
    const q = qualities.find((x) => x.id === quality);
    if (!source) return null;
    if (!q || q.id === 'original' || !q.videoBitrate) return source.size;
    return ((q.videoBitrate + (q.audioBitrate ?? 128)) * 1000 * source.duration) / 8;
  })();

  const start = async () => {
    setBusy(true);
    try {
      const res = await api.createDownload({ itemId: targetId, quality, audioIndex });
      setJobs(Array.isArray(res) ? res : [res]);
    } catch (err) {
      notify(errorMessage(err), 'error');
    } finally {
      setBusy(false);
    }
  };

  const active = jobs?.some((j) => j.status === 'queued' || j.status === 'processing');
  useInterval(
    async () => {
      if (!jobs) return;
      try {
        if (jobs.length === 1) {
          const j = await api.download(jobs[0].id);
          setJobs([j]);
        } else {
          const all = await api.downloads();
          const ids = new Set(jobs.map((j) => j.id));
          setJobs(all.filter((j) => ids.has(j.id)));
        }
      } catch {
        /* keep polling */
      }
    },
    active ? 2000 : null,
  );

  return (
    <Modal
      title="Last ned for offline"
      onClose={onClose}
      size="md"
      footer={
        jobs ? (
          <>
            <Link to="/downloads" className="btn btn--secondary" onClick={onClose}>
              Gå til Nedlastinger
            </Link>
            <button className="btn btn--primary" onClick={onClose}>
              Ferdig
            </button>
          </>
        ) : (
          <>
            <button className="btn btn--secondary" onClick={onClose}>
              Avbryt
            </button>
            <button className="btn btn--primary" onClick={start} disabled={busy}>
              {busy ? <Spinner size={18} /> : 'Start nedlasting'}
            </button>
          </>
        )
      }
    >
      {!jobs ? (
        <div className="form">
          {item.type === 'show' && season && (
            <div className="segmented" role="radiogroup" aria-label="Omfang">
              <button role="radio" aria-checked={scope === 'season'} className={scope === 'season' ? 'is-active' : ''} onClick={() => setScope('season')}>
                {season.title}
              </button>
              <button role="radio" aria-checked={scope === 'show'} className={scope === 'show' ? 'is-active' : ''} onClick={() => setScope('show')}>
                Hele serien
              </button>
            </div>
          )}
          <fieldset className="field">
            <legend className="field__label">Kvalitet</legend>
            <div className="radio-list">
              {qualities.map((q) => (
                <label key={q.id} className={`radio-row ${quality === q.id ? 'is-active' : ''}`}>
                  <input type="radio" name="quality" value={q.id} checked={quality === q.id} onChange={() => setQuality(q.id)} />
                  <span>{q.label}</span>
                  {q.id === 'original' && <span className="muted">Ingen konvertering</span>}
                </label>
              ))}
            </div>
          </fieldset>
          {audioTracks.length > 1 && (
            <label className="field">
              <span className="field__label">Lydspor</span>
              <select className="input" value={audioIndex ?? ''} onChange={(e) => setAudioIndex(e.target.value === '' ? undefined : Number(e.target.value))}>
                {audioTracks.map((a) => (
                  <option key={a.index} value={a.index}>
                    {audioTrackLabel(a)}
                  </option>
                ))}
              </select>
            </label>
          )}
          {est != null && item.type !== 'show' && <p className="field__hint">Anslått størrelse: ca. {formatBytes(est)}</p>}
          <p className="field__hint">Filen klargjøres på serveren (MP4, H.264/AAC) og kan deretter lagres på enheten. Undertekster følger med som .srt.</p>
        </div>
      ) : (
        <ul className="download-list">
          {jobs.map((j) => (
            <DownloadJobRow key={j.id} job={j} compact={jobs.length > 1} />
          ))}
        </ul>
      )}
    </Modal>
  );
}
