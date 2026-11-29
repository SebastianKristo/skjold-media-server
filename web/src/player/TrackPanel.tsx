import { useEffect, useRef } from 'react';
import type { AudioTrack, PlaybackInfo, Quality, QualityId, SubtitleTrack } from '../api/types';
import { Icon } from '../components/Icon';
import { audioTrackLabel, SUBTITLE_SOURCE_LABEL, subtitleLabel } from '../utils/format';

export type PanelKind = 'subtitles' | 'audio' | 'quality';

function Option({ selected, onClick, children, sub }: { selected: boolean; onClick: () => void; children: React.ReactNode; sub?: string }) {
  return (
    <button className={`track-option ${selected ? 'is-selected' : ''}`} role="menuitemradio" aria-checked={selected} onClick={onClick} data-nav>
      <span className="track-option__check">{selected && <Icon name="check" size={16} strokeWidth={2.6} />}</span>
      <span className="track-option__text">
        <span>{children}</span>
        {sub && <span className="track-option__sub">{sub}</span>}
      </span>
    </button>
  );
}

function usePanelFocus() {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = ref.current?.querySelector<HTMLElement>('.is-selected') ?? ref.current?.querySelector<HTMLElement>('button');
    el?.focus({ preventScroll: true });
  }, []);
  return ref;
}

export function SubtitlePanel({
  tracks,
  selectedId,
  onSelect,
  offsetMs,
  onOffset,
  onSearch,
  onEdit,
}: {
  tracks: SubtitleTrack[];
  selectedId: string | null;
  onSelect: (id: string | null) => void;
  offsetMs: number;
  onOffset: (next: number) => void;
  onSearch: () => void;
  onEdit: (id: string) => void;
}) {
  const ref = usePanelFocus();
  const selected = tracks.find((t) => t.id === selectedId);
  return (
    <div className="track-panel glass" role="menu" aria-label="Undertekster" ref={ref} data-nav-scope>
      <div className="track-panel__title">Undertekster</div>
      <div className="track-panel__list">
        <Option selected={selectedId == null} onClick={() => onSelect(null)}>
          Av
        </Option>
        {tracks.map((t) => (
          <Option
            key={t.id}
            selected={t.id === selectedId}
            onClick={() => onSelect(t.id)}
            sub={[SUBTITLE_SOURCE_LABEL[t.source], t.format.toUpperCase(), !t.textBased ? 'brennes inn' : null, t.edited ? 'redigert' : null].filter(Boolean).join(' · ')}
          >
            {subtitleLabel(t)}
          </Option>
        ))}
      </div>
      {selected?.textBased && (
        <div className="track-panel__section">
          <div className="track-panel__label">
            Synkronisering <span className="tabular">{offsetMs > 0 ? '+' : ''}{(offsetMs / 1000).toLocaleString('nb-NO', { minimumFractionDigits: 1 })} s</span>
          </div>
          <div className="offset-row">
            <button className="offset-btn" onClick={() => onOffset(offsetMs - 1000)} aria-label="1 sekund tidligere" data-nav>−1 s</button>
            <button className="offset-btn" onClick={() => onOffset(offsetMs - 100)} aria-label="0,1 sekund tidligere" data-nav>−0,1</button>
            <button className="offset-btn" onClick={() => onOffset(0)} aria-label="Nullstill" disabled={offsetMs === 0} data-nav>0</button>
            <button className="offset-btn" onClick={() => onOffset(offsetMs + 100)} aria-label="0,1 sekund senere" data-nav>+0,1</button>
            <button className="offset-btn" onClick={() => onOffset(offsetMs + 1000)} aria-label="1 sekund senere" data-nav>+1 s</button>
          </div>
          <div className="track-panel__hint">Minus viser tekst tidligere, pluss senere.</div>
        </div>
      )}
      <div className="track-panel__section track-panel__links">
        <button className="track-link" onClick={onSearch} data-nav>
          <Icon name="search" size={16} /> Søk etter undertekster…
        </button>
        {selected?.textBased && (
          <button className="track-link" onClick={() => onEdit(selected.id)} data-nav>
            <Icon name="edit" size={16} /> Rediger tekst…
          </button>
        )}
      </div>
    </div>
  );
}

export function AudioPanel({ tracks, selectedIndex, onSelect }: { tracks: AudioTrack[]; selectedIndex: number | null; onSelect: (i: number) => void }) {
  const ref = usePanelFocus();
  return (
    <div className="track-panel glass" role="menu" aria-label="Lyd" ref={ref} data-nav-scope>
      <div className="track-panel__title">Lyd</div>
      <div className="track-panel__list">
        {tracks.length === 0 && <div className="track-panel__hint">Ingen lydspor</div>}
        {tracks.map((t) => (
          <Option key={t.index} selected={t.index === selectedIndex} onClick={() => onSelect(t.index)}>
            {audioTrackLabel(t)}
          </Option>
        ))}
      </div>
    </div>
  );
}

const METHOD: Record<PlaybackInfo['method'], string> = {
  direct: 'Direkte avspilling',
  remux: 'Direkte strøm (remux)',
  transcode: 'Omkoding',
};

export function QualityPanel({
  qualities,
  current,
  method,
  onSelect,
  cellular,
  remote,
  reasons,
}: {
  qualities: Quality[];
  current: QualityId;
  method: PlaybackInfo['method'];
  onSelect: (q: QualityId) => void;
  cellular: boolean;
  remote: boolean;
  reasons: string[];
}) {
  const ref = usePanelFocus();
  return (
    <div className="track-panel glass" role="menu" aria-label="Kvalitet" ref={ref} data-nav-scope>
      <div className="track-panel__title">Kvalitet</div>
      <div className="track-panel__list">
        {qualities.map((q) => (
          <Option key={q.id} selected={q.id === current} onClick={() => onSelect(q.id)}>
            {q.label}
          </Option>
        ))}
      </div>
      <div className="track-panel__section">
        <div className="track-panel__label">Avspillingsinfo</div>
        <div className="track-panel__hint">
          {METHOD[method]}
          {cellular ? ' · mobildata' : remote ? ' · ekstern tilkobling' : ''}
        </div>
        {reasons.length > 0 && (
          <ul className="track-panel__reasons">
            {reasons.map((r) => (
              <li key={r}>{r}</li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}
