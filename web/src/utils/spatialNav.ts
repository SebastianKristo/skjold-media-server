// Lightweight spatial (D-pad / arrow key) navigation for TV-style browsing.
// Any element with `data-nav` participates. Scope is the nearest `[data-nav-scope]`
// ancestor (e.g. a modal) or the whole document.

type Dir = 'left' | 'right' | 'up' | 'down';
const KEY_DIR: Record<string, Dir> = { ArrowLeft: 'left', ArrowRight: 'right', ArrowUp: 'up', ArrowDown: 'down' };

function isTyping(el: Element | null): boolean {
  if (!el) return false;
  const tag = el.tagName;
  if (tag === 'TEXTAREA' || tag === 'SELECT') return true;
  if (tag === 'INPUT') {
    const type = (el as HTMLInputElement).type;
    return !['checkbox', 'radio', 'button', 'submit', 'range'].includes(type);
  }
  return (el as HTMLElement).isContentEditable;
}

function visible(el: HTMLElement): boolean {
  const r = el.getBoundingClientRect();
  if (r.width === 0 || r.height === 0) return false;
  const style = getComputedStyle(el);
  return style.visibility !== 'hidden' && style.display !== 'none';
}

function scopeOf(el: Element): ParentNode {
  return el.closest('[data-nav-scope]') ?? document;
}

function findBest(from: HTMLElement, dir: Dir): HTMLElement | null {
  const a = from.getBoundingClientRect();
  const ax = a.left + a.width / 2;
  const ay = a.top + a.height / 2;
  const scope = scopeOf(from);
  const candidates = Array.from(scope.querySelectorAll<HTMLElement>('[data-nav]')).filter(
    (el) => el !== from && scopeOf(el) === scope && visible(el),
  );
  let best: HTMLElement | null = null;
  let bestScore = Infinity;
  for (const el of candidates) {
    const b = el.getBoundingClientRect();
    const bx = b.left + b.width / 2;
    const by = b.top + b.height / 2;
    let primary: number;
    let secondary: number;
    switch (dir) {
      case 'left':
        primary = a.left - b.right;
        if (bx >= ax - 1) continue;
        secondary = Math.abs(by - ay);
        break;
      case 'right':
        primary = b.left - a.right;
        if (bx <= ax + 1) continue;
        secondary = Math.abs(by - ay);
        break;
      case 'up':
        primary = a.top - b.bottom;
        if (by >= ay - 1) continue;
        secondary = Math.abs(bx - ax);
        break;
      case 'down':
        primary = b.top - a.bottom;
        if (by <= ay + 1) continue;
        secondary = Math.abs(bx - ax);
        break;
    }
    // Overlapping in the perpendicular axis is strongly preferred (same row / column).
    const overlap =
      dir === 'left' || dir === 'right'
        ? Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 0
        : Math.min(a.right, b.right) - Math.max(a.left, b.left) > 0;
    const score = Math.max(0, primary) + secondary * (overlap ? 0.5 : 3) + (overlap ? 0 : 200);
    if (score < bestScore) {
      bestScore = score;
      best = el;
    }
  }
  return best;
}

export function installSpatialNav(): () => void {
  const onKey = (e: KeyboardEvent) => {
    const dir = KEY_DIR[e.key];
    if (!dir || e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey || e.shiftKey) return;
    const active = document.activeElement as HTMLElement | null;
    if (isTyping(active)) return;
    if (!active || active === document.body) {
      const first = Array.from(document.querySelectorAll<HTMLElement>('main [data-nav]')).find(visible);
      if (first) {
        e.preventDefault();
        first.focus();
      }
      return;
    }
    if (!active.hasAttribute('data-nav')) return;
    const next = findBest(active, dir);
    if (next) {
      e.preventDefault();
      next.focus({ preventScroll: true });
      next.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'smooth' });
    }
  };
  window.addEventListener('keydown', onKey);
  return () => window.removeEventListener('keydown', onKey);
}
