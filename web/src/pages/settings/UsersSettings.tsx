import { useState, type FormEvent } from 'react';
import { api } from '../../api/endpoints';
import type { AdminUser } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { ErrorState, PageLoader, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { useToast } from '../../components/Toast';
import { errorMessage, useAsync } from '../../utils/hooks';

export function UsersSettings() {
  const { user: me } = useAuth();
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => api.users(), []);
  const [form, setForm] = useState({ username: '', password: '', isAdmin: false });
  const [busy, setBusy] = useState(false);

  const create = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const u = await api.createUser({ ...form, username: form.username.trim() });
      setData((d) => [...(d ?? []), u]);
      setForm({ username: '', password: '', isAdmin: false });
      notify(`Bruker «${u.username}» opprettet`, 'success');
    } catch (err) {
      notify(errorMessage(err), 'error');
    } finally {
      setBusy(false);
    }
  };

  const remove = async (u: AdminUser) => {
    if (!confirm(`Slette brukeren «${u.username}»?`)) return;
    try {
      await api.deleteUser(u.id);
      setData((d) => (d ?? []).filter((x) => x.id !== u.id));
    } catch (err) {
      notify(errorMessage(err), 'error');
    }
  };

  return (
    <div className="settings-section">
      <h2 className="title">Brukere</h2>
      {loading && !data && <PageLoader />}
      {error && <ErrorState error={error} onRetry={reload} />}
      {data && (
        <ul className="group glass-card list">
          {data.map((u) => (
            <li key={u.id} className="list__row">
              <div className="avatar">{u.username.slice(0, 1).toUpperCase()}</div>
              <div className="list__main">
                <div className="list__title">
                  {u.username} {u.id === me?.id && <span className="muted">(deg)</span>}
                </div>
                <div className="list__sub">{u.isAdmin ? 'Administrator' : 'Bruker'}</div>
              </div>
              {u.id !== me?.id && (
                <button className="icon-btn icon-btn--danger" onClick={() => remove(u)} aria-label={`Slett ${u.username}`} data-nav>
                  <Icon name="trash" size={18} />
                </button>
              )}
            </li>
          ))}
        </ul>
      )}
      <form className="group glass-card form" onSubmit={create}>
        <h3 className="group__title">Ny bruker</h3>
        <div className="form__row">
          <label className="field field--grow">
            <span className="field__label">Brukernavn</span>
            <input className="input" value={form.username} onChange={(e) => setForm({ ...form, username: e.target.value })} required autoComplete="off" />
          </label>
          <label className="field field--grow">
            <span className="field__label">Passord</span>
            <input className="input" type="password" value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} required autoComplete="new-password" />
          </label>
        </div>
        <label className="check">
          <input type="checkbox" checked={form.isAdmin} onChange={(e) => setForm({ ...form, isAdmin: e.target.checked })} />
          Administrator (kan endre biblioteker, metadata og innstillinger)
        </label>
        <div>
          <button className="btn btn--primary btn--sm" disabled={busy || !form.username || !form.password}>
            {busy ? <Spinner size={16} /> : <Icon name="plus" size={16} />} Opprett bruker
          </button>
        </div>
      </form>
    </div>
  );
}
