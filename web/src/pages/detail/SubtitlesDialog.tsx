import { useState } from 'react';
import { Link } from 'react-router-dom';
import { mediaUrl } from '../../api/client';
import { api } from '../../api/endpoints';
import type { ItemDetail, SubtitleTrack } from '../../api/types';
import { Icon } from '../../components/Icon';
import { Modal } from '../../components/Modal';
import { SubtitleSearchPanel, SubtitleUploadForm } from '../../components/SubtitleTools';
import { useToast } from '../../components/Toast';
import { SUBTITLE_SOURCE_LABEL, subtitleLabel } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';

type Tab = 'tracks' | 'search' | 'upload';

export function SubtitlesDialog({ item, onClose, onChanged }: { item: ItemDetail; onClose: () => void; onChanged: () => void }) {
  const notify = useToast();
  const [tab, setTab] = useState<Tab>('tracks');
  const [sourceIdx, setSourceIdx] = useState(0);
  const tracks: SubtitleTrack[] = item.mediaSources[sourceIdx]?.subtitleTracks ?? [];

  const remove = async (t: SubtitleTrack, revert: boolean) => {
    if (!revert && !confirm(`Slette undertekst «${subtitleLabel(t)}»?`)) return;
    try {
      await api.deleteSubtitle(t.id, revert);
      notify(revert ? 'Endringer fjernet' : 'Undertekst slettet', 'success');
      onChanged();
    } catch (err) {
      notify(errorMessage(err), 'error');
    }
  };

  const added = () => {
    setTab('tracks');
    onChanged();
  };

  return (
    <Modal title="Undertekster" onClose={onClose} size="lg">
      <div className="segmented" role="tablist">
        {(
          [
            ['tracks', 'Spor'],
            ['search', 'Søk på nett'],
            ['upload', 'Last opp'],
          ] as [Tab, string][]
        ).map(([k, label]) => (
          <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? 'is-active' : ''} onClick={() => setTab(k)} data-nav>
            {label}
          </button>
        ))}
      </div>

      {tab === 'tracks' && (
        <>
          {item.mediaSources.length > 1 && (
            <select className="input input--sm" value={sourceIdx} onChange={(e) => setSourceIdx(Number(e.target.value))} aria-label="Versjon">
              {item.mediaSources.map((s, i) => (
                <option key={s.id} value={i}>
                  {s.path.split('/').pop()}
                </option>
              ))}
            </select>
          )}
          {tracks.length === 0 ? (
            <p className="muted">Ingen undertekster. Søk på nett eller last opp din egen fil.</p>
          ) : (
            <ul className="list">
              {tracks.map((t) => (
                <li key={t.id} className="list__row">
                  <div className="list__main">
                    <div className="list__title">{subtitleLabel(t)}</div>
                    <div className="list__sub">
                      {SUBTITLE_SOURCE_LABEL[t.source]} · {t.format.toUpperCase()}
                      {t.offsetMs ? ` · forskjøvet ${(t.offsetMs / 1000).toLocaleString('nb-NO')} s` : ''}
                      {t.edited && ' · Redigert'}
                      {!t.textBased && ' · Bilde (brennes inn)'}
                    </div>
                  </div>
                  <div className="list__actions">
                    {t.textBased && (
                      <>
                        <Link to={`/subtitles/${encodeURIComponent(t.id)}/edit?item=${encodeURIComponent(item.id)}`} className="btn btn--secondary btn--sm" onClick={onClose} data-nav>
                          <Icon name="edit" size={16} /> Rediger
                        </Link>
                        <a href={mediaUrl(`/api/subtitles/${encodeURIComponent(t.id)}.srt`) ?? '#'} download className="icon-btn" title="Last ned .srt" aria-label="Last ned .srt">
                          <Icon name="download" size={18} />
                        </a>
                      </>
                    )}
                    {t.edited && (
                      <button className="icon-btn" onClick={() => remove(t, true)} title="Fjern redigeringer" aria-label="Fjern redigeringer">
                        <Icon name="refresh" size={18} />
                      </button>
                    )}
                    {(t.source === 'downloaded' || t.source === 'uploaded') && (
                      <button className="icon-btn icon-btn--danger" onClick={() => remove(t, false)} title="Slett" aria-label="Slett">
                        <Icon name="trash" size={18} />
                      </button>
                    )}
                  </div>
                </li>
              ))}
            </ul>
          )}
        </>
      )}
      {tab === 'search' && <SubtitleSearchPanel itemId={item.id} onAdded={added} />}
      {tab === 'upload' && <SubtitleUploadForm itemId={item.id} onAdded={added} />}
    </Modal>
  );
}
