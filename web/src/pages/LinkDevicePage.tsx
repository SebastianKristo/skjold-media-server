// «Koble til en enhet»: approve a sign-in code shown on a TV / new phone / another browser (/link?code=K7Q4MX).
import { useEffect, useRef, useState, type FormEvent } from 'react';
import { useSearchParams } from 'react-router-dom';
import { pwless, type DeviceInfo } from '../api/passwordless';
import { useAuth } from '../auth/AuthContext';
import { Spinner } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { formatRelative } from '../utils/format';
import { errorMessage, useDocumentTitle } from '../utils/hooks';
import '../styles/linkdevice.css';

const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/** Keep only valid code characters, max 6. */
function clean(v: string) {
  return [...v.toUpperCase()].filter((c) => ALPHABET.includes(c)).join('').slice(0, 6);
}
const pretty = (c: string) => (c.length > 3 ? `${c.slice(0, 3)}-${c.slice(3)}` : c);

const TYPE_LABEL: Record<string, string> = {
  web: 'Nettleser',
  ios: 'iPhone / iPad',
  ipados: 'iPad',
  tvos: 'Apple TV',
  macos: 'Mac',
  android: 'Android',
  androidtv: 'Android TV',
};

function DeviceGlyph({ type }: { type: string | null }) {
  const t = type ?? '';
  if (/tv/i.test(t)) return <Icon name="tv" size={28} />;
  return (
    <svg width={28} height={28} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.7} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d={/ios|android/i.test(t) ? 'M7.5 2.5h9a1 1 0 0 1 1 1v17a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1v-17a1 1 0 0 1 1-1zM11 18.5h2' : 'M5 5h14v10H5zM2.5 19h19'} />
    </svg>
  );
}

type Result = { kind: 'approved' | 'denied'; device: DeviceInfo };

