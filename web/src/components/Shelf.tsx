import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { Icon } from './Icon';

interface Props {
  title: string;
  seeAll?: string;
  children: ReactNode;
  variant?: 'poster' | 'thumb' | 'person';
  /** Optional element placed between the title and the controls (e.g. a count). */
  extra?: ReactNode;
}

/** Horizontal row: big title, «VIS ALLE» and ‹ › paging arrows (disabled at the ends). */
export function Shelf({ title, seeAll, children, variant = 'poster', extra }: Props) {
  const row = useRef<HTMLDivElement>(null);
  const [canPrev, setCanPrev] = useState(false);
  const [canNext, setCanNext] = useState(false);

  const update = useCallback(() => {
    const el = row.current;
    if (!el) return;
    setCanPrev(el.scrollLeft > 4);
    setCanNext(el.scrollLeft + el.clientWidth < el.scrollWidth - 4);
  }, []);

  useEffect(() => {
    update();
    const el = row.current;
    if (!el) return;
    const ro = new ResizeObserver(update);
    ro.observe(el);
    return () => ro.disconnect();
  }, [update, children]);

  const page = (dir: 1 | -1) => {
    const el = row.current;
    if (!el) return;
    const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    el.scrollBy({ left: dir * el.clientWidth * 0.85, behavior: reduce ? 'auto' : 'smooth' });
  };

  const showArrows = canPrev || canNext;

  return (
    <section className={`shelf shelf--${variant}`} aria-label={title}>
      <header className="shelf__header">
        <h2 className="shelf__title">{title}</h2>
        {extra}
        <div className="shelf__controls">
          {seeAll && (
            <Link to={seeAll} className="shelf__more">
              Vis alle
            </Link>
          )}
          {showArrows && (
            <div className="shelf__arrows">
              <button className="shelf__arrow" onClick={() => page(-1)} disabled={!canPrev} aria-label={`Bla tilbake i ${title}`} title="Forrige">
                <Icon name="chevronLeft" size={22} />
              </button>
              <button className="shelf__arrow" onClick={() => page(1)} disabled={!canNext} aria-label={`Bla videre i ${title}`} title="Neste">
                <Icon name="chevronRight" size={22} />
              </button>
            </div>
          )}
        </div>
      </header>
      <div className="shelf__row" ref={row} onScroll={update}>
        {children}
      </div>
    </section>
  );
}
