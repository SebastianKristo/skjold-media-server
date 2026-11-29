// Setup, sign-in (password / passkey / Skjold-ID / code), the browser flow for apps and the OIDC return page.
// Visual template shared with the apps – see components/Onboarding.tsx and CLAUDE.md rule 3.
import { browserSupportsWebAuthn, startAuthentication } from '@simplewebauthn/browser';
import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { ApiError, getToken } from '../api/client';
import { api } from '../api/endpoints';
import { browserDeviceName, isAllowedRedirect, passkeyError, pwless, withParams, type DeviceStart } from '../api/passwordless';
import type { AuthResponse } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import {
  AdvancedToggle,
  BackButton,
  BrandMark,
  BrandWordmark,
  ErrorRow,
  FieldBox,
  FieldRow,
  OnbIcon,
  OnboardingScaffold,
  OnboardingTitle,
  OrDivider,
  PasswordRow,
  PrimaryButton,
  SecondaryButton,
  ServerChip,
  StatusRow,
} from '../components/Onboarding';
import { errorMessage, useDocumentTitle } from '../utils/hooks';
import { authFromStatus, cloud } from '../api/cloud';
import { CloudPairPanel } from '../components/CloudPairPanel';

const FORGOT = 'Glemt passordet? Spør administratoren av serveren.';

function canUsePasskeys(): boolean {
  try {
    return browserSupportsWebAuthn() && window.isSecureContext;
  } catch {
    return false;
  }
}

