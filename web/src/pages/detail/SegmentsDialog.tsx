import { useState } from 'react';
import { api } from '../../api/endpoints';
import type { ItemDetail, SegmentType } from '../../api/types';
import { Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { formatMmSs, parseTime } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';

export const SEGMENT_LABEL: Record<SegmentType, string> = {
  intro: 'Intro',
  recap: 'Sammendrag',
  credits: 'Rulletekst',
  preview: 'Forhåndsvisning',
};
const SOURCE_LABEL = { detected: 'Oppdaget', manual: 'Manuell', chapter: 'Kapittel' } as const;

interface Row {
  key: number;
  type: SegmentType;
  start: string;
  end: string;
  source?: keyof typeof SOURCE_LABEL;
}

/** Edit intro / credits segments (mm:ss). Saved segments replace the manual ones. */
export function SegmentsDialog({ item, onClose, onSaved }: { item: ItemDetail; onClose: () => void; onSaved: () => void }) {
  const notify = useToast();
  const duration = item.mediaSources[0]?.duration ?? item.runtime ?? 0;
  const [rows, setRows] = useState<Row[]>(() =>
    item.segments.map((s, i) => ({ key: i, type: s.type, start: formatMmSs(s.start), end: formatMmSs(s.end), source: s.source })),
  );
  const [busy, setBusy] = useState(false);
  const [detecting, setDetecting] = useState(false);
  const canEdit = item.type === 'movie' || item.type === 'episode';

  const update = (key: number, patch: Partial<Row>) => setRows((rs) => rs.map((r) => (r.key === key ? { ...r, ...patch, source: 'manual' } : r)));

  const add = (type: SegmentType) => {
    const start = type === 'credits' && duration ? Math.max(0, duration - 120) : 0;
    const end = type === 'credits' && duration ? duration : 90;
    setRows((rs) => [...rs, { key: Date.now(), type, start: formatMmSs(start), end: formatMmSs(end), source: 'manual' }]);
  };

  const invalid = rows.some((r) => {
    const s = parseTime(r.start);
    const e = parseTime(r.end);
    return s == null || e == null || e <= s;
  });

  const save = async () => {
    setBusy(true);
    try {
      await api.saveSegments(
        item.id,
        rows.map((r) => ({ type: r.type, start: parseTime(r.start)!, end: parseTime(r.end)! })),
      );
      notify('Intro og rulletekst lagret', 'success');
      onSaved();
    } catch (err) {
      notify(errorMessage(err), 'error');
      setBusy(false);
    }
  };

  const detect = async () => {
    setDetecting(true);
    try {
      await api.detectSegments(item.id);
      notify('Gjenkjenning startet – se Innstillinger → Oppgaver', 'success');
    } catch (err) {
      notify(errorMessage(err), 'error');
    } finally {
      setDetecting(false);
    }
  };

  const canDetect = item.type !== 'movie';

  return (
    <Modal
      title="Rediger intro og rulletekst"
      onClose={onClose}
      size="lg"
      footer={
        <>
          {canDetect && (
            <button className="btn btn--secondary" onClick={detect} disabled={detecting}>
              {detecting ? <Spinner size={16} /> : <Icon name="wand" size={16} />} Oppdag automatisk
            </button>
          )}
          <span className="spacer" />
          {canEdit && (
            <button className="btn btn--primary" onClick={save} disabled={busy || invalid}>
              {busy ? <Spinner size={18} /> : 'Lagre'}
            </button>
          )}
        </>
      }
    >
      {!canEdit ? (
        <p className="muted">
          Intro og rulletekst redigeres per episode. Bruk «Oppdag automatisk» for å analysere alle episoder
          {item.type === 'show' ? ' i serien' : ' i sesongen'} med lydfingeravtrykk.
        </p>
      ) : (
        <>
          <p className="field__hint">Tider i mm:ss (eller t:mm:ss). Varighet: {formatMmSs(duration)}.</p>
          {rows.length === 0 && <p className="muted">Ingen segmenter. Legg til intro eller rulletekst under.</p>}
          <ul className="segment-list">
            {rows.map((r) => {
              const s = parseTime(r.start);
              const e = parseTime(r.end);
              const bad = s == null || e == null || e <= s;
              return (
                <li key={r.key} className={`segment-row ${bad ? 'is-invalid' : ''}`}>
                  <select className="input input--sm" value={r.type} onChange={(ev) => update(r.key, { type: ev.target.value as SegmentType })} aria-label="Type">
                    {(Object.keys(SEGMENT_LABEL) as SegmentType[]).map((t) => (
                      <option key={t} value={t}>
                        {SEGMENT_LABEL[t]}
                      </option>
                    ))}
                  </select>
                  <input className="input input--sm input--time" value={r.start} onChange={(ev) => update(r.key, { start: ev.target.value })} aria-label="Start" placeholder="00:00" />
                  <span className="muted">–</span>
                  <input className="input input--sm input--time" value={r.end} onChange={(ev) => update(r.key, { end: ev.target.value })} aria-label="Slutt" placeholder="01:30" />
                  {r.source && <span className="pill">{SOURCE_LABEL[r.source]}</span>}
                  <button className="icon-btn" onClick={() => setRows((rs) => rs.filter((x) => x.key !== r.key))} aria-label="Fjern">
                    <Icon name="trash" size={18} />
                  </button>
                </li>
              );
            })}
          </ul>
          <div className="btn-row">
            <button className="btn btn--secondary btn--sm" onClick={() => add('intro')}>
              <Icon name="plus" size={16} /> Intro
            </button>
            <button className="btn btn--secondary btn--sm" onClick={() => add('recap')}>
              <Icon name="plus" size={16} /> Sammendrag
            </button>
            <button className="btn btn--secondary btn--sm" onClick={() => add('credits')}>
              <Icon name="plus" size={16} /> Rulletekst
            </button>
          </div>
        </>
      )}
    </Modal>
  );
}
