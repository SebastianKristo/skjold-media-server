import { useEffect, useState } from 'react';
import { api } from '../../api/endpoints';
import type { FsListing } from '../../api/types';
import { ErrorState, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Modal } from '../../components/Modal';
import { errorMessage } from '../../utils/hooks';

function join(base: string, dir: string): string {
  if (dir.startsWith('/') || /^[A-Za-z]:[\\/]/.test(dir)) return dir;
  const sep = base.includes('\\') && !base.includes('/') ? '\\' : '/';
  return base.endsWith(sep) ? `${base}${dir}` : `${base}${sep}${dir}`;
}

/** Browse server folders through /api/fs and pick one. */
export function FolderBrowser({ initial, onPick, onClose }: { initial?: string; onPick: (path: string) => void; onClose: () => void }) {
  const [path, setPath] = useState<string | undefined>(initial);
  const [listing, setListing] = useState<FsListing | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [manual, setManual] = useState('');

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    api
      .fs(path)
      .then((l) => {
        if (cancelled) return;
        setListing(l);
        setManual(l.path);
      })
      .catch((e) => !cancelled && setError(errorMessage(e)))
      .finally(() => !cancelled && setLoading(false));
    return () => {
      cancelled = true;
    };
  }, [path]);

  return (
    <Modal
      title="Velg mappe"
      onClose={onClose}
      size="md"
      footer={
        <>
          <button className="btn btn--secondary" onClick={onClose}>
            Avbryt
          </button>
          <button className="btn btn--primary" disabled={!listing} onClick={() => listing && onPick(listing.path)}>
            Velg denne mappen
          </button>
        </>
      }
    >
      <form
        className="form form--inline"
        onSubmit={(e) => {
          e.preventDefault();
          setPath(manual.trim() || undefined);
        }}
      >
        <input className="input field--grow mono" value={manual} onChange={(e) => setManual(e.target.value)} aria-label="Sti" />
        <button className="btn btn--secondary btn--sm">Gå</button>
      </form>
      {error && <ErrorState error={error} onRetry={() => setPath(listing?.path)} />}
      {loading && !listing && <Spinner />}
      {listing && (
        <ul className="folder-list">
          {listing.parent != null && (
            <li>
              <button className="folder-row" onClick={() => setPath(listing.parent ?? undefined)} data-nav>
                <Icon name="back" size={18} /> ..
              </button>
            </li>
          )}
          {listing.dirs.length === 0 && <li className="muted folder-empty">Ingen undermapper</li>}
          {listing.dirs.map((d) => (
            <li key={d}>
              <button className="folder-row" onClick={() => setPath(join(listing.path, d))} data-nav>
                <Icon name="folder" size={18} /> {d.split(/[\\/]/).filter(Boolean).pop() ?? d}
              </button>
            </li>
          ))}
        </ul>
      )}
    </Modal>
  );
}
