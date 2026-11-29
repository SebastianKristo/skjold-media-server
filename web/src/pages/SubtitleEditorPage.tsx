import { memo, useCallback, useEffect, useMemo, useState } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemDetail, SubtitleCue, SubtitleTrack } from '../api/types';
import { ErrorState, PageLoader, Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { useToast } from '../components/Toast';
import { formatPrecise, parseTime, subtitleLabel } from '../utils/format';
import { errorMessage, useDocumentTitle } from '../utils/hooks';

interface EditCue extends SubtitleCue {
  key: number;
}

let keySeq = 1;

export function SubtitleEditorPage() {
  const { id = '' } = useParams();
  const [params] = useSearchParams();
  const itemId = params.get('item');
  const notify = useToast();
  const navigate = useNavigate();

  const [cues, setCues] = useState<EditCue[] | null>(null);
  const [item, setItem] = useState<ItemDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [dirty, setDirty] = useState(false);
  const [saving, setSaving] = useState(false);
  const [filter, setFilter] = useState('');
  const [replace, setReplace] = useState('');
  const [shift, setShift] = useState('0.5');
  const [selected, setSelected] = useState<number | null>(null);

  const load = useCallback(() => {
    setError(null);
    api
      .subtitleCues(id)
      .then((r) => {
        setCues(r.cues.map((c) => ({ ...c, key: keySeq++ })));
        setDirty(false);
      })
      .catch((e) => setError(errorMessage(e)));
  }, [id]);

  useEffect(() => {
    load();
    if (itemId) api.item(itemId).then(setItem).catch(() => undefined);
  }, [load, itemId]);

  const track: SubtitleTrack | undefined = useMemo(
    () => item?.mediaSources.flatMap((s) => s.subtitleTracks).find((t) => t.id === id),
    [item, id],
  );
  useDocumentTitle(`Rediger undertekst${item ? ` – ${item.title}` : ''}`);

  useEffect(() => {
    if (!dirty) return;
    const on = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = '';
    };
    window.addEventListener('beforeunload', on);
    return () => window.removeEventListener('beforeunload', on);
  }, [dirty]);

  const mutate = useCallback((fn: (c: EditCue[]) => EditCue[]) => {
    setCues((cs) => (cs ? fn(cs) : cs));
    setDirty(true);
  }, []);

  const updateCue = useCallback((key: number, patch: Partial<SubtitleCue>) => mutate((cs) => cs.map((c) => (c.key === key ? { ...c, ...patch } : c))), [mutate]);
  const removeCue = useCallback((key: number) => mutate((cs) => cs.filter((c) => c.key !== key)), [mutate]);
  const insertAfter = useCallback(
    (key: number) =>
      mutate((cs) => {
        const i = cs.findIndex((c) => c.key === key);
        const prev = cs[i];
        const next = cs[i + 1];
        const start = prev ? prev.end + 0.1 : 0;
        const end = next ? Math.max(start + 0.5, next.start - 0.1) : start + 2;
        const cue: EditCue = { key: keySeq++, index: 0, start, end, text: '' };
        return [...cs.slice(0, i + 1), cue, ...cs.slice(i + 1)];
      }),
    [mutate],
  );

  const applyShift = (dir: 1 | -1, fromSelected: boolean) => {
    const delta = parseFloat(shift.replace(',', '.'));
    if (!isFinite(delta) || delta === 0) return;
    mutate((cs) => {
      const startIdx = fromSelected && selected != null ? cs.findIndex((c) => c.key === selected) : 0;
      return cs.map((c, i) =>
        i >= startIdx ? { ...c, start: Math.max(0, c.start + dir * delta), end: Math.max(0.05, c.end + dir * delta) } : c,
      );
    });
    notify(`Forskjøvet ${dir > 0 ? '+' : '−'}${delta.toLocaleString('nb-NO')} s`, 'info');
  };

  const replaceAll = () => {
    if (!filter) return;
    let count = 0;
    mutate((cs) =>
      cs.map((c) => {
        if (!c.text.includes(filter)) return c;
        count += c.text.split(filter).length - 1;
        return { ...c, text: c.text.split(filter).join(replace) };
      }),
    );
    setTimeout(() => notify(`Erstattet ${count} forekomster`, 'success'));
  };

  const sortByTime = () => mutate((cs) => [...cs].sort((a, b) => a.start - b.start));

  const save = async () => {
    if (!cues) return;
    const bad = cues.find((c) => !(c.end > c.start));
    if (bad) {
      notify('En eller flere linjer har slutt før start', 'error');
      setSelected(bad.key);
      document.getElementById(`cue-${bad.key}`)?.scrollIntoView({ block: 'center' });
      return;
    }
    setSaving(true);
    try {
      const sorted = [...cues].sort((a, b) => a.start - b.start);
      await api.saveSubtitleCues(
        id,
        sorted.map((c, i) => ({ index: i + 1, start: round3(c.start), end: round3(c.end), text: c.text.replace(/\r/g, '') })),
      );
      setDirty(false);
      notify('Undertekst lagret (originalen beholdes)', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setSaving(false);
    }
  };

  const visible = useMemo(() => {
    if (!cues) return [];
    if (!filter) return cues;
    const f = filter.toLowerCase();
    return cues.filter((c) => c.text.toLowerCase().includes(f));
  }, [cues, filter]);

  if (error) return <div className="page page--padded-top"><ErrorState error={error} onRetry={load} /></div>;
  if (!cues) return <PageLoader />;

  const selectedCue = cues.find((c) => c.key === selected);
  const back = () => {
    if (dirty && !confirm('Du har ulagrede endringer. Forlate siden?')) return;
    if (itemId) navigate(`/item/${encodeURIComponent(itemId)}`);
    else navigate(-1);
  };

  return (
    <div className="page page--padded-top sub-editor">
      <header className="page-header">
        <button className="icon-btn icon-btn--glass" onClick={back} aria-label="Tilbake" data-nav>
          <Icon name="back" />
        </button>
        <div>
          <h1 className="title">Rediger undertekst</h1>
          <div className="muted">
            {item?.title ?? ''}
            {track ? ` · ${subtitleLabel(track)}` : ''} · {cues.length} linjer
            {track?.edited && ' · Redigert kopi'}
          </div>
        </div>
        <div className="page-header__actions">
          {itemId && selectedCue && (
            <Link
              className="btn btn--glass btn--sm"
              to={`/play/${encodeURIComponent(itemId)}?t=${Math.max(0, Math.floor(selectedCue.start - 2))}&sub=${encodeURIComponent(id)}`}
              data-nav
            >
              <Icon name="play" size={14} /> Test fra valgt linje
            </Link>
          )}
          <button className="btn btn--primary btn--sm" onClick={save} disabled={!dirty || saving} data-nav>
            {saving ? <Spinner size={16} /> : 'Lagre'}
          </button>
        </div>
      </header>

      <div className="sub-editor__tools glass-card">
        <div className="tool">
          <span className="field__label">Forskyv alle</span>
          <div className="tool__row">
            <input className="input input--sm input--time" value={shift} onChange={(e) => setShift(e.target.value)} aria-label="Sekunder" inputMode="decimal" />
            <span className="muted">s</span>
            <button className="btn btn--secondary btn--sm" onClick={() => applyShift(-1, false)} title="Tidligere">
              <Icon name="minus" size={14} /> Tidligere
            </button>
            <button className="btn btn--secondary btn--sm" onClick={() => applyShift(1, false)} title="Senere">
              <Icon name="plus" size={14} /> Senere
            </button>
            {selected != null && (
              <>
                <button className="btn btn--secondary btn--sm" onClick={() => applyShift(-1, true)}>
                  − fra valgt
                </button>
                <button className="btn btn--secondary btn--sm" onClick={() => applyShift(1, true)}>
                  + fra valgt
                </button>
              </>
            )}
          </div>
        </div>
        <div className="tool tool--grow">
          <span className="field__label">Finn og erstatt</span>
          <div className="tool__row">
            <input className="input input--sm" placeholder="Finn…" value={filter} onChange={(e) => setFilter(e.target.value)} aria-label="Finn" />
            <input className="input input--sm" placeholder="Erstatt med…" value={replace} onChange={(e) => setReplace(e.target.value)} aria-label="Erstatt med" />
            <button className="btn btn--secondary btn--sm" onClick={replaceAll} disabled={!filter}>
              Erstatt alle
            </button>
          </div>
        </div>
        <div className="tool">
          <span className="field__label">&nbsp;</span>
          <div className="tool__row">
            <button className="btn btn--secondary btn--sm" onClick={sortByTime}>
              Sorter etter tid
            </button>
          </div>
        </div>
      </div>

      {filter && <p className="muted">{visible.length} treff</p>}
      <ol className="cue-list">
        {visible.map((c, i) => {
          const prev = visible[i - 1];
          const overlap = !filter && prev ? c.start < prev.end - 0.001 : false;
          return (
            <CueRow
              key={c.key}
              cue={c}
              number={cues.indexOf(c) + 1}
              selected={c.key === selected}
              overlap={overlap}
              onSelect={setSelected}
              onChange={updateCue}
              onRemove={removeCue}
              onInsert={insertAfter}
            />
          );
        })}
      </ol>
      {cues.length === 0 && (
        <button className="btn btn--secondary" onClick={() => mutate(() => [{ key: keySeq++, index: 1, start: 1, end: 3, text: '' }])}>
          <Icon name="plus" size={16} /> Legg til linje
        </button>
      )}
    </div>
  );
}

function round3(n: number) {
  return Math.round(n * 1000) / 1000;
}

const CueRow = memo(function CueRow({
  cue,
  number,
  selected,
  overlap,
  onSelect,
  onChange,
  onRemove,
  onInsert,
}: {
  cue: EditCue;
  number: number;
  selected: boolean;
  overlap: boolean;
  onSelect: (k: number) => void;
  onChange: (k: number, p: Partial<SubtitleCue>) => void;
  onRemove: (k: number) => void;
  onInsert: (k: number) => void;
}) {
  const invalid = !(cue.end > cue.start);
  return (
    <li id={`cue-${cue.key}`} className={`cue ${selected ? 'is-selected' : ''} ${invalid ? 'is-invalid' : ''} ${overlap ? 'is-overlap' : ''}`} onFocus={() => onSelect(cue.key)} onClick={() => onSelect(cue.key)}>
      <span className="cue__num tabular">{number}</span>
      <div className="cue__times">
        <TimeInput value={cue.start} onCommit={(v) => onChange(cue.key, { start: v })} label="Start" />
        <TimeInput value={cue.end} onCommit={(v) => onChange(cue.key, { end: v })} label="Slutt" />
        <span className="cue__dur tabular">{(cue.end - cue.start).toLocaleString('nb-NO', { maximumFractionDigits: 2 })} s</span>
      </div>
      <textarea
        className="input textarea cue__text"
        value={cue.text}
        rows={Math.max(2, cue.text.split('\n').length)}
        onChange={(e) => onChange(cue.key, { text: e.target.value })}
        aria-label={`Tekst linje ${number}`}
        spellCheck
        lang="nb"
      />
      <div className="cue__actions">
        <button className="icon-btn icon-btn--sm" onClick={() => onInsert(cue.key)} title="Sett inn linje etter" aria-label="Sett inn linje etter">
          <Icon name="plus" size={16} />
        </button>
        <button className="icon-btn icon-btn--sm icon-btn--danger" onClick={() => onRemove(cue.key)} title="Slett linje" aria-label="Slett linje">
          <Icon name="trash" size={16} />
        </button>
      </div>
    </li>
  );
});

function TimeInput({ value, onCommit, label }: { value: number; onCommit: (v: number) => void; label: string }) {
  const [text, setText] = useState(formatPrecise(value));
  const [bad, setBad] = useState(false);
  useEffect(() => {
    setText(formatPrecise(value));
    setBad(false);
  }, [value]);
  const commit = () => {
    const v = parseTime(text);
    if (v == null) {
      setBad(true);
      return;
    }
    setBad(false);
    if (Math.abs(v - value) > 0.0005) onCommit(v);
    else setText(formatPrecise(value));
  };
  return (
    <input
      className={`input input--sm input--time mono ${bad ? 'is-invalid' : ''}`}
      value={text}
      onChange={(e) => setText(e.target.value)}
      onBlur={commit}
      onKeyDown={(e) => {
        if (e.key === 'Enter') commit();
        if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
          e.preventDefault();
          const step = e.shiftKey ? 1 : 0.1;
          onCommit(Math.max(0, value + (e.key === 'ArrowUp' ? step : -step)));
        }
      }}
      aria-label={label}
    />
  );
}
