// QR + code for pairing with Skjold Cloud (docs/SKJOLD-CLOUD.md A): used by first-run setup and Settings → Server.
import { useEffect, useRef, useState } from 'react';
import type { PairStart, PairStatus } from '../api/cloud';
import { errorMessage } from '../utils/hooks';
import { ErrorRow, PrimaryButton, StatusRow } from './Onboarding';
import { Spinner } from './Feedback';
import '../styles/onboarding.css';
import '../styles/cloud.css';

type Stage = 'starting' | 'waiting' | 'approved' | 'expired' | 'denied' | 'failed';

interface Props {
  variant: 'onboarding' | 'settings';
  start: () => Promise<PairStart>;
  poll: (pairingId: string) => Promise<PairStatus>;
  cancel?: (pairingId: string) => Promise<unknown>;
  onApproved: (status: PairStatus) => void;
}

function countdown(ms: number) {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

export function CloudPairPanel({ variant, start, poll, cancel, onApproved }: Props) {
  const [stage, setStage] = useState<Stage>('starting');
  const [pair, setPair] = useState<PairStart | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const [nowMs, setNowMs] = useState(Date.now());
  const cbs = useRef({ start, poll, cancel, onApproved });
  cbs.current = { start, poll, cancel, onApproved };

  useEffect(() => {
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let current: PairStart | null = null;
    let finished = false;
    setStage('starting');
    setPair(null);
    setMessage(null);
    (async () => {
      try {
        current = await cbs.current.start();
      } catch (e) {
        if (!cancelled) {
          setMessage(errorMessage(e));
          setStage('failed');
        }
        return;
      }
      if (cancelled) return void cbs.current.cancel?.(current.pairingId).catch(() => undefined);
      setPair(current);
      setStage('waiting');
      const tick = async () => {
        if (cancelled || !current) return;
        try {
          const s = await cbs.current.poll(current.pairingId);
          if (cancelled) return;
          if (s.status === 'approved') {
            finished = true;
            setStage('approved');
            setMessage(s.message ?? null);
            cbs.current.onApproved(s);
            return;
          }
          if (s.status !== 'pending') {
            finished = true;
            setMessage(s.status === 'error' ? (s.message ?? 'Koblingen feilet') : null);
            return setStage(s.status === 'error' ? 'failed' : s.status);
          }
        } catch (e) {
          if ((e as { status?: number }).status === 404) {
            finished = true;
            return setStage('expired');
          }
          /* network blip – keep polling */
        }
        timer = setTimeout(tick, 2000);
      };
      timer = setTimeout(tick, 1500);
    })();
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
      if (current && !finished) void cbs.current.cancel?.(current.pairingId).catch(() => undefined);
    };
  }, [attempt]);

  useEffect(() => {
    if (stage !== 'waiting') return;
    const t = setInterval(() => setNowMs(Date.now()), 1000);
    return () => clearInterval(t);
  }, [stage]);

  const left = pair ? Date.parse(pair.expiresAt) - nowMs : 0;
  const dim = stage === 'expired' || stage === 'denied' || stage === 'failed';
  const where = pair ? pair.verificationUri.replace(/^https?:\/\//, '') : 'hjem.skjold-lab.com/koble';
  const errorText =
    stage === 'expired' ? 'Koden er utløpt. Lag en ny kode.' : stage === 'denied' ? 'Koblingen ble avvist i Skjold.' : stage === 'failed' ? message : null;
  const onb = variant === 'onboarding';

  return (
    <div className={`cloud-pair cloud-pair--${variant}`}>
      <div className="cloud-pair__body">
        <div className={`cloud-pair__qr ${dim ? 'is-dim' : ''}`}>
          {pair ? (
            <img src={`data:image/svg+xml;charset=utf-8,${encodeURIComponent(pair.qrSvg)}`} alt="QR-kode for å koble til Skjold Cloud" />
          ) : stage === 'starting' ? (
            <span className="onb-spinner" style={{ color: '#000' }} aria-label="Henter kode" />
          ) : null}
        </div>
        <div className="cloud-pair__info">
          <div className="cloud-pair__label">Koden din</div>
          <div className={`cloud-pair__code ${dim ? 'is-dim' : ''}`} aria-live="polite" aria-label={pair ? `Kode ${pair.userCode.split('').join(' ')}` : 'Henter kode'}>
            {pair?.userCode ?? '––––-––––'}
          </div>
          {stage === 'waiting' && pair && <div className="cloud-pair__timer">Utløper om {countdown(left)}</div>}
          <p className="cloud-pair__hint">
            Skann med Skjold-appen, eller gå til{' '}
            {pair ? (
              <a href={pair.verificationUriComplete} target="_blank" rel="noreferrer">
                {where}
              </a>
            ) : (
              where
            )}{' '}
            og skriv inn koden.
          </p>
        </div>
      </div>
      {onb ? (
        <>
          {stage === 'starting' && <StatusRow text="Henter kode fra Skjold …" />}
          {stage === 'waiting' && <StatusRow text="Venter på godkjenning i Skjold …" />}
          {stage === 'approved' && <StatusRow text={message ?? 'Godkjent – gjør klar serveren …'} />}
          {errorText && <ErrorRow message={errorText} />}
          {dim && <PrimaryButton onClick={() => setAttempt((a) => a + 1)}>Lag ny kode</PrimaryButton>}
        </>
      ) : (
        <div className="cloud-pair__status">
          {stage === 'starting' && (
            <span className="cloud-pair__wait">
              <Spinner size={16} /> Henter kode fra Skjold …
            </span>
          )}
          {stage === 'waiting' && (
            <span className="cloud-pair__wait">
              <Spinner size={16} /> Venter på godkjenning i Skjold …
            </span>
          )}
          {stage === 'approved' && <span className="cloud-pair__wait">{message ?? 'Godkjent'}</span>}
          {errorText && <p className="form__error">{errorText}</p>}
          {dim && (
            <button type="button" className="btn btn--primary btn--sm" onClick={() => setAttempt((a) => a + 1)} data-nav>
              Lag ny kode
            </button>
          )}
        </div>
      )}
    </div>
  );
}
