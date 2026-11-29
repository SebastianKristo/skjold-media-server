// Multi-select from the round checkbox in the top-left corner of a card (Plex style) + a floating action bar.
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { useLocation } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { ItemSummary } from '../api/types';
import { errorMessage } from '../utils/hooks';
import { Icon } from './Icon';
import { useToast } from './Toast';

interface SelectionCtx {
  selected: Map<string, ItemSummary>;
  active: boolean;
  toggle: (item: ItemSummary) => void;
  clear: () => void;
}

const Ctx = createContext<SelectionCtx>({ selected: new Map(), active: false, toggle: () => undefined, clear: () => undefined });
export const useSelection = () => useContext(Ctx);

export function SelectionProvider({ children }: { children: ReactNode }) {
  const [selected, setSelected] = useState<Map<string, ItemSummary>>(new Map());
  const loc = useLocation();
  const toggle = useCallback((item: ItemSummary) => {
    setSelected((prev) => {
      const next = new Map(prev);
      if (next.has(item.id)) next.delete(item.id);
      else next.set(item.id, item);
      return next;
    });
  }, []);
  const clear = useCallback(() => setSelected(new Map()), []);
  useEffect(() => clear(), [loc.pathname, clear]);
  const value = useMemo(() => ({ selected, active: selected.size > 0, toggle, clear }), [selected, toggle, clear]);
  return (
    <Ctx.Provider value={value}>
      {children}
      {selected.size > 0 && <SelectionBar />}
    </Ctx.Provider>
  );
}

function SelectionBar() {
  const { selected, clear } = useSelection();
  const notify = useToast();
  const [busy, setBusy] = useState(false);
  const items = [...selected.values()];

  const apply = async (label: string, fn: (it: ItemSummary) => Promise<unknown>) => {
    setBusy(true);
    try {
      await Promise.all(items.map(fn));
      notify(`${label} (${items.length})`, 'success');
      clear();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="selbar" role="toolbar" aria-label="Valgte titler">
      <span className="selbar__count">{items.length} valgt</span>
      <button className="selbar__btn" disabled={busy} onClick={() => apply('Merket som sett', (it) => api.setPlayed(it.id, true))}>
        <Icon name="check" size={18} /> Merk som sett
      </button>
      <button className="selbar__btn" disabled={busy} onClick={() => apply('Merket som usett', (it) => api.setPlayed(it.id, false))}>
        <Icon name="circle" size={18} /> Merk som usett
      </button>
      <button className="selbar__btn" disabled={busy} onClick={() => apply('Lagt til i favoritter', (it) => api.setFavorite(it.id, true))}>
        <Icon name="bookmark" size={18} /> Favoritt
      </button>
      <button className="selbar__close" onClick={clear} aria-label="Fjern valg" title="Fjern valg">
        <Icon name="close" size={18} />
      </button>
    </div>
  );
}
