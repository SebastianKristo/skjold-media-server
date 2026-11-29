import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { api } from '../../api/endpoints';
import type { ItemDetail, ItemSummary } from '../../api/types';
import { Icon } from '../../components/Icon';
import { Menu } from '../../components/Menu';

/** «‹ ☰ ▾ ›» on episode and season pages: previous / next sibling and a dropdown with all of them. */
export function SiblingStepper({ item }: { item: ItemDetail }) {
  const navigate = useNavigate();
  const parentId = item.type === 'episode' ? item.seasonId : item.type === 'season' ? item.showId : null;
  const [siblings, setSiblings] = useState<ItemSummary[] | null>(null);

  useEffect(() => {
    if (!parentId) return;
    const ctrl = new AbortController();
    api
      .children(parentId, ctrl.signal)
      .then((list) => setSiblings(list.filter((s) => s.type === item.type)))
      .catch(() => setSiblings([]));
    return () => ctrl.abort();
  }, [parentId, item.type]);

  if (!parentId || !siblings || siblings.length < 2) return null;
  const idx = siblings.findIndex((s) => s.id === item.id);
  const prev = idx > 0 ? siblings[idx - 1] : null;
  const next = idx >= 0 && idx < siblings.length - 1 ? siblings[idx + 1] : null;
  const go = (s: ItemSummary) => navigate(`/item/${encodeURIComponent(s.id)}`, { replace: true });
  const label = (s: ItemSummary) =>
    s.type === 'episode' ? `${s.episodeNumber != null ? `${s.episodeNumber}. ` : ''}${s.title}` : s.title || `Sesong ${s.seasonNumber}`;
  const what = item.type === 'episode' ? 'episode' : 'sesong';

  return (
    <div className="stepper" role="group" aria-label={item.type === 'episode' ? 'Episoder' : 'Sesonger'}>
      <button className="phead__icon" onClick={() => prev && go(prev)} disabled={!prev} aria-label={`Forrige ${what}`} title={prev ? label(prev) : undefined} data-nav>
        <Icon name="chevronLeft" size={20} strokeWidth={2.2} />
      </button>
      <Menu
        label={item.type === 'episode' ? 'Velg episode' : 'Velg sesong'}
        portal
        tooltip={false}
        buttonClassName="stepper__list"
        trigger={
          <>
            <Icon name="list" size={20} />
            <Icon name="caretDown" size={14} />
          </>
        }
        items={siblings.map((s) => ({ label: label(s), checked: s.id === item.id, onSelect: () => go(s) }))}
      />
      <button className="phead__icon" onClick={() => next && go(next)} disabled={!next} aria-label={`Neste ${what}`} title={next ? label(next) : undefined} data-nav>
        <Icon name="chevronRight" size={20} strokeWidth={2.2} />
      </button>
    </div>
  );
}
