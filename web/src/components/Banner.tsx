import { useState } from 'react';
import { Link } from 'react-router-dom';
import { readLocal, writeLocal } from '../utils/storage';
import { Icon, type IconName } from './Icon';

interface Props {
  /** localStorage key for the dismissed state. */
  id: string;
  icon: IconName;
  title: string;
  text: string;
  cta: string;
  to: string;
}

/** Dismissible suggestion card (round icon, bold title, muted text, white pill CTA, ×). */
export function Banner({ id, icon, title, text, cta, to }: Props) {
  const key = `skjold.banner.${id}`;
  const [hidden, setHidden] = useState(() => readLocal(key, false));
  if (hidden) return null;
  return (
    <aside className="banner" aria-label={title}>
      <span className="banner__icon" aria-hidden>
        <Icon name={icon} size={22} />
      </span>
      <div className="banner__body">
        <div className="banner__title">{title}</div>
        <div className="banner__text">{text}</div>
      </div>
      <Link to={to} className="banner__cta" data-nav>
        {cta}
      </Link>
      <button
        className="banner__close"
        aria-label="Lukk"
        title="Lukk"
        onClick={() => {
          writeLocal(key, true);
          setHidden(true);
        }}
        data-nav
      >
        <Icon name="close" size={18} />
      </button>
    </aside>
  );
}
