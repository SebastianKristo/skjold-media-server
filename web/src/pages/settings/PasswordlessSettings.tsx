// Konto: passkeys, «Logg inn med Skjold»-kobling and «Koble til en enhet». Server (admin): Skjold-ID (OIDC) settings.
import { browserSupportsWebAuthn, startRegistration } from '@simplewebauthn/browser';
import { useEffect, useState, type FormEvent } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { api } from '../../api/endpoints';
import { passkeyError, pwless, type Passkey, type SkjoldIdSettings } from '../../api/passwordless';
import type { ServerSettings } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { ErrorState, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage, useAsync } from '../../utils/hooks';
import '../../styles/linkdevice.css';

function KeyIcon({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M14.5 4a5.5 5.5 0 1 1-4.9 8L3 18.5V21h3v-2h2v-2h2l1.6-1.6A5.5 5.5 0 0 1 14.5 4zM16 8h.01" />
    </svg>
  );
}

function Switch({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <button type="button" role="switch" aria-checked={checked} aria-label={label} className={`switch ${checked ? 'is-on' : ''}`} onClick={() => onChange(!checked)} data-nav>
      <span className="switch__knob" />
    </button>
  );
}

/** All passwordless sections of the Konto tab. */
export function PasswordlessAccountSections() {
  return (
    <>
      <LinkDeviceSection />
      <PasskeysSection />
      <SkjoldIdAccountSection />
    </>
  );
}

function LinkDeviceSection() {
  return (
    <div className="group glass-card">
      <div className="setting-row">
        <div className="setting-row__text">
          <div className="setting-row__label">Koble til en enhet</div>
          <div className="setting-row__hint">Logg inn en TV, telefon eller nettleser med koden den viser – uten å skrive passord der.</div>
        </div>
        <div className="setting-row__control">
          <Link to="/link" className="btn btn--secondary btn--sm" data-nav>
            <Icon name="link" size={16} /> Skriv inn kode
          </Link>
        </div>
      </div>
    </div>
  );
}

function PasskeysSection() {
  const notify = useToast();
  const { data, error, reload, setData } = useAsync(() => pwless.passkeys(), []);
  const [name, setName] = useState('');
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState(false);
  const [addError, setAddError] = useState<string | null>(null);
  const supported = (() => {
    try {
      return browserSupportsWebAuthn() && window.isSecureContext;
    } catch {
      return false;
    }
  })();

  const add = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setAddError(null);
    try {
      const options = await pwless.passkeyRegisterOptions();
      const response = await startRegistration({ optionsJSON: options });
      const pk = await pwless.passkeyRegisterVerify(response, name.trim());
      setData((xs) => [...(xs ?? []), pk]);
      setName('');
      setAdding(false);
      notify(`Passkey «${pk.name}» er lagt til`, 'success');
    } catch (err) {
      setAddError(passkeyError(err));
    } finally {
      setBusy(false);
    }
  };

  const remove = async (pk: Passkey) => {
    if (!window.confirm(`Slette passkeyen «${pk.name}»? Du kan ikke lenger logge inn med den.`)) return;
    try {
      await pwless.deletePasskey(pk.id);
      setData((xs) => (xs ?? []).filter((x) => x.id !== pk.id));
      notify('Passkey slettet', 'success');
    } catch (err) {
      notify(errorMessage(err), 'error');
    }
  };

  return (
    <div className="group glass-card pwless-list">
      <div className="settings-section__head">
        <h3 className="group__title">Passkeys</h3>
        {supported && !adding && (
          <button type="button" className="btn btn--secondary btn--sm" onClick={() => setAdding(true)} data-nav>
            <Icon name="plus" size={16} /> Legg til passkey
          </button>
        )}
      </div>
      <p className="field__hint pwless-hint">
        Logg inn med Face ID, Touch ID, Windows Hello eller en sikkerhetsnøkkel – uten passord.
        {!supported && ' Passkeys krever HTTPS (eller localhost) og en nettleser som støtter dem.'}
      </p>
      {error && <ErrorState error={error} onRetry={reload} />}
      {!data && !error && <Spinner size={20} />}
      {data?.length === 0 && !adding && <p className="list__sub">Ingen passkeys ennå.</p>}
      {data?.map((pk) => (
        <div key={pk.id} className="list__row">
          <div className="list__icon">
            <KeyIcon />
          </div>
          <div className="list__main">
            <div className="list__title">
              {pk.name} {pk.backedUp && <span className="pill">Synkronisert</span>}
            </div>
            <div className="list__sub">
              {pk.provider ? `${pk.provider} · ` : ''}lagt til {formatRelative(pk.createdAt) ?? 'nylig'}
              {pk.lastUsedAt ? ` · sist brukt ${formatRelative(pk.lastUsedAt)}` : ' · aldri brukt'}
            </div>
          </div>
          <div className="list__actions">
            <button type="button" className="icon-btn icon-btn--danger" onClick={() => remove(pk)} aria-label={`Slett ${pk.name}`} data-nav>
              <Icon name="trash" size={18} />
            </button>
          </div>
        </div>
      ))}
      {adding && (
        <form className="form" onSubmit={add}>
          <label className="field">
            <span className="field__label">Navn på passkeyen</span>
            <input className="input" value={name} onChange={(e) => setName(e.target.value)} placeholder="F.eks. iPhone eller Jobb-PC" maxLength={60} autoFocus />
            <span className="field__hint">La stå tomt for å bruke navnet fra passordbehandleren.</span>
          </label>
          {addError && <p className="form__error">{addError}</p>}
          <div className="pwless-row-actions">
            <button className="btn btn--primary btn--sm" disabled={busy} data-nav>
              {busy ? <Spinner size={16} /> : 'Opprett passkey'}
            </button>
            <button type="button" className="btn btn--secondary btn--sm" onClick={() => setAdding(false)} disabled={busy} data-nav>
              Avbryt
            </button>
          </div>
        </form>
      )}
    </div>
  );
}

