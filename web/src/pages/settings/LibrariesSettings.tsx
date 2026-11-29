import { useState, type FormEvent } from 'react';
import { api } from '../../api/endpoints';
import type { Library } from '../../api/types';
import { EmptyState, ErrorState, PageLoader, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Menu } from '../../components/Menu';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage, useAsync } from '../../utils/hooks';
import { FolderBrowser } from './FolderBrowser';

export function LibrariesSettings() {
  const notify = useToast();
  const { data, error, loading, reload } = useAsync(() => api.libraries(), []);
  const [editing, setEditing] = useState<Library | 'new' | null>(null);

  const scan = async (lib: Library, full: boolean) => {
    try {
      await api.scanLibrary(lib.id, full);
      notify(`Skanner «${lib.name}» – se Oppgaver`, 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  const remove = async (lib: Library) => {
    if (!confirm(`Fjerne biblioteket «${lib.name}»? Filene på disken slettes ikke.`)) return;
    try {
      await api.deleteLibrary(lib.id);
      reload();
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  return (
    <div className="settings-section">
      <div className="settings-section__head">
        <h2 className="title">Biblioteker</h2>
        <button className="btn btn--primary btn--sm" onClick={() => setEditing('new')} data-nav>
          <Icon name="plus" size={16} /> Legg til bibliotek
        </button>
      </div>
      {loading && !data && <PageLoader />}
      {error && <ErrorState error={error} onRetry={reload} />}
      {data && data.length === 0 && (
        <EmptyState icon="library" title="Ingen biblioteker">
          Legg til en mappe med filmer eller serier.
        </EmptyState>
      )}
      {data && data.length > 0 && (
        <ul className="group glass-card list">
          {data.map((lib) => (
            <li key={lib.id} className="list__row">
              <div className="list__icon">
                <Icon name={lib.type === 'movies' ? 'film' : 'tv'} size={22} />
              </div>
              <div className="list__main">
                <div className="list__title">{lib.name}</div>
                <div className="list__sub">
                  {lib.type === 'movies' ? 'Filmer' : 'Serier'} · {lib.itemCount} titler · Skannet {formatRelative(lib.lastScanAt) ?? 'aldri'}
                </div>
                <div className="list__sub mono">{lib.paths.join(' · ')}</div>
              </div>
              <div className="list__actions">
                <button className="btn btn--secondary btn--sm" onClick={() => scan(lib, false)} data-nav>
                  <Icon name="refresh" size={16} /> Skann
                </button>
                <Menu
                  label="Flere valg"
                  items={[
                    { label: 'Rediger', icon: 'edit', onSelect: () => setEditing(lib) },
                    { label: 'Full skanning (analyser alle filer)', icon: 'refresh', onSelect: () => scan(lib, true) },
                    'separator',
                    { label: 'Fjern bibliotek', icon: 'trash', danger: true, onSelect: () => remove(lib) },
                  ]}
                />
              </div>
            </li>
          ))}
        </ul>
      )}
      {editing && (
        <LibraryDialog
          library={editing === 'new' ? null : editing}
          onClose={() => setEditing(null)}
          onSaved={() => {
            setEditing(null);
            reload();
          }}
        />
      )}
    </div>
  );
}

function LibraryDialog({ library, onClose, onSaved }: { library: Library | null; onClose: () => void; onSaved: () => void }) {
  const notify = useToast();
  const [name, setName] = useState(library?.name ?? '');
  const [type, setType] = useState<'movies' | 'shows'>(library?.type ?? 'movies');
  const [paths, setPaths] = useState<string[]>(library?.paths ?? []);
  const [browsing, setBrowsing] = useState(false);
  const [busy, setBusy] = useState(false);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      if (library) await api.updateLibrary(library.id, { name: name.trim(), paths });
      else {
        const lib = await api.createLibrary({ name: name.trim(), type, paths });
        api.scanLibrary(lib.id).catch(() => undefined);
        notify(`«${lib.name}» opprettet – skanning startet`, 'success');
      }
      onSaved();
    } catch (err) {
      notify(errorMessage(err), 'error');
      setBusy(false);
    }
  };

  return (
    <>
      <Modal
        title={library ? 'Rediger bibliotek' : 'Nytt bibliotek'}
        onClose={onClose}
        footer={
          <>
            <button className="btn btn--secondary" onClick={onClose}>
              Avbryt
            </button>
            <button className="btn btn--primary" form="lib-form" disabled={busy || !name.trim() || !paths.length}>
              {busy ? <Spinner size={18} /> : 'Lagre'}
            </button>
          </>
        }
      >
        <form id="lib-form" className="form" onSubmit={submit}>
          <label className="field">
            <span className="field__label">Navn</span>
            <input className="input" value={name} onChange={(e) => setName(e.target.value)} placeholder="F.eks. Filmer" required />
          </label>
          {!library && (
            <div className="segmented" role="radiogroup" aria-label="Type">
              <button type="button" role="radio" aria-checked={type === 'movies'} className={type === 'movies' ? 'is-active' : ''} onClick={() => setType('movies')}>
                <Icon name="film" size={16} /> Filmer
              </button>
              <button type="button" role="radio" aria-checked={type === 'shows'} className={type === 'shows' ? 'is-active' : ''} onClick={() => setType('shows')}>
                <Icon name="tv" size={16} /> Serier
              </button>
            </div>
          )}
          <div className="field">
            <span className="field__label">Mapper</span>
            <ul className="path-list">
              {paths.map((p) => (
                <li key={p} className="path-row">
                  <Icon name="folder" size={16} />
                  <span className="mono">{p}</span>
                  <button type="button" className="icon-btn icon-btn--sm" onClick={() => setPaths(paths.filter((x) => x !== p))} aria-label={`Fjern ${p}`}>
                    <Icon name="close" size={14} />
                  </button>
                </li>
              ))}
            </ul>
            <button type="button" className="btn btn--secondary btn--sm" onClick={() => setBrowsing(true)}>
              <Icon name="plus" size={16} /> Legg til mappe
            </button>
          </div>
        </form>
      </Modal>
      {browsing && (
        <FolderBrowser
          initial={paths[paths.length - 1]}
          onClose={() => setBrowsing(false)}
          onPick={(p) => {
            setPaths((ps) => (ps.includes(p) ? ps : [...ps, p]));
            setBrowsing(false);
          }}
        />
      )}
    </>
  );
}
