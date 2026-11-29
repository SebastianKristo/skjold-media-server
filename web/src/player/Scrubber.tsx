import { useRef, useState, type KeyboardEvent, type PointerEvent } from 'react';
import type { MediaSegment, Trickplay } from '../api/types';
import { API_BASE } from '../api/client';
import { formatClock } from '../utils/format';

interface Props {
  current: number;
  duration: number;
  buffered: number;
  segments: MediaSegment[];
  onSeek: (t: number) => void;
  onScrubbing?: (active: boolean) => void;
  trickplay?: Trickplay | null;
}

/** Background style that shows the trickplay thumbnail for time `t`. */
function trickplayStyle(tp: Trickplay, t: number, scale: number) {
  const i = Math.min(tp.count - 1, Math.max(0, Math.floor(t / tp.interval)));
  const perSheet = tp.columns * tp.rows;
  const sheet = Math.floor(i / perSheet);
  const inSheet = i % perSheet;
  const col = inSheet % tp.columns;
  const row = Math.floor(inSheet / tp.columns);
  const w = tp.width * scale;
  const h = tp.height * scale;
  return {
    width: w,
    height: h,
    backgroundImage: `url("${API_BASE}${tp.sheetUrl.replace('{index}', String(sheet))}")`,
    backgroundSize: `${tp.columns * w}px ${tp.rows * h}px`,
    backgroundPosition: `${-col * w}px ${-row * h}px`,
  };
}

/** Seek bar with buffered range, hover time tooltip, segment markers; seeks on release. */
export function Scrubber({ current, duration, buffered, segments, onSeek, onScrubbing, trickplay }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const [hover, setHover] = useState<number | null>(null);
  const [drag, setDrag] = useState<number | null>(null);
  const d = duration > 0 ? duration : 1;

  const timeAt = (clientX: number) => {
    const r = ref.current!.getBoundingClientRect();
    return Math.min(1, Math.max(0, (clientX - r.left) / r.width)) * d;
  };

  const onDown = (e: PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    setDrag(timeAt(e.clientX));
    onScrubbing?.(true);
  };
  const onMove = (e: PointerEvent<HTMLDivElement>) => {
    const t = timeAt(e.clientX);
    setHover(t);
    if (drag != null) setDrag(t);
  };
  const onUp = (e: PointerEvent<HTMLDivElement>) => {
    if (drag == null) return;
    const t = timeAt(e.clientX);
    setDrag(null);
    onScrubbing?.(false);
    onSeek(t);
  };
  const onKey = (e: KeyboardEvent<HTMLDivElement>) => {
    const step = e.shiftKey ? 30 : 10;
    if (e.key === 'ArrowLeft') onSeek(Math.max(0, current - step));
    else if (e.key === 'ArrowRight') onSeek(Math.min(d, current + step));
    else if (e.key === 'Home') onSeek(0);
    else return;
    e.preventDefault();
    e.stopPropagation();
  };

  const shown = drag ?? current;
  const pct = (v: number) => `${Math.min(100, Math.max(0, (v / d) * 100))}%`;
  const tip = drag ?? hover;

  return (
    <div
      ref={ref}
      className={`scrub ${drag != null ? 'is-dragging' : ''}`}
      role="slider"
      tabIndex={0}
      aria-label="Tidslinje"
      aria-valuemin={0}
      aria-valuemax={Math.round(d)}
      aria-valuenow={Math.round(shown)}
      aria-valuetext={`${formatClock(shown)} av ${formatClock(d)}`}
      onPointerDown={onDown}
      onPointerMove={onMove}
      onPointerUp={onUp}
      onPointerCancel={() => {
        setDrag(null);
        onScrubbing?.(false);
      }}
      onPointerLeave={() => setHover(null)}
      onKeyDown={onKey}
    >
      <div className="scrub__track">
        <div className="scrub__buffered" style={{ width: pct(buffered) }} />
        {segments
          .filter((s) => s.type === 'intro' || s.type === 'credits' || s.type === 'recap')
          .map((s) => (
            <div key={s.id} className={`scrub__segment scrub__segment--${s.type}`} style={{ left: pct(s.start), width: `calc(${pct(s.end)} - ${pct(s.start)})` }} />
          ))}
        <div className="scrub__played" style={{ width: pct(shown) }} />
        {hover != null && drag == null && <div className="scrub__hover" style={{ width: pct(hover) }} />}
      </div>
      <div className="scrub__thumb" style={{ left: pct(shown) }} />
      {tip != null && (
        <div className={`scrub__tip ${trickplay ? 'scrub__tip--preview' : ''}`} style={{ left: pct(tip) }}>
          {trickplay && <div className="scrub__preview" style={trickplayStyle(trickplay, tip, 0.75)} aria-hidden="true" />}
          <span>{formatClock(tip)}</span>
        </div>
      )}
    </div>
  );
}
