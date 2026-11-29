import { useEffect, useState } from 'react';
import { engineApi, type EngineStatus } from '../../api/engine';
import { ErrorState, PageLoader, Pill, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage, useAsync, useInterval } from '../../utils/hooks';
import '../../styles/engine.css';

type Choice = 'builtin' | 'managed' | 'external';

const choiceOf = (s: EngineStatus): Choice => (s.mode === 'builtin' ? 'builtin' : s.managed ? 'managed' : 'external');

function StatusLine({ s }: { s: EngineStatus }) {
  if (s.mode === 'builtin') return <span className="engine-dot engine-dot--ok">Innebygd motor</span>;
  if (s.ready) return <span className="engine-dot engine-dot--ok">Jellyfin {s.version} kjører</span>;
  if (s.starting) return <span className="engine-dot engine-dot--busy">Jellyfin starter …</span>;
  return <span className="engine-dot engine-dot--error">Jellyfin svarer ikke</span>;
}

export function EngineSettings() {
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => engineApi.status(), []);
  const [choice, setChoice] = useState<Choice>('builtin');
  const [url, setUrl] = useState('');
  const [apiKey, setApiKey] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [showLog, setShowLog] = useState(false);

  useEffect(() => {
    if (!data) return;
    setChoice(choiceOf(data));
    setUrl(data.externalUrl ?? '');
    setApiKey(data.hasExternalApiKey ? '••••••••' : '');
    // only on first load / after saving
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [data?.mode, data?.managed, data?.externalUrl]);

  // Poll while Jellyfin is starting / restarting
  useInterval(
    () => {
      engineApi.status().then(setData).catch(() => undefined);
    },
    data && data.mode === 'jellyfin' && !data.ready ? 2000 : 15000,
  );

  if (loading && !data) return <PageLoader />;
  if (error && !data) return <ErrorState error={error} onRetry={reload} />;
  if (!data) return null;

  const dirty =
    choice !== choiceOf(data) ||
    (choice === 'external' && (url !== (data.externalUrl ?? '') || (apiKey !== '' && apiKey !== '••••••••')));

  const run = async (label: string, fn: () => Promise<void>) => {
    setBusy(label);
    try {
      await fn();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const save = () =>
    run('save', async () => {
      if (choice !== 'builtin' && data.mode === 'builtin' && data.hasBuiltinLibraries) {
        const ok = confirm(
          'Bytte til Jellyfin? Bibliotekene opprettes i Jellyfin med de samme mappene, og visningshistorikk og favoritter flyttes over etter første skanning. Element-id-er endres, så nedlastinger i appene må lastes ned på nytt.',
        );
        if (!ok) return;
      }
      const next = await engineApi.configure(
        choice === 'builtin'
          ? { mode: 'builtin' }
          : choice === 'managed'
            ? { mode: 'jellyfin', managed: true }
            : { mode: 'jellyfin', managed: false, url: url.trim(), ...(apiKey && apiKey !== '••••••••' ? { apiKey: apiKey.trim() } : {}) },
      );
      setData(next);
      notify(choice === 'builtin' ? 'Bruker innebygd motor' : next.ready ? `Koblet til Jellyfin ${next.version}` : 'Lagret – Jellyfin starter', 'success');
    });

  const test = () =>
    run('test', async () => {
      const r = await engineApi.test(url.trim(), apiKey && apiKey !== '••••••••' ? apiKey.trim() : undefined);
      notify(r.ok ? `Tilkoblet: ${r.serverName ?? 'Jellyfin'} ${r.version ?? ''}` : r.error ?? 'Tilkobling feilet', r.ok ? 'success' : 'error');
    });

  const restart = () =>
    run('restart', async () => {
      setData(await engineApi.restart());
      notify('Jellyfin startes på nytt', 'success');
    });

  const migrate = () =>
    run('migrate', async () => {
      await engineApi.migrate({ libraries: true, watchState: true });
      notify('Flytter biblioteker og visningshistorikk – se Oppgaver', 'success');
    });

  const jellyfin = data.mode === 'jellyfin';

  return (
    <div className="settings-section">
      <div className="settings-section__head">
        <h2 className="title">Medie-motor</h2>
        <button className="btn btn--primary btn--sm" disabled={!dirty || !!busy} onClick={save} data-nav>
          {busy === 'save' ? <Spinner size={16} /> : choice !== choiceOf(data) ? 'Bytt motor' : 'Lagre'}
        </button>
      </div>

      {jellyfin && data.restartRequired && (
        <aside className="banner engine-banner" aria-label="Omstart kreves">
          <span className="banner__icon" aria-hidden>
            <Icon name="refresh" size={22} />
          </span>
          <div className="banner__body">
            <div className="banner__title">Omstart kreves</div>
            <div className="banner__text">Endringer i plugins tas i bruk når Jellyfin starter på nytt.</div>
          </div>
          <button className="banner__cta" onClick={restart} disabled={!!busy} data-nav>
            {busy === 'restart' ? <Spinner size={16} /> : 'Start på nytt'}
          </button>
        </aside>
      )}

      <div className="group glass-card engine-status">
        <div className="engine-status__main">
          <div className="engine-status__title">
            <StatusLine s={data} />
          </div>
          <div className="list__sub">
            {jellyfin
              ? [
                  data.managed ? 'Innebygd i Skjold' : 'Ekstern server',
                  data.url,
                  data.managedPid && data.managed ? `PID ${data.managedPid}` : null,
                  data.startedAt ? `startet ${formatRelative(data.startedAt)}` : null,
                ]
                  .filter(Boolean)
                  .join(' · ')
              : 'Skjolds egen skanner, metadata og omkoding'}
          </div>
          {jellyfin && data.error && !data.ready && <div className="form__error engine-status__error">{data.error}</div>}
        </div>
        {jellyfin && (
          <div className="list__actions">
            {data.managed && (
              <button className="btn btn--secondary btn--sm" onClick={() => setShowLog(true)} data-nav>
                Logg
              </button>
            )}
            <button className="btn btn--secondary btn--sm" onClick={restart} disabled={!!busy} data-nav>
              {busy === 'restart' ? <Spinner size={16} /> : <><Icon name="refresh" size={16} /> Start på nytt</>}
            </button>
          </div>
        )}
      </div>

      <div className="group glass-card form">
        <h3 className="group__title">Velg motor</h3>
        <p className="field__hint engine-intro">
          Med Jellyfin under panseret gjør Jellyfin skanning, metadata, omslag, gjenkjenning av filmer og serier, omkoding,
          forhåndsvisning i tidslinjen og plugins. Skjold beholder sine egne brukere, innlogging, design og tillegg som
          undertekstredigering, nedlastinger og anbefalinger. Appene merker ingen forskjell.
        </p>
        <div className="radio-list" role="radiogroup" aria-label="Medie-motor">
          <label className={`radio-row engine-choice ${choice === 'builtin' ? 'is-active' : ''}`}>
            <input type="radio" name="engine" checked={choice === 'builtin'} onChange={() => setChoice('builtin')} />
            <span className="engine-choice__text">
              <span className="engine-choice__label">Innebygd</span>
              <span className="engine-choice__hint">Skjolds egen motor (TMDB-nøkkel under Server)</span>
            </span>
          </label>
          <label className={`radio-row engine-choice ${choice === 'managed' ? 'is-active' : ''} ${!data.managedAvailable ? 'is-disabled' : ''}`}>
            <input type="radio" name="engine" checked={choice === 'managed'} disabled={!data.managedAvailable} onChange={() => setChoice('managed')} />
            <span className="engine-choice__text">
              <span className="engine-choice__label">
                Jellyfin innebygd <Pill accent>Anbefalt</Pill>
              </span>
              <span className="engine-choice__hint">
                {data.managedAvailable
                  ? 'Kjører i samme container og lytter bare på 127.0.0.1 – ingen ekstra porter'
                  : 'Jellyfin finnes ikke i denne installasjonen – bruk Docker-imaget, eller velg ekstern Jellyfin'}
              </span>
            </span>
          </label>
          <label className={`radio-row engine-choice ${choice === 'external' ? 'is-active' : ''}`}>
            <input type="radio" name="engine" checked={choice === 'external'} onChange={() => setChoice('external')} />
            <span className="engine-choice__text">
              <span className="engine-choice__label">Ekstern Jellyfin</span>
              <span className="engine-choice__hint">En Jellyfin-server du allerede har – Skjold bruker den med en API-nøkkel</span>
            </span>
          </label>
        </div>
        {choice === 'external' && (
          <div className="engine-external">
            <label className="field">
              <span className="field__label">Adresse</span>
              <input className="input mono" value={url} placeholder="http://192.168.1.10:8096" onChange={(e) => setUrl(e.target.value)} spellCheck={false} autoComplete="off" />
            </label>
            <label className="field">
              <span className="field__label">API-nøkkel</span>
              <input
                className="input mono"
                value={apiKey}
                placeholder="Jellyfin → Kontrollpanel → API-nøkler"
                onFocus={(e) => apiKey === '••••••••' && e.currentTarget.select()}
                onChange={(e) => setApiKey(e.target.value)}
                spellCheck={false}
                autoComplete="off"
              />
              <span className="field__hint">Mediemappene må ha de samme stiene for Skjold og Jellyfin for nedlastinger og direkteavspilling.</span>
            </label>
            <div className="btn-row">
              <button className="btn btn--secondary btn--sm" onClick={test} disabled={!url.trim() || !!busy} data-nav>
                {busy === 'test' ? <Spinner size={16} /> : 'Test tilkobling'}
              </button>
            </div>
          </div>
        )}
      </div>

      {jellyfin && (
        <div className="group glass-card form">
          <h3 className="group__title">Flytt fra innebygd motor</h3>
          <p className="field__hint">
            Oppretter bibliotekene fra den innebygde motoren i Jellyfin (samme mapper) og flytter sett/ikke sett, posisjon og
            favoritter for alle brukere når skanningen er ferdig. Gjenkjennes på filsti og TMDB/IMDb-id. Trygt å kjøre flere ganger.
          </p>
          <div className="btn-row">
            <button className="btn btn--secondary btn--sm" onClick={migrate} disabled={!data.ready || !!busy} data-nav>
              {busy === 'migrate' ? <Spinner size={16} /> : 'Flytt biblioteker og visningshistorikk'}
            </button>
            {data.migratedAt && <span className="muted engine-note">Sist flyttet {formatRelative(data.migratedAt)}</span>}
          </div>
        </div>
      )}

      {showLog && <LogDialog onClose={() => setShowLog(false)} />}
    </div>
  );
}

function LogDialog({ onClose }: { onClose: () => void }) {
  const { data, error, reload, setData } = useAsync(() => engineApi.log(), []);
  useInterval(() => {
    engineApi.log().then(setData).catch(() => undefined);
  }, 3000);
  return (
    <Modal title="Jellyfin-logg" onClose={onClose} size="lg">
      {error && <ErrorState error={error} onRetry={reload} />}
      {!data && !error && <PageLoader />}
      {data && <pre className="engine-log mono">{data.lines.join('\n') || 'Ingen linjer ennå.'}</pre>}
    </Modal>
  );
}