function countdown(ms: number) {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

// ───────────────────────────── Sign in

type View = 'main' | 'password' | 'code';

interface LoginProps {
  /** Browser flow for apps: after sign-in, redirect to `redirect?code=<one-time>` instead of signing in here. */
  appRedirect?: string;
  appDeviceName?: string | null;
  initialError?: string | null;
  onBack?: () => void;
}

export function LoginPage({ appRedirect, appDeviceName, initialError, onBack }: LoginProps) {
  const { completeAuth, system } = useAuth();
  const location = useLocation();
  const passkeys = canUsePasskeys() && system?.auth?.passkeys !== false;
  const skjold = system?.auth?.skjoldId?.enabled ? system.auth.skjoldId : null;
  const deviceLogin = !appRedirect && system?.auth?.deviceLogin !== false;
  const home: View = passkeys ? 'main' : 'password';
  const [view, setView] = useState<View>(home);
  const [username, setUsername] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState<null | 'password' | 'passkey' | 'skjold'>(null);
  const [error, setError] = useState<string | null>(initialError ?? (location.state as { authError?: string } | null)?.authError ?? null);
  const [redirecting, setRedirecting] = useState<string | null>(null);
  useDocumentTitle(appRedirect ? 'Logg inn i appen' : 'Logg inn');

  const finished = useCallback(
    async (res: AuthResponse) => {
      if (!appRedirect) return completeAuth(res);
      // App flow: hand the app a one-time code and drop the temporary browser session.
      const { code } = await pwless.newExchangeCode(res.token);
      void pwless.revoke(res.token);
      const url = withParams(appRedirect, { code });
      setRedirecting(url);
      window.location.href = url;
    },
    [appRedirect, completeAuth],
  );

  const go = (v: View) => {
    setError(null);
    setView(v);
  };

  const submitPassword = async (e: FormEvent) => {
    e.preventDefault();
    if (!username.trim() || !password) return setError(!username.trim() ? 'Skriv inn brukernavnet ditt.' : 'Skriv inn passordet ditt.');
    setBusy('password');
    setError(null);
    try {
      await finished(await api.login({ username: username.trim(), password, deviceName: browserDeviceName(), deviceType: 'web' }));
    } catch (err) {
      setError(err instanceof ApiError && (err.status === 401 || err.status === 403) ? 'Feil brukernavn eller passord.' : errorMessage(err));
    } finally {
      setBusy(null);
    }
  };

  const signInWithPasskey = async () => {
    setBusy('passkey');
    setError(null);
    try {
      const { challengeId, options } = await pwless.passkeyLoginOptions(view === 'password' && username.trim() ? username.trim() : undefined);
      const response = await startAuthentication({ optionsJSON: options });
      await finished(await pwless.passkeyLoginVerify(challengeId, response, browserDeviceName(), 'web'));
    } catch (err) {
      setError(passkeyError(err));
    } finally {
      setBusy(null);
    }
  };

  const signInWithSkjold = async () => {
    setBusy('skjold');
    setError(null);
    try {
      const here = `${location.pathname}${location.search}`;
      const next = here.startsWith('/auth/') ? '/' : here;
      const { url } = await pwless.skjoldStart(appRedirect ?? `/auth/callback?next=${encodeURIComponent(next)}`);
      window.location.href = url;
    } catch (err) {
      setError(errorMessage(err));
      setBusy(null);
    }
  };

  const top = (
    <>
      {view !== home ? (
        <BackButton onClick={() => go(home)} />
      ) : onBack ? (
        <BackButton onClick={onBack} label="Avbryt" />
      ) : (
        <BrandMark height={30} />
      )}
      <ServerChip name={system?.name || 'Skjold'} address={window.location.host} />
    </>
  );

  if (redirecting) {
    return (
      <OnboardingScaffold warm top={top}>
        <OnboardingTitle title={'Går tilbake\ntil appen'} subtitle="Du er logget inn. Appen åpnes nå." />
        <StatusRow text="Åpner appen …" />
        <a className="onb-primary" href={redirecting}>
          Åpne appen
        </a>
      </OnboardingScaffold>
    );
  }

  if (view === 'code') {
    return (
      <OnboardingScaffold warm top={top}>
        <DeviceCodePanel onApproved={(res) => void finished(res)} onUsePassword={() => go('password')} />
      </OnboardingScaffold>
    );
  }

  const subtitle = appRedirect
    ? `Logg inn på ${system?.name || 'Skjold'} for å fortsette${appDeviceName ? ` på ${appDeviceName}` : ' i appen'}.`
    : view === 'main'
      ? `Velg hvordan du vil logge inn på ${system?.name || 'Skjold'}.`
      : 'Logg inn med en eksisterende konto.';

  const alternatives = (
    <div className="onb-stack">
      {passkeys && view === 'password' && (
        <SecondaryButton icon={<OnbIcon name="key" />} loading={busy === 'passkey'} onClick={signInWithPasskey}>
          Logg inn med passkey
        </SecondaryButton>
      )}
      {skjold && (
        <SecondaryButton icon={<BrandMark height={13} />} loading={busy === 'skjold'} onClick={signInWithSkjold}>
          {skjold.label || 'Logg inn med Skjold'}
        </SecondaryButton>
      )}
      {deviceLogin && (
        <SecondaryButton icon={<OnbIcon name="qr" />} onClick={() => go('code')}>
          Logg inn med kode
        </SecondaryButton>
      )}
      {view === 'main' && (
        <SecondaryButton icon={<OnbIcon name="lock" />} onClick={() => go('password')}>
          Logg inn med passord
        </SecondaryButton>
      )}
    </div>
  );

  return (
    <OnboardingScaffold warm top={top}>
      <OnboardingTitle title="Logg inn" subtitle={subtitle} />
      {view === 'main' ? (
        <>
          <PrimaryButton icon={<OnbIcon name="key" size={21} />} loading={busy === 'passkey'} onClick={signInWithPasskey}>
            Logg inn med passkey
          </PrimaryButton>
          {error && <ErrorRow message={error} />}
          <OrDivider />
          {alternatives}
        </>
      ) : (
        <>
          <form className="onb-stack" onSubmit={submitPassword} noValidate style={{ gap: 18 }}>
            <FieldBox error={!!error}>
              <FieldRow
                icon="person"
                label="Brukernavn"
                autoComplete="username webauthn"
                autoCapitalize="off"
                autoCorrect="off"
                spellCheck={false}
                autoFocus
                value={username}
                onChange={(e) => {
                  setUsername(e.target.value);
                  setError(null);
                }}
              />
              <PasswordRow
                label="Passord"
                autoComplete="current-password"
                value={password}
                onChange={(e) => {
                  setPassword(e.target.value);
                  setError(null);
                }}
              />
            </FieldBox>
            {error && <ErrorRow message={error} />}
            <PrimaryButton type="submit" loading={busy === 'password'}>
              Logg inn
            </PrimaryButton>
          </form>
          {(passkeys || skjold || deviceLogin) && (
            <>
              <OrDivider />
              {alternatives}
            </>
          )}
        </>
      )}
      <p className="onb__hint">{FORGOT}</p>
      {system && <p className="onb__version">Skjold Media {system.version}</p>}
    </OnboardingScaffold>
  );
}

// ───────────────────────────── Code / QR panel (this device is the new one)

type Stage = 'starting' | 'waiting' | 'approving' | 'expired' | 'denied' | 'failed';

function DeviceCodePanel({ onApproved, onUsePassword }: { onApproved: (res: AuthResponse) => void; onUsePassword: () => void }) {
  const [stage, setStage] = useState<Stage>('starting');
  const [start, setStart] = useState<DeviceStart | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [nowMs, setNowMs] = useState(Date.now());
  const [attempt, setAttempt] = useState(0);
  const approvedRef = useRef(onApproved);
  approvedRef.current = onApproved;

  useEffect(() => {
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    setStage('starting');
    setStart(null);
    setFailure(null);
    (async () => {
      let s: DeviceStart;
      try {
        s = await pwless.deviceStart(browserDeviceName(), 'web');
      } catch (e) {
        if (!cancelled) {
          setFailure(errorMessage(e));
          setStage('failed');
        }
        return;
      }
      if (cancelled) return;
      setStart(s);
      setStage('waiting');
      const poll = async () => {
        if (cancelled) return;
        try {
          const r = await pwless.devicePoll(s.pollToken);
          if (cancelled) return;
          if (r.status === 'approved') {
            setStage('approving');
            approvedRef.current({ token: r.token, user: r.user });
            return;
          }
          if (r.status === 'denied' || r.status === 'expired') return setStage(r.status);
        } catch {
          /* network blip – keep polling */
        }
        if (Date.parse(s.expiresAt) <= Date.now()) return setStage('expired');
        timer = setTimeout(poll, Math.max(1, s.interval) * 1000);
      };
      timer = setTimeout(poll, s.interval * 1000);
    })();
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
  }, [attempt]);

  useEffect(() => {
    if (stage !== 'waiting') return;
    const t = setInterval(() => setNowMs(Date.now()), 1000);
    return () => clearInterval(t);
  }, [stage]);

  const linkAddress = start ? start.qrUrl.replace(/^https?:\/\//, '').replace(/\?.*$/, '') : `${window.location.host}/link`;
  const dim = stage === 'expired' || stage === 'denied' || stage === 'failed';
  const errorText = stage === 'expired' ? 'Koden er utløpt. Lag en ny kode.' : stage === 'denied' ? 'Innloggingen ble avvist på den andre enheten.' : stage === 'failed' ? failure : null;

  return (
    <>
      <OnboardingTitle title={'Logg inn\nmed kode'} subtitle={`Åpne ${linkAddress} på en innlogget enhet, eller skann koden.`} />
      <div className="onb-code">
        <div className={`onb-qr ${dim || !start ? 'onb-qr--dim' : ''}`}>
          {start ? <img src={pwless.deviceQrUrl(start.code)} alt="QR-kode for innlogging" width={128} height={128} /> : <span className="onb-spinner" style={{ color: '#000' }} />}
        </div>
        <div>
          <div className="onb-code__label">Koden din</div>
          <div className={`onb-code__value ${dim ? 'is-dim' : ''}`} aria-label={start ? `Kode ${start.displayCode.split('').join(' ')}` : 'Henter kode'} aria-live="polite">
            {start?.displayCode ?? '–––-–––'}
          </div>
          {stage === 'waiting' && start && <div className="onb-code__timer">Utløper om {countdown(Date.parse(start.expiresAt) - nowMs)}</div>}
        </div>
      </div>
      {stage === 'starting' && <StatusRow text="Henter kode …" />}
      {stage === 'waiting' && <StatusRow text="Venter på godkjenning …" />}
      {stage === 'approving' && <StatusRow text="Godkjent – logger inn …" />}
      {errorText && <ErrorRow message={errorText} />}
      {dim && <PrimaryButton onClick={() => setAttempt((a) => a + 1)}>Lag ny kode</PrimaryButton>}
      <SecondaryButton icon={<OnbIcon name="lock" />} onClick={onUsePassword}>
        Logg inn med passord
      </SecondaryButton>
    </>
  );
}

// ───────────────────────────── Browser flow for apps: /auth/app?redirect=skjold://auth&deviceName=…

export function AppAuthPage() {
  const { status, user, system } = useAuth();
  const params = new URLSearchParams(useLocation().search);
  const redirect = params.get('redirect') || 'skjold://auth';
  const deviceName = params.get('deviceName');
  const [other, setOther] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [redirecting, setRedirecting] = useState<string | null>(null);
  useDocumentTitle('Logg inn i appen');
  const cancel = () => {
    window.location.href = withParams(redirect, { error: 'cancelled' });
  };
  const top = (
    <>
      <BackButton onClick={cancel} label="Avbryt" />
      <ServerChip name={system?.name || 'Skjold'} address={window.location.host} />
    </>
  );

  if (!isAllowedRedirect(redirect)) {
    return (
      <OnboardingScaffold warm top={<BrandWordmark height={22} />}>
        <OnboardingTitle title={'Kan ikke\nfortsette'} subtitle="Appen ba om å bli sendt tilbake til en adresse som ikke er tillatt." />
        <ErrorRow message="Bare skjold:// og adresser på denne serveren er tillatt." />
      </OnboardingScaffold>
    );
  }

  if (status === 'setup') {
    return (
      <OnboardingScaffold warm top={top}>
        <OnboardingTitle title={'Serveren er\nikke klar'} subtitle="Serveren er ikke satt opp ennå. Fullfør oppsettet i appen eller i nettleseren først." />
      </OnboardingScaffold>
    );
  }

  if (status === 'ready' && user && !other) {
    const proceed = async () => {
      setBusy(true);
      setError(null);
      try {
        const { code } = await pwless.newExchangeCode(getToken()!);
        const url = withParams(redirect, { code });
        setRedirecting(url);
        window.location.href = url;
      } catch (e) {
        setError(errorMessage(e));
        setBusy(false);
      }
    };
    return (
      <OnboardingScaffold warm top={top}>
        <OnboardingTitle
          title={redirecting ? 'Går tilbake\ntil appen' : 'Fortsett\ni appen'}
          subtitle={
            <>
              Du er logget inn som <strong style={{ color: '#fff' }}>{user.username}</strong> i denne nettleseren
              {deviceName ? `. Logg inn på ${deviceName} med samme konto?` : '.'}
            </>
          }
        />
        {error && <ErrorRow message={error} />}
        {redirecting ? (
          <a className="onb-primary" href={redirecting}>
            Åpne appen
          </a>
        ) : (
          <>
            <PrimaryButton loading={busy} onClick={proceed} autoFocus>
              Fortsett som {user.username}
            </PrimaryButton>
            <SecondaryButton icon={<OnbIcon name="person" />} onClick={() => setOther(true)}>
              Bruk en annen konto
            </SecondaryButton>
          </>
        )}
      </OnboardingScaffold>
    );
  }

  return <LoginPage appRedirect={redirect} appDeviceName={deviceName} onBack={other ? () => setOther(false) : cancel} />;
}

// ───────────────────────────── Return from «Logg inn med Skjold»: /auth/callback?code=…&next=/

export function AuthCallbackPage() {
  const { completeAuth } = useAuth();
  const navigate = useNavigate();
  const { search } = useLocation();
  const started = useRef(false);

  useEffect(() => {
    if (started.current) return;
    started.current = true;
    const p = new URLSearchParams(search);
    const nextParam = p.get('next');
    const next = nextParam && isAllowedRedirect(nextParam) && nextParam.startsWith('/') ? nextParam : '/';
    const code = p.get('code');
    const fail = (msg: string) => navigate(next, { replace: true, state: { authError: msg } });
    if (!code) return void fail(p.get('error') || 'Innloggingen ble avbrutt');
    pwless
      .exchange(code, browserDeviceName(), 'web')
      .then((res) => {
        completeAuth(res);
        navigate(next, { replace: true });
      })
      .catch((e) => fail(errorMessage(e)));
  }, [search, completeAuth, navigate]);

  return (
    <OnboardingScaffold warm top={<BrandWordmark height={22} />}>
      <OnboardingTitle title={'Logger inn …'} />
      <StatusRow text="Fullfører innloggingen med Skjold …" />
    </OnboardingScaffold>
  );
}

// ───────────────────────────── First-run setup

export function SetupPage() {
  const { completeAuth } = useAuth();
  const [mode, setMode] = useState<'choose' | 'cloud' | 'manual'>('choose');
  const [form, setForm] = useState({ serverName: '', username: '', password: '', confirm: '', tmdbApiKey: '' });
  const [advanced, setAdvanced] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  useDocumentTitle('Kom i gang');
  const set = (k: keyof typeof form) => (e: React.ChangeEvent<HTMLInputElement>) => {
    setForm({ ...form, [k]: e.target.value });
    setError(null);
  };

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!form.username.trim()) return setError('Velg et brukernavn.');
    if (form.password.length < 6) return setError('Passordet må ha minst 6 tegn.');
    if (form.password !== form.confirm) return setError('Passordene er ikke like.');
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

  if (mode === 'choose') {
    return (
      <OnboardingScaffold top={<BrandWordmark height={26} />}>
        <OnboardingTitle title={'Kom i gang'} subtitle="Serveren er ny. Koble den til Skjold-kontoen din, så fylles resten inn automatisk." />
        <div className="onb-stack" style={{ gap: 18 }}>
          <FieldBox>
            <FieldRow icon="server" label="Servernavn" placeholder="Servernavn (valgfritt)" value={form.serverName} onChange={set('serverName')} autoFocus />
          </FieldBox>
          <PrimaryButton icon={<BrandMark height={15} />} onClick={() => setMode('cloud')}>
            Sett opp med Skjold
          </PrimaryButton>
          <OrDivider />
          <SecondaryButton icon={<OnbIcon name="person" />} onClick={() => setMode('manual')}>
            Sett opp manuelt
          </SecondaryButton>
        </div>
        <p className="onb__hint">Med Skjold blir du administrator med Skjold-kontoen din, og «Logg inn med Skjold» settes opp av seg selv.</p>
      </OnboardingScaffold>
    );
  }

  if (mode === 'cloud') {
    return (
      <OnboardingScaffold top={<BackButton onClick={() => setMode('choose')} />}>
        <OnboardingTitle title={'Sett opp\nmed Skjold'} subtitle="Godkjenn serveren med Skjold-kontoen din. Den blir administrator her." />
        {error && <ErrorRow message={error} />}
        <CloudPairPanel
          variant="onboarding"
          start={() => cloud.setupStart(form.serverName.trim() || undefined)}
          poll={cloud.setupStatus}
          cancel={cloud.setupCancel}
          onApproved={(st) => {
            const res = authFromStatus(st);
            if (res) completeAuth(res);
            else setError('Serveren er koblet til, men innloggingen kom ikke fram. Last siden på nytt og logg inn med Skjold.');
          }}
        />
        <SecondaryButton icon={<OnbIcon name="person" />} onClick={() => setMode('manual')}>
          Sett opp manuelt
        </SecondaryButton>
      </OnboardingScaffold>
    );
  }

  return (
    <OnboardingScaffold top={<BackButton onClick={() => setMode('choose')} />}>
      <OnboardingTitle title={'Opprett\nadministrator'} subtitle="Serveren er ny. Den første kontoen blir administrator." />
      <form className="onb-stack" onSubmit={submit} noValidate style={{ gap: 18 }}>
        <FieldBox error={!!error}>
          <FieldRow icon="server" label="Servernavn" placeholder="Servernavn (valgfritt)" value={form.serverName} onChange={set('serverName')} />
          <FieldRow icon="person" label="Brukernavn" autoComplete="username" autoCapitalize="off" autoCorrect="off" spellCheck={false} value={form.username} onChange={set('username')} autoFocus />
          <PasswordRow label="Passord" autoComplete="new-password" value={form.password} onChange={set('password')} />
          <PasswordRow label="Gjenta passord" autoComplete="new-password" value={form.confirm} onChange={set('confirm')} />
        </FieldBox>
        {error && <ErrorRow message={error} />}
        <AdvancedToggle open={advanced} onToggle={() => setAdvanced((a) => !a)} />
        {advanced && (
          <FieldBox>
            <FieldRow icon="film" label="TMDB API-nøkkel" placeholder="TMDB API-nøkkel (valgfritt)" autoComplete="off" spellCheck={false} value={form.tmdbApiKey} onChange={set('tmdbApiKey')} />
          </FieldBox>
        )}
        <PrimaryButton type="submit" loading={busy}>
          Opprett konto
        </PrimaryButton>
      </form>
      <p className="onb__hint">Du kan legge til flere brukere og metadata-nøkler senere under Innstillinger.</p>
    </OnboardingScaffold>
  );
}

export function UnreachablePage() {
  const { error, retry } = useAuth();
  return (
    <OnboardingScaffold top={<BrandWordmark height={26} />}>
      <OnboardingTitle title={'Finner ikke\nserveren'} subtitle="Skjold svarer ikke akkurat nå. Sjekk at serveren kjører." />
      {error && <ErrorRow message={error} />}
      <PrimaryButton onClick={retry} autoFocus>
        Prøv igjen
      </PrimaryButton>
    </OnboardingScaffold>
  );
}
