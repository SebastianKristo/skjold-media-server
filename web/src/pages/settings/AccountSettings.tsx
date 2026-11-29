import { useState, type FormEvent } from 'react';
import { api } from '../../api/endpoints';
import { useAuth } from '../../auth/AuthContext';
import { ErrorState, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage, useAsync } from '../../utils/hooks';
import { PasswordlessAccountSections } from './PasswordlessSettings';
import { Row } from './PlaybackSettings';

export function AccountSettings() {
  const { user, system, logout } = useAuth();
  if (!user) return null;
  return (
    <div className="settings-section">
      <h2 className="title">Konto</h2>
      <div className="group glass-card">
        <Row label="Brukernavn">
          <span>{user.username}</span>
        </Row>
        <Row label="Rolle">
          <span>{user.isAdmin ? 'Administrator' : 'Bruker'}</span>
        </Row>
      </div>
      <PasswordForm />
      <PasswordlessAccountSections />
      <Devices />
      <div className="group glass-card">
        <h3 className="group__title">Server</h3>
        <Row label="Navn">
          <span>{system?.name}</span>
        </Row>
        <Row label="Versjon">
          <span>{system?.version}</span>
        </Row>
        <Row label="Tilkobling">
          <span>{system?.isRemote ? 'Ekstern (internett)' : 'Lokalt nettverk'}</span>
        </Row>
        {system?.remoteUrl && (
          <Row label="Ekstern adresse">
            <a href={system.remoteUrl} target="_blank" rel="noreferrer">
              {system.remoteUrl}
            </a>
          </Row>
        )}
      </div>
      <div>
        <button className="btn btn--danger" onClick={logout} data-nav>
          <Icon name="logout" size={18} /> Logg ut
        </button>
      </div>
    </div>
  );
}

function PasswordForm() {
  const notify = useToast();
  // Accounts created from a Skjold account have no password until one is chosen here.
  const [noPassword, setNoPassword] = useState(useAuth().user?.hasPassword === false);
  const [form, setForm] = useState({ current: '', next: '', confirm: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (form.next !== form.confirm) return setError('De nye passordene er ikke like');
    if (form.next.length < 6) return setError('Passordet må ha minst 6 tegn');
    setBusy(true);
    setError(null);
    try {
      await api.changePassword(form.current, form.next);
      setForm({ current: '', next: '', confirm: '' });
      notify(noPassword ? 'Passordet er lagret – du kan nå også logge inn med passord' : 'Passordet er endret', 'success');
      setNoPassword(false);
    } catch (err) {
      setError(errorMessage(err));
    } finally {
      setBusy(false);
    }
  };
  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement>) => setForm({ ...form, [k]: e.target.value });

  return (
    <form className="group glass-card form" onSubmit={submit}>
      <h3 className="group__title">{noPassword ? 'Velg passord' : 'Endre passord'}</h3>
      {noPassword ? (
        <p className="field__hint">Kontoen ble opprettet med Skjold og har ikke passord ennå. Velg et hvis du også vil logge inn med brukernavn og passord.</p>
      ) : (
        <label className="field">
          <span className="field__label">Nåværende passord</span>
          <input className="input" type="password" autoComplete="current-password" value={form.current} onChange={set('current')} required />
        </label>
      )}
      <div className="form__row">
        <label className="field">
          <span className="field__label">Nytt passord</span>
          <input className="input" type="password" autoComplete="new-password" value={form.next} onChange={set('next')} required />
        </label>
        <label className="field">
          <span className="field__label">Gjenta nytt passord</span>
          <input className="input" type="password" autoComplete="new-password" value={form.confirm} onChange={set('confirm')} required />
        </label>
      </div>
      {error && <p className="form__error">{error}</p>}
      <div>
        <button className="btn btn--primary btn--sm" disabled={busy || (!noPassword && !form.current) || !form.next}>
          {busy ? <Spinner size={16} /> : noPassword ? 'Lagre passord' : 'Endre passord'}
        </button>
      </div>
    </form>
  );
}

function Devices() {
  const { data, error, reload } = useAsync(() => api.devices(), []);
  if (error) return <ErrorState error={error} onRetry={reload} />;
  if (!data || data.length === 0) return null;
  return (
    <div className="group glass-card list">
      <h3 className="group__title">Enheter</h3>
      {data.map((d) => (
        <div key={d.id} className="list__row">
          <div className="list__icon">
            <Icon name={/tv/i.test(d.type) ? 'tv' : 'user'} size={20} />
          </div>
          <div className="list__main">
            <div className="list__title">
              {d.name} {d.current && <span className="pill pill--accent">Denne enheten</span>}
            </div>
            <div className="list__sub">
              {d.type} · sist sett {formatRelative(d.lastSeenAt ?? d.createdAt) ?? 'ukjent'}
            </div>
          </div>
        </div>
      ))}
    </div>
  );
}
