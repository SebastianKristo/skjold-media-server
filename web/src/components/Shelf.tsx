import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { Icon } from './Icon';

interface Props {
  title: string;
  seeAll?: string;
  children: ReactNode;
  variant?: 'poster' | 'thumb' | 'person';
}

/** Horizontal, snap-scrolling row with optional paging arrows on pointer devices. */
export function Shelf({ title, seeAll, children, variant = 'poster' }: Props) {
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
    el.scrollBy({ left: dir * el.clientWidth * 0.85, behavior: 'smooth' });
  };

  return (
    <section className={`shelf shelf--${variant}`}>
      <header className="shelf__header">
        <h2 className="shelf__title">{title}</h2>
        {seeAll && (
          <Link to={seeAll} className="shelf__more">
            Se alle <Icon name="chevronRight" size={16} />
          </Link>
        )}
      </header>
      <div className="shelf__viewport">
        {canPrev && (
          <button className="shelf__arrow shelf__arrow--prev" onClick={() => page(-1)} aria-label="Forrige" tabIndex={-1}>
            <Icon name="chevronLeft" size={26} />
          </button>
        )}
        <div className="shelf__row" ref={row} onScroll={update}>
          {children}
        </div>
        {canNext && (
          <button className="shelf__arrow shelf__arrow--next" onClick={() => page(1)} aria-label="Neste" tabIndex={-1}>
            <Icon name="chevronRight" size={26} />
          </button>
        )}
      </div>
    </section>
  );
}
