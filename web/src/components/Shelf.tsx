import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { Icon } from './Icon';

interface Props {
  title: string;
  /** Makes the title a link («Nylig lagt til i Filmer ›»), like Plex hubs. */
  seeAll?: string;
  children: ReactNode;
  variant?: 'poster' | 'thumb' | 'person';
  /** Optional element placed after the title (e.g. a count). */
  extra?: ReactNode;
  /** Wrap into a grid instead of a horizontal row. */
  wrap?: boolean;
}

/** Plex hub: bold title left, ‹ › paging arrows right (left disabled at the start), one page per click. */
export function Shelf({ title, seeAll, children, variant = 'poster', extra, wrap }: Props) {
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
  }, [update, children, wrap]);

  const page = (dir: 1 | -1) => {
    const el = row.current;
    if (!el) return;
    const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    // One full page: the visible width minus a card's gap so the next card starts at the left edge.
    el.scrollBy({ left: dir * (el.clientWidth - 16), behavior: reduce ? 'auto' : 'smooth' });
  };

  return (
    <section className={`shelf shelf--${variant} ${wrap ? 'shelf--wrap' : ''}`} aria-label={title}>
      <header className="shelf__header">
        <h2 className="shelf__title">
          {seeAll ? (
            <Link to={seeAll} className="shelf__title-link" data-nav>
              {title}
              <Icon name="chevronRight" size={20} strokeWidth={2.4} className="shelf__title-chev" />
            </Link>
          ) : (
            title
          )}
        </h2>
        {extra}
        {!wrap && (canPrev || canNext) && (
          <div className="shelf__arrows">
            <button className="shelf__arrow" onClick={() => page(-1)} disabled={!canPrev} aria-label={`Bla tilbake i ${title}`} title="Forrige">
              <Icon name="chevronLeft" size={22} strokeWidth={2.2} />
            </button>
            <button className="shelf__arrow" onClick={() => page(1)} disabled={!canNext} aria-label={`Bla videre i ${title}`} title="Neste">
              <Icon name="chevronRight" size={22} strokeWidth={2.2} />
            </button>
          </div>
        )}
      </header>
      <div className="shelf__row" ref={row} onScroll={update}>
        {children}
      </div>
    </section>
  );
}
