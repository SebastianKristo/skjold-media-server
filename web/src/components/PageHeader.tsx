// Plex-style page header row under the top bar: identity on the left (title + server, ⋮), centered tabs,
// tools on the right (poster-size slider, grid icon, extras such as ‹ list ›).
import { useState, type CSSProperties, type ReactNode } from 'react';
import { readLocal, writeLocal } from '../utils/storage';
import { Icon } from './Icon';

const SIZE_KEY = 'skjold.posterSize';
export const POSTER_MIN = 150;
export const POSTER_MAX = 260;
const POSTER_DEFAULT = 182;

/** Poster width in px, shared by every page (persists in localStorage). */
export function usePosterSize(): [number, (n: number) => void] {
  const [size, setSize] = useState<number>(() => {
    const v = Number(readLocal(SIZE_KEY, POSTER_DEFAULT));
    return Number.isFinite(v) ? Math.min(POSTER_MAX, Math.max(POSTER_MIN, v)) : POSTER_DEFAULT;
  });
  const set = (n: number) => {
    setSize(n);
    writeLocal(SIZE_KEY, n);
  };
  return [size, set];
}

/** CSS variables for a page wrapper so cards scale with the slider. */
export function posterVars(size: number): CSSProperties {
  return { '--poster-w': `${size}px` } as CSSProperties;
}

export interface Tab<T extends string> {
  id: T;
  label: string;
}

interface Props<T extends string> {
  title: ReactNode;
  /** Muted second line (13 px), e.g. the server name. */
  subtitle?: ReactNode;
  /** ⋮ menu next to the title. */
  menu?: ReactNode;
  tabs?: Tab<T>[];
  tab?: T;
  onTab?: (t: T) => void;
  size?: number;
  onSize?: (n: number) => void;
  onGrid?: () => void;
  gridActive?: boolean;
  gridLabel?: string;
  /** Extra tools placed before the slider. */
  extra?: ReactNode;
  className?: string;
}

export function PageHeader<T extends string>({ title, subtitle, menu, tabs, tab, onTab, size, onSize, onGrid, gridActive, gridLabel = 'Rutenett', extra, className = '' }: Props<T>) {
  return (
    <header className={`phead ${className}`}>
      <div className="phead__id">
        <div className="phead__names">
          <h1 className="phead__title">{title}</h1>
          {subtitle && <div className="phead__sub">{subtitle}</div>}
        </div>
        {menu}
      </div>
      {tabs && tabs.length > 0 ? (
        <nav className="phead__tabs" role="tablist" aria-label="Visning">
          {tabs.map((t) => (
            <button key={t.id} role="tab" aria-selected={tab === t.id} className={`phead__tab ${tab === t.id ? 'is-active' : ''}`} onClick={() => onTab?.(t.id)} data-nav>
              {t.label}
            </button>
          ))}
        </nav>
      ) : (
        <span className="phead__tabs" aria-hidden />
      )}
      <div className="phead__tools">
        {extra}
        {size != null && onSize && (
          <label className="size-slider" title="Plakatstørrelse">
            <span className="sr-only">Plakatstørrelse</span>
            <input
              type="range"
              min={POSTER_MIN}
              max={POSTER_MAX}
              step={2}
              value={size}
              style={{ '--fill': `${((size - POSTER_MIN) / (POSTER_MAX - POSTER_MIN)) * 100}%` } as CSSProperties}
              onChange={(e) => onSize(Number(e.target.value))}
            />
          </label>
        )}
        {onGrid && (
          <button className={`phead__icon ${gridActive ? 'is-on' : ''}`} onClick={onGrid} aria-pressed={gridActive} aria-label={gridLabel} title={gridLabel} data-nav>
            <Icon name="grid" size={20} />
          </button>
        )}
      </div>
    </header>
  );
}