export function LinkDevicePage() {
  const { user } = useAuth();
  const [params, setParams] = useSearchParams();
  const [code, setCode] = useState(() => clean(params.get('code') ?? ''));
  const [device, setDevice] = useState<DeviceInfo | null>(null);
  const [busy, setBusy] = useState<null | 'lookup' | 'approve' | 'deny'>(null);
  const [error, setError] = useState<string | null>(null);
  const [result, setResult] = useState<Result | null>(null);
  const [nowMs, setNowMs] = useState(Date.now());
  const inputRef = useRef<HTMLInputElement>(null);
  useDocumentTitle('Koble til en enhet');

  const lookup = async (c: string) => {
    setBusy('lookup');
    setError(null);
    try {
      const d = await pwless.deviceLookup(c);
      if (d.status !== 'pending') throw new Error(d.status === 'approved' ? 'Enheten er allerede godkjent.' : 'Koden er avvist.');
      setDevice(d);
    } catch (e) {
      setDevice(null);
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  };

  // Prefilled via QR (/link?code=…): look it up right away.
  useEffect(() => {
    if (code.length === 6) void lookup(code);
    else inputRef.current?.focus();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (!device) return;
    const t = setInterval(() => setNowMs(Date.now()), 1000);
    return () => clearInterval(t);
  }, [device]);

  const expired = device ? Date.parse(device.expiresAt) <= nowMs : false;

  const submit = (e: FormEvent) => {
    e.preventDefault();
    if (code.length !== 6) return setError('Koden har 6 tegn, f.eks. K7Q-4MX.');
    setParams({ code }, { replace: true });
    void lookup(code);
  };

  const decide = async (kind: 'approve' | 'deny') => {
    if (!device) return;
    setBusy(kind);
    setError(null);
    try {
      if (kind === 'approve') await pwless.deviceApprove(device.code);
      else await pwless.deviceDeny(device.code);
      setResult({ kind: kind === 'approve' ? 'approved' : 'denied', device });
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  };

  const reset = () => {
    setResult(null);
    setDevice(null);
    setCode('');
    setError(null);
    setParams({}, { replace: true });
    setTimeout(() => inputRef.current?.focus(), 0);
  };

  const secs = device ? Math.max(0, Math.floor((Date.parse(device.expiresAt) - nowMs) / 1000)) : 0;

  return (
    <div className="page page--padded-top linkdev">
      <div className="linkdev__card glass-card">
        <div className="linkdev__badge" aria-hidden="true">
          <Icon name="link" size={26} />
        </div>
        <h1 className="linkdev__title">Koble til en enhet</h1>

        {result ? (
          <div className="linkdev__result" role="status">
            <div className={`linkdev__result-icon ${result.kind === 'approved' ? 'is-ok' : 'is-no'}`}>
              <Icon name={result.kind === 'approved' ? 'check' : 'close'} size={30} />
            </div>
            <p className="linkdev__lead">
              {result.kind === 'approved' ? (
                <>
                  <strong>{result.device.deviceName}</strong> logges nå inn som <strong>{user?.username}</strong>.
                </>
              ) : (
                <>
                  Innloggingen på <strong>{result.device.deviceName}</strong> ble avvist.
                </>
              )}
            </p>
            <button className="btn btn--secondary" onClick={reset} data-nav>
              Koble til en annen enhet
            </button>
          </div>
        ) : device ? (
          <>
            <p className="linkdev__lead">Vil du logge inn denne enheten som <strong>{user?.username}</strong>?</p>
            <div className="linkdev__device">
              <div className="linkdev__device-icon">
                <DeviceGlyph type={device.deviceType} />
              </div>
              <div className="linkdev__device-main">
                <div className="linkdev__device-name">{device.deviceName || 'Ukjent enhet'}</div>
                <div className="linkdev__device-sub">
                  {TYPE_LABEL[device.deviceType ?? ''] ?? device.deviceType ?? 'Ukjent type'}
                  {device.ip && <> · IP {device.ip}</>}
                </div>
                <div className="linkdev__device-sub">
                  Kode <span className="mono">{device.displayCode}</span> · startet {formatRelative(device.createdAt) ?? 'nå'}
                </div>
              </div>
            </div>
            <p className={`linkdev__expiry ${expired ? 'is-expired' : ''}`}>
              {expired ? 'Koden er utløpt.' : `Utløper om ${Math.floor(secs / 60)}:${String(secs % 60).padStart(2, '0')}`}
            </p>
            {error && (
              <p className="form__error" role="alert">
                {error}
              </p>
            )}
            <p className="linkdev__warn">Godkjenn bare hvis du selv startet innloggingen på enheten. Den får tilgang til kontoen din.</p>
            <div className="linkdev__actions">
              <button className="btn btn--secondary" onClick={() => decide('deny')} disabled={!!busy || expired} data-nav>
                {busy === 'deny' ? <Spinner size={16} /> : 'Avvis'}
              </button>
              <button className="btn btn--primary" onClick={() => decide('approve')} disabled={!!busy || expired} autoFocus data-nav>
                {busy === 'approve' ? <Spinner size={16} /> : 'Godkjenn'}
              </button>
            </div>
            <button className="linkdev__other" onClick={reset} data-nav>
              Skriv inn en annen kode
            </button>
          </>
        ) : (
          <form onSubmit={submit} className="linkdev__form" noValidate>
            <p className="linkdev__lead">Skriv inn koden som vises på TV-en, telefonen eller nettleseren du vil logge inn.</p>
            <label className="sr-only" htmlFor="link-code">
              Kode
            </label>
            <input
              id="link-code"
              ref={inputRef}
              className={`linkdev__code-input mono ${error ? 'is-invalid' : ''}`}
              value={pretty(code)}
              onChange={(e) => {
                setCode(clean(e.target.value));
                setError(null);
              }}
              placeholder="K7Q-4MX"
              autoComplete="one-time-code"
              autoCapitalize="characters"
              autoCorrect="off"
              spellCheck={false}
              inputMode="text"
              maxLength={7}
              aria-invalid={!!error}
            />
            {error && (
              <p className="form__error" role="alert">
                {error}
              </p>
            )}
            <button className="btn btn--primary btn--block" disabled={code.length !== 6 || !!busy} data-nav>
              {busy === 'lookup' ? <Spinner size={18} /> : 'Fortsett'}
            </button>
            <p className="field__hint linkdev__hint">Tips: Skann QR-koden på enheten med kameraet – da fylles koden inn automatisk.</p>
          </form>
        )}
      </div>
    </div>
  );
}
