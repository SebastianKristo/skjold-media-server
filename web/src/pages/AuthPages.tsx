import { useState, type FormEvent } from 'react';
import { ApiError } from '../api/client';
import { api } from '../api/endpoints';
import { useAuth } from '../auth/AuthContext';
import { Spinner } from '../components/Feedback';
import { Logo } from '../components/Icon';
import { errorMessage, useDocumentTitle } from '../utils/hooks';

function deviceName(): string {
  const ua = navigator.userAgent;
  const browser = /Edg\//.test(ua) ? 'Edge' : /Firefox\//.test(ua) ? 'Firefox' : /Chrome\//.test(ua) ? 'Chrome' : /Safari\//.test(ua) ? 'Safari' : 'Nettleser';
  const os = /iPhone|iPad/.test(ua) ? 'iOS' : /Android/.test(ua) ? 'Android' : /Mac OS X/.test(ua) ? 'macOS' : /Windows/.test(ua) ? 'Windows' : /Linux/.test(ua) ? 'Linux' : '';
  return [browser, os].filter(Boolean).join(' på ');
}

function AuthFrame({ title, subtitle, children }: { title: string; subtitle?: string; children: React.ReactNode }) {
  return (
    <div className="auth">
      <div className="auth__glow" aria-hidden />
      <div className="auth__card glass">
        <div className="auth__logo">
          <Logo size={56} />
        </div>
        <h1 className="auth__title">{title}</h1>
        {subtitle && <p className="auth__subtitle">{subtitle}</p>}
        {children}
      </div>
    </div>
  );
}

export function LoginPage() {
  const { completeAuth, system } = useAuth();
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useDocumentTitle('Logg inn');

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const res = await api.login({ username: username.trim(), password, deviceName: deviceName(), deviceType: 'web' });
      completeAuth(res);
    } catch (err) {
      setError(err instanceof ApiError && (err.status === 401 || err.status === 403) ? 'Feil brukernavn eller passord' : errorMessage(err));
    } finally {
      setBusy(false);
    }
  };

  return (
    <AuthFrame title={system?.name || 'Skjold'} subtitle="Logg inn for å fortsette">
      <form className="form" onSubmit={submit}>
        <label className="field">
          <span className="field__label">Brukernavn</span>
          <input className="input" autoComplete="username" autoFocus value={username} onChange={(e) => setUsername(e.target.value)} required />
        </label>
        <label className="field">
          <span className="field__label">Passord</span>
          <input className="input" type="password" autoComplete="current-password" value={password} onChange={(e) => setPassword(e.target.value)} required />
        </label>
        {error && <p className="form__error" role="alert">{error}</p>}
        <button className="btn btn--primary btn--block" disabled={busy || !username || !password}>
          {busy ? <Spinner size={18} /> : 'Logg inn'}
        </button>
      </form>
      {system && <p className="auth__footer">Versjon {system.version}</p>}
    </AuthFrame>
  );
}

export function SetupPage() {
  const { completeAuth } = useAuth();
  const [form, setForm] = useState({ serverName: 'Skjold', username: '', password: '', confirm: '', tmdbApiKey: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useDocumentTitle('Kom i gang');
  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement>) => setForm({ ...form, [k]: e.target.value });

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (form.password !== form.confirm) {
      setError('Passordene er ikke like');
      return;
    }
    if (form.password.length < 6) {
      setError('Passordet må ha minst 6 tegn');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const res = await api.setup({
        username: form.username.trim(),
        password: form.password,
        serverName: form.serverName.trim() || undefined,
        tmdbApiKey: form.tmdbApiKey.trim() || undefined,
      });
      completeAuth(res);
    } catch (err) {
      setError(errorMessage(err));
    } finally {
      setBusy(false);
    }
  };

  return (
    <AuthFrame title="Velkommen til Skjold" subtitle="Sett opp serveren din og opprett en administratorkonto.">
      <form className="form" onSubmit={submit}>
        <label className="field">
          <span className="field__label">Servernavn</span>
          <input className="input" value={form.serverName} onChange={set('serverName')} />
        </label>
        <label className="field">
          <span className="field__label">Brukernavn (administrator)</span>
          <input className="input" autoComplete="username" autoFocus value={form.username} onChange={set('username')} required />
        </label>
        <div className="form__row">
          <label className="field">
            <span className="field__label">Passord</span>
            <input className="input" type="password" autoComplete="new-password" value={form.password} onChange={set('password')} required />
          </label>
          <label className="field">
            <span className="field__label">Gjenta passord</span>
            <input className="input" type="password" autoComplete="new-password" value={form.confirm} onChange={set('confirm')} required />
          </label>
        </div>
        <label className="field">
          <span className="field__label">TMDB API-nøkkel (valgfritt)</span>
          <input className="input" value={form.tmdbApiKey} onChange={set('tmdbApiKey')} placeholder="Brukes til plakater og metadata" />
          <span className="field__hint">Kan legges inn senere under Innstillinger → Server.</span>
        </label>
        {error && <p className="form__error" role="alert">{error}</p>}
        <button className="btn btn--primary btn--block" disabled={busy || !form.username || !form.password}>
          {busy ? <Spinner size={18} /> : 'Fullfør oppsett'}
        </button>
      </form>
    </AuthFrame>
  );
}

export function UnreachablePage() {
  const { error, retry } = useAuth();
  return (
    <AuthFrame title="Finner ikke serveren" subtitle={error ?? 'Serveren svarer ikke.'}>
      <button className="btn btn--primary btn--block" onClick={retry} autoFocus>
        Prøv igjen
      </button>
    </AuthFrame>
  );
}
