import { useState, type CSSProperties } from 'react';
import { imageUrl } from '../api/client';
import { hueFor } from '../utils/format';

interface Props {
  src: string | null | undefined;
  /** Used for alt text and for the fallback placeholder. */
  title: string;
  width?: number;
  className?: string;
  /** Show the title inside the placeholder (default true). */
  showTitle?: boolean;
  eager?: boolean;
  style?: CSSProperties;
  round?: boolean;
}

/** Lazy image with a graceful gradient + title placeholder when missing or broken. */
export function Img({ src, title, width, className = '', showTitle = true, eager, style, round }: Props) {
  const [failed, setFailed] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const url = imageUrl(src, width);
  const hue = hueFor(title || '?');
  const placeholderStyle: CSSProperties = {
    background: `linear-gradient(145deg, hsl(${hue} 32% 26%), hsl(${(hue + 40) % 360} 38% 12%))`,
    ...style,
  };
  if (!url || failed) {
    return (
      <div className={`img img--placeholder ${round ? 'img--round' : ''} ${className}`} style={placeholderStyle} role="img" aria-label={title}>
        {showTitle && <span className="img__title">{round ? initials(title) : title}</span>}
      </div>
    );
  }
  return (
    <div className={`img ${round ? 'img--round' : ''} ${className}`} style={placeholderStyle}>
      <img
        src={url}
        alt={title}
        loading={eager ? 'eager' : 'lazy'}
        decoding="async"
        draggable={false}
        className={loaded ? 'is-loaded' : ''}
        onLoad={() => setLoaded(true)}
        onError={() => setFailed(true)}
      />
    </div>
  );
}

function initials(name: string): string {
  return name
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => p[0]?.toUpperCase())
    .join('');
}
