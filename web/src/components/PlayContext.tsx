// Player entry points shared by cards, shelves and detail pages.
// play(item) asks «Fortsett avspilling» (resume dialog, Plex style) when there is a saved position; the gold
// «Fortsett» button on detail pages resumes directly via playHref().
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemSummary } from '../api/types';
import { formatClock } from '../utils/format';
import { Icon } from './Icon';

/** `/play/:id` (resumes automatically), `?t=0` from the start, `?t=<sec>` from a position. */
export function playHref(id: string, opts: { t?: number; sub?: string | null } = {}): string {
  const q: string[] = [];
  if (opts.t != null) q.push(`t=${Math.max(0, Math.floor(opts.t))}`);
  if (opts.sub) q.push(`sub=${encodeURIComponent(opts.sub)}`);
  return `/play/${encodeURIComponent(id)}${q.length ? `?${q.join('&')}` : ''}`;
}

/** Saved position worth resuming (Plex: more than ~30 s in and not finished). */
export function resumePosition(item: Pick<ItemSummary, 'userData' | 'type'> | null | undefined): number {
  if (!item || item.type === 'show' || item.type === 'season') return 0;
  const ud = item.userData;
  return !ud.played && ud.position > 30 ? ud.position : 0;
}

interface PlayCtx {
  /** Play an item, asking whether to resume when it has a position. Shows/seasons play their next episode. */
  play: (item: ItemSummary, opts?: { sub?: string | null }) => void;
}

const Ctx = createContext<PlayCtx>({ play: () => undefined });
export const usePlay = () => useContext(Ctx);

interface Pending {
  item: ItemSummary;
  position: number;
  sub?: string | null;
}

export function PlayProvider({ children }: { children: ReactNode }) {
  const navigate = useNavigate();
  const [pending, setPending] = useState<Pending | null>(null);

  const play = useCallback(
    (item: ItemSummary, opts: { sub?: string | null } = {}) => {
      const go = (target: ItemSummary) => {
        const pos = resumePosition(target);
        if (pos > 0) setPending({ item: target, position: pos, sub: opts.sub });
        else navigate(playHref(target.id, { t: target.userData.played ? 0 : undefined, sub: opts.sub }));
      };
      if (item.type === 'show' || item.type === 'season') {
        // Resolve the next episode first so the resume question is about the right one.
        api
          .item(item.id)
          .then((d) => (d.nextUp ? go(d.nextUp) : navigate(playHref(item.id))))
          .catch(() => navigate(playHref(item.id)));
        return;
      }
      go(item);
    },
    [navigate],
  );

  const value = useMemo(() => ({ play }), [play]);
  return (
    <Ctx.Provider value={value}>
      {children}
      {pending && (
        <ResumeDialog
          position={pending.position}
          runtime={pending.item.runtime}
          onClose={() => setPending(null)}
          onResume={() => {
            setPending(null);
            navigate(playHref(pending.item.id, { t: pending.position, sub: pending.sub }));
          }}
          onRestart={() => {
            setPending(null);
            navigate(playHref(pending.item.id, { t: 0, sub: pending.sub }));
          }}
        />
      )}
    </Ctx.Provider>
  );
}

function remainingLabel(position: number, runtime: number | null): string | null {
  if (!runtime || runtime <= position) return null;
  const min = Math.max(1, Math.round((runtime - position) / 60));
  return min >= 60 ? `${Math.floor(min / 60)} t ${min % 60} min igjen` : `${min} min igjen`;
}

/** «Fortsett avspilling»: centered dialog over a dimmed, blurred backdrop. ↑/↓ move, Enter picks, Esc closes. */
export function ResumeDialog({
  position,
  runtime,
  onResume,
  onRestart,
  onClose,
}: {
  position: number;
  runtime: number | null;
  onResume: () => void;
  onRestart: () => void;
  onClose: () => void;
}) {
  const [focus, setFocus] = useState(0);
  const rows = useRef<(HTMLButtonElement | null)[]>([]);
  const left = remainingLabel(position, runtime);

  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null;
    rows.current[0]?.focus();
    document.body.classList.add('has-modal');
    return () => {
      document.body.classList.remove('has-modal');
      prev?.focus?.();
    };
  }, []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        e.stopPropagation();
        setFocus((f) => {
          const n = e.key === 'ArrowDown' ? Math.min(1, f + 1) : Math.max(0, f - 1);
          rows.current[n]?.focus();
          return n;
        });
      } else if (e.key === 'Tab') {
        e.preventDefault();
        const n = focus === 0 ? 1 : 0;
        setFocus(n);
        rows.current[n]?.focus();
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [onClose, focus]);

  return createPortal(
    <div className="resume-backdrop" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="resume" role="dialog" aria-modal="true" aria-labelledby="resume-title">
        <header className="resume__head">
          <h2 id="resume-title" className="resume__title">
            Fortsett avspilling
          </h2>
          <button className="resume__close" onClick={onClose} aria-label="Lukk" tabIndex={-1}>
            <Icon name="close" size={22} />
          </button>
        </header>
        <div className="resume__rows" role="menu">
          <button
            ref={(el) => (rows.current[0] = el)}
            role="menuitem"
            className={`resume__row ${focus === 0 ? 'is-focused' : ''}`}
            onClick={onResume}
            onMouseEnter={() => setFocus(0)}
            onFocus={() => setFocus(0)}
          >
            Fortsett fra {formatClock(position)}
            {left && <span className="resume__left"> — {left}</span>}
          </button>
          <button
            ref={(el) => (rows.current[1] = el)}
            role="menuitem"
            className={`resume__row ${focus === 1 ? 'is-focused' : ''}`}
            onClick={onRestart}
            onMouseEnter={() => setFocus(1)}
            onFocus={() => setFocus(1)}
          >
            Start fra begynnelsen
          </button>
        </div>
      </div>
    </div>,
    document.body,
  );
}
