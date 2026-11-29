import { useEffect, useState, type FormEvent } from 'react';
import { api } from '../../api/endpoints';
import type { IdentifyResult, ItemDetail } from '../../api/types';
import { EmptyState, Spinner } from '../../components/Feedback';
import { Img } from '../../components/Img';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';

/** "Fiks treff": search TMDB and re-match the item. */
export function IdentifyDialog({ item, onClose, onDone }: { item: ItemDetail; onClose: () => void; onDone: (d: ItemDetail) => void }) {
  const notify = useToast();
  const [q, setQ] = useState(item.originalTitle || item.title);
  const [year, setYear] = useState(item.year ? String(item.year) : '');
  const [results, setResults] = useState<IdentifyResult[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [choosing, setChoosing] = useState<number | null>(null);

  const search = async (e?: FormEvent) => {
    e?.preventDefault();
    if (!q.trim()) return;
    setBusy(true);
    setError(null);
    try {
      const y = parseInt(year, 10);
      setResults(await api.identifySearch(item.id, q.trim(), isNaN(y) ? null : y));
    } catch (err) {
      setError(errorMessage(err));
    } finally {
      setBusy(false);
    }
  };

  useEffect(() => {
    void search();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const choose = async (r: IdentifyResult) => {
    setChoosing(r.tmdbId);
    try {
      const d = await api.identify(item.id, r.tmdbId);
      notify(`Koblet til «${r.title}»`, 'success');
      onDone(d);
    } catch (err) {
      notify(errorMessage(err), 'error');
      setChoosing(null);
    }
  };

  return (
    <Modal title="Fiks treff" onClose={onClose} size="lg">
      <form className="form form--inline" onSubmit={search}>
        <label className="field field--grow">
          <span className="field__label">Tittel</span>
          <input className="input" value={q} onChange={(e) => setQ(e.target.value)} />
        </label>
        <label className="field field--year">
          <span className="field__label">År</span>
          <input className="input" inputMode="numeric" value={year} onChange={(e) => setYear(e.target.value.replace(/\D/g, '').slice(0, 4))} />
        </label>
        <button className="btn btn--primary" disabled={busy}>
          {busy ? <Spinner size={18} /> : 'Søk'}
        </button>
      </form>
      <p className="field__hint">Fil: {item.mediaSources[0]?.path ?? '–'}</p>
      {error && <p className="form__error">{error}</p>}
      {results && results.length === 0 && <EmptyState icon="search" title="Ingen treff på TMDB" />}
      {results && results.length > 0 && (
        <ul className="identify-results">
          {results.map((r) => (
            <li key={r.tmdbId}>
              <button className="identify-result" onClick={() => choose(r)} disabled={choosing != null} data-nav>
                <Img src={r.posterUrl} title={r.title} className="identify-result__poster" />
                <div className="identify-result__body">
                  <div className="identify-result__title">
                    {r.title} {r.year && <span className="muted">({r.year})</span>}
                    {item.externalIds.tmdb === r.tmdbId && <span className="pill pill--accent">Nåværende</span>}
                  </div>
                  <div className="identify-result__meta">
                    {r.type === 'movie' ? 'Film' : r.type === 'show' || r.type === 'tv' ? 'Serie' : r.type} · TMDB {r.tmdbId}
                  </div>
                  {r.overview && <p className="identify-result__overview">{r.overview}</p>}
                </div>
                {choosing === r.tmdbId && <Spinner size={20} />}
              </button>
            </li>
          ))}
        </ul>
      )}
    </Modal>
  );
}
