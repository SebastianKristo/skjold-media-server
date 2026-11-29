import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import type { ItemDetail } from '../api/types';
import { formatRating, formatRuntime } from '../utils/format';
import { Pill } from './Feedback';
import { Icon } from './Icon';
import { Img } from './Img';

/** Full-bleed featured carousel for the home screen. */
export function Hero({ items }: { items: ItemDetail[] }) {
  const [index, setIndex] = useState(0);
  const [paused, setPaused] = useState(false);
  const count = items.length;

  useEffect(() => {
    if (count < 2 || paused) return;
    const t = setTimeout(() => setIndex((i) => (i + 1) % count), 9000);
    return () => clearTimeout(t);
  }, [index, count, paused]);

  if (!count) return null;

  return (
    <section
      className="hero"
      aria-roledescription="karusell"
      aria-label="Utvalgt"
      onMouseEnter={() => setPaused(true)}
      onMouseLeave={() => setPaused(false)}
      onFocus={() => setPaused(true)}
      onBlur={() => setPaused(false)}
    >
      {items.map((item, i) => (
        <HeroSlide key={item.id} item={item} active={i === index} />
      ))}
      {count > 1 && (
        <div className="hero__dots" role="tablist">
          {items.map((it, i) => (
            <button
              key={it.id}
              role="tab"
              aria-selected={i === index}
              aria-label={it.title}
              className={`hero__dot ${i === index ? 'is-active' : ''}`}
              onClick={() => setIndex(i)}
            />
          ))}
        </div>
      )}
    </section>
  );
}

function HeroSlide({ item, active }: { item: ItemDetail; active: boolean }) {
  const playTarget = item.type === 'show' ? item.nextUp : item;
  const resume = playTarget && playTarget.userData.position > 0 && !playTarget.userData.played;
  const pills = [
    item.year ? String(item.year) : null,
    formatRating(item.rating) ? `★ ${formatRating(item.rating)}` : null,
    item.officialRating,
    item.type === 'movie' ? formatRuntime(item.runtime) : item.childCount ? `${item.childCount} sesonger` : null,
    ...item.genres.slice(0, 2),
  ].filter(Boolean) as string[];

  return (
    <div className={`hero__slide ${active ? 'is-active' : ''}`} aria-hidden={!active}>
      <Img src={item.backdropUrl} title={item.title} width={1920} className="hero__backdrop" showTitle={false} eager={active} />
      <div className="hero__scrim" />
      <div className="hero__content">
        {item.logoUrl ? (
          <Img src={item.logoUrl} title={item.title} width={600} className="hero__logo" showTitle={false} />
        ) : (
          <h1 className="hero__title">{item.title}</h1>
        )}
        {item.logoUrl && <h1 className="sr-only">{item.title}</h1>}
        <div className="pills">{pills.map((p) => <Pill key={p}>{p}</Pill>)}</div>
        {item.overview && <p className="hero__overview">{item.tagline || item.overview}</p>}
        <div className="hero__actions">
          {playTarget && (
            <Link to={`/play/${encodeURIComponent(playTarget.id)}`} className="btn btn--primary" tabIndex={active ? 0 : -1} data-nav={active ? '' : undefined}>
              <Icon name="play" size={18} /> {resume ? 'Fortsett' : 'Spill av'}
            </Link>
          )}
          <Link to={`/item/${encodeURIComponent(item.id)}`} className="btn btn--glass" tabIndex={active ? 0 : -1} data-nav={active ? '' : undefined}>
            <Icon name="info" size={18} /> Mer info
          </Link>
        </div>
      </div>
    </div>
  );
}