function SkjoldIdAccountSection() {
  const { system } = useAuth();
  const notify = useToast();
  const [params, setParams] = useSearchParams();
  const { data, error, reload } = useAsync(() => pwless.skjoldLink(), []);
  const [busy, setBusy] = useState(false);
  const enabled = !!system?.auth?.skjoldId?.enabled;

  // Back from the Skjold-ID round-trip: ?linked=1 or ?error=…
  useEffect(() => {
    const linked = params.get('linked');
    const err = params.get('error');
    if (!linked && !err) return;
    if (linked) notify('Skjold-kontoen er koblet til', 'success');
    if (err) notify(err, 'error');
    const next = new URLSearchParams(params);
    next.delete('linked');
    next.delete('error');
    setParams(next, { replace: true });
    reload();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!enabled && !data?.linked) return null;

  const link = async () => {
    setBusy(true);
    try {
      const { url } = await pwless.skjoldLinkUrl('/settings?tab=account');
      window.location.href = url;
    } catch (e) {
      notify(errorMessage(e), 'error');
      setBusy(false);
    }
  };
  const unlink = async () => {
    if (!window.confirm('Koble fra Skjold-kontoen? Du kan fortsatt logge inn med passord og passkeys.')) return;
    setBusy(true);
    try {
      await pwless.skjoldUnlink();
      reload();
      notify('Skjold-kontoen er koblet fra', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="group glass-card">
      <h3 className="group__title">Skjold-konto</h3>
      {error && <ErrorState error={error} onRetry={reload} />}
      <div className="setting-row">
        <div className="setting-row__text">
          <div className="setting-row__label">
            {data?.linked && data.picture && <img src={data.picture} alt="" width={22} height={22} className="pwless-avatar" referrerPolicy="no-referrer" />}
            {system?.auth?.skjoldId?.label || 'Logg inn med Skjold'}
          </div>
          <div className="setting-row__hint">
            {data?.linked
              ? `Koblet til ${data.name || data.email || data.sub}${data.email && data.name ? ` (${data.email})` : ''} · ${formatRelative(data.createdAt) ?? ''}`
              : 'Koble Skjold-kontoen din til denne brukeren for å logge inn med ett trykk.'}
          </div>
        </div>
        <div className="setting-row__control">
          {data?.linked ? (
            <button type="button" className="btn btn--secondary btn--sm" onClick={unlink} disabled={busy} data-nav>
              Koble fra
            </button>
          ) : (
            <button type="button" className="btn btn--primary btn--sm" onClick={link} disabled={busy || !enabled} data-nav>
              {busy ? <Spinner size={16} /> : 'Koble til'}
            </button>
          )}
        </div>
      </div>
    </div>
  );
}

// ───────────────────────────── Server (admin)

const SKJOLD_KEYS: (keyof SkjoldIdSettings)[] = ['skjoldIdIssuer', 'skjoldIdClientId', 'skjoldIdClientSecret', 'skjoldIdAutoCreateUsers', 'skjoldIdLabel', 'skjoldIdScopes'];

/** Rendered inside the Server panel's <form>: uses type="button" everywhere and saves its own fields. */
export function SkjoldIdServerSettings({ embedded }: { embedded?: boolean } = {}) {
  const notify = useToast();
  const settings = useAsync(() => api.settings() as Promise<ServerSettings & Partial<SkjoldIdSettings> & { skjoldIdHasSecret?: boolean }>, []);
  const config = useAsync(() => pwless.skjoldConfig(), []);
  const [form, setForm] = useState<SkjoldIdSettings | null>(null);
  const [dirty, setDirty] = useState<Set<keyof SkjoldIdSettings>>(new Set());
  const [busy, setBusy] = useState<null | 'save' | 'test'>(null);

  useEffect(() => {
    const d = settings.data;
    if (!d) return;
    setForm({
      skjoldIdIssuer: d.skjoldIdIssuer ?? '',
      skjoldIdClientId: d.skjoldIdClientId ?? '',
      skjoldIdClientSecret: '', // never returned – only skjoldIdHasSecret
      skjoldIdAutoCreateUsers: !!d.skjoldIdAutoCreateUsers,
      skjoldIdLabel: d.skjoldIdLabel ?? 'Logg inn med Skjold',
      skjoldIdScopes: d.skjoldIdScopes ?? 'openid profile email',
    });
    setDirty(new Set());
  }, [settings.data]);

  if (settings.error) return <ErrorState error={settings.error} onRetry={settings.reload} />;
  if (!form) return null;

  const set = <K extends keyof SkjoldIdSettings>(k: K, v: SkjoldIdSettings[K]) => {
    setForm({ ...form, [k]: v });
    setDirty((d) => new Set(d).add(k));
  };
  const redirectUri = config.data?.redirectUri ?? `${window.location.origin}/api/auth/skjold/callback`;

  const save = async () => {
    const patch: Record<string, unknown> = {};
    dirty.forEach((k) => (patch[k] = form[k]));
    setBusy('save');
    try {
      await api.patchSettings(patch as Partial<ServerSettings>);
      setDirty(new Set());
      settings.reload();
      config.reload();
      notify('Skjold-ID-innstillinger lagret – last siden på nytt for å se knappen på innloggingen', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };
  const test = async () => {
    setBusy('test');
    try {
      const r = await pwless.skjoldTest();
      notify(`Kontakt med ${r.issuer} – oppdagelse og nøkler OK (${r.keys.join(', ')})`, 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(redirectUri);
      notify('Adressen er kopiert', 'success');
    } catch {
      notify('Kunne ikke kopiere – merk og kopier manuelt', 'error');
    }
  };
  const noEnter = (e: React.KeyboardEvent) => e.key === 'Enter' && e.preventDefault();
  const text = (k: 'skjoldIdIssuer' | 'skjoldIdClientId' | 'skjoldIdClientSecret' | 'skjoldIdLabel' | 'skjoldIdScopes', label: string, opts: { hint?: string; placeholder?: string; secret?: boolean } = {}) => (
    <label className="field">
      <span className="field__label">{label}</span>
      <input
        className={`input ${opts.secret ? 'mono' : ''}`}
        type={opts.secret ? 'password' : 'text'}
        value={form[k]}
        placeholder={opts.placeholder}
        onChange={(e) => set(k, e.target.value)}
        onFocus={(e) => opts.secret && !dirty.has(k) && e.currentTarget.select()}
        onKeyDown={noEnter}
        autoComplete="off"
        spellCheck={false}
      />
      {opts.hint && <span className="field__hint">{opts.hint}</span>}
    </label>
  );

  return (
    <div className={embedded ? 'form' : 'group glass-card form'}>
      <div className="settings-section__head">
        <h3 className="group__title">Logg inn med Skjold (Skjold-ID)</h3>
        <span className={`pill ${config.data?.enabled ? 'pill--accent' : ''}`}>{config.data?.enabled ? 'Aktiv' : 'Ikke satt opp'}</span>
      </div>
      <p className="field__hint">
        Fylles ut automatisk når serveren er koblet til Skjold Cloud. Manuelt: lar brukere logge inn med Skjold-kontoen sin (Skjold-hjem) via
        OpenID Connect med PKCE. Opprett en klient på{' '}
        <a href="https://hjem.skjold-lab.com/konto" target="_blank" rel="noreferrer">
          hjem.skjold-lab.com/konto
        </a>{' '}
        → «Tilkoblede apper» → «Dine apper», registrer omdirigerings-URI-en under og lim inn klient-ID og hemmelighet her. Knappen vises på
        innloggingen først når begge er lagret.
      </p>
      {text('skjoldIdIssuer', 'Utsteder (issuer)', { placeholder: config.data?.defaultIssuer ?? 'https://hjem.skjold-lab.com', hint: 'Standard er Skjold-hjem. Endre bare hvis du bruker en annen OIDC-utsteder.' })}
      <div className="form__row">
        {text('skjoldIdClientId', 'Klient-ID', { placeholder: 'skjold_…' })}
        {text('skjoldIdClientSecret', 'Klienthemmelighet', {
          secret: true,
          placeholder: settings.data?.skjoldIdHasSecret ? 'Lagret – skriv inn for å bytte' : 'skh_…',
          hint: settings.data?.skjoldIdHasSecret ? 'En hemmelighet er lagret. Den vises aldri igjen.' : 'Påkrevd. Vises bare én gang i Skjold-hjem.',
        })}
      </div>
      <label className="field">
        <span className="field__label">Omdirigerings-URI (registreres hos Skjold-ID)</span>
        <div className="pwless-callback">
          <input className="input mono" value={redirectUri} readOnly onFocus={(e) => e.currentTarget.select()} aria-label="Omdirigerings-URI" />
          <button type="button" className="btn btn--secondary btn--sm" onClick={copy} data-nav>
            <Icon name="copy" size={16} /> Kopier
          </button>
        </div>
        <span className="field__hint">Bruker «Ekstern adresse» når den er satt. Registrer nøyaktig denne adressen som redirect URI for klienten.</span>
        {config.data && !config.data.redirectUriAllowed && (
          <span className="form__error">
            Skjold-hjem godtar bare https, eller http til en lokal adresse. Sett «Ekstern adresse» til en https-adresse (f.eks. Cloudflare
            Tunnel).
          </span>
        )}
      </label>
      <div className="form__row">
        {text('skjoldIdLabel', 'Knappetekst', { placeholder: 'Logg inn med Skjold' })}
        {text('skjoldIdScopes', 'Omfang (scopes)', { placeholder: 'openid profile email' })}
      </div>
      <div className="setting-row">
        <div className="setting-row__text">
          <div className="setting-row__label">Opprett brukere automatisk</div>
          <div className="setting-row__hint">Ukjente Skjold-kontoer får en ny (vanlig) bruker. Av: brukeren må først koble kontoen under Konto.</div>
        </div>
        <Switch checked={form.skjoldIdAutoCreateUsers} onChange={(v) => set('skjoldIdAutoCreateUsers', v)} label="Opprett brukere automatisk" />
      </div>
      <div className="pwless-row-actions">
        <button type="button" className="btn btn--primary btn--sm" onClick={save} disabled={!!busy || !SKJOLD_KEYS.some((k) => dirty.has(k))} data-nav>
          {busy === 'save' ? <Spinner size={16} /> : 'Lagre Skjold-ID'}
        </button>
        <button type="button" className="btn btn--secondary btn--sm" onClick={test} disabled={!!busy || !config.data?.enabled || dirty.size > 0} data-nav>
          {busy === 'test' ? <Spinner size={16} /> : 'Test tilkobling'}
        </button>
      </div>
    </div>
  );
}
