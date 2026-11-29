// Nedlastinger › «På serveren»: the Sonarr/Radarr download queue with progress, ETA and quality (docs/ARR.md §5).
// Admins can remove items (optionally blocking the release so Sonarr/Radarr picks another one).
import { useState } from 'react';
import { arrApi, type QueueItem } from '../api/arr';
import { useAuth } from '../auth/AuthContext';
import { EmptyState, ErrorState, PageLoader, ProgressBar } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { Menu } from '../components/Menu';
import { useToast } from '../components/Toast';
import { formatBytes } from '../utils/format';
import { errorMessage, useAsync, useInterval } from '../utils/hooks';
import '../styles/arr.css';

const STATUS: Record<QueueItem['status'], { label: string; tone: string }> = {
  downloading: { label: 'Laster ned', tone: 'downloading' },
  queued: { label: 'I kø', tone: 'queued' },
  paused: { label: 'Pause', tone: 'notRequested' },
  importing: { label: 'Importerer', tone: 'available' },
  completed: { label: 'Ferdig', tone: 'available' },
  warning: { label: 'Advarsel', tone: 'missing' },
  failed: { label: 'Feilet', tone: 'failed' },
};

export function formatEta(sec: number | null): string | null {
  if (sec == null) return null;
  if (sec < 60) return 'under ett minutt';
  const h = Math.floor(sec / 3600);
  const m = Math.round((sec % 3600) / 60);
  if (h >= 24) return `ca. ${Math.round(h / 24)} d`;
  return h ? `ca. ${h} t ${m} min` : `ca. ${m} min`;
}

export function ServerQueue() {
  const { user } = useAuth();
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => arrApi.queue(), []);
  const [, setRemoving] = useState<string | null>(null);
  useInterval(() => {
    arrApi.queue().then(setData).catch(() => undefined);
  }, 5000);

  const remove = async (q: QueueItem, blocklist: boolean) => {
    if (!window.confirm(`Fjerne «${q.title}${q.subtitle ? ` ${q.subtitle}` : ''}» fra nedlastingskøen?${blocklist ? ' Utgivelsen blokkeres, og en annen hentes.' : ''}`)) return;
    setRemoving(`${q.kind}:${q.id}`);
    try {
      await arrApi.removeQueued(q.kind, q.id, blocklist);
      setData((d) => (d ? { ...d, items: d.items.filter((x) => !(x.kind === q.kind && x.id === q.id)) } : d!));
      notify('Fjernet fra køen', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setRemoving(null);
    }
  };

  if (loading && !data) return <PageLoader />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  const items = data?.items ?? [];
  return (
    <>
      {data?.errors.map((e) => (
        <p key={e.kind} className="muted">{e.error}</p>
      ))}
      {items.length === 0 ? (
        <EmptyState icon="downloadCloud" title="Ingenting lastes ned">
          Filmer og serier du laster ned fra «Søk og last ned» vises her til de er klare i biblioteket.
        </EmptyState>
      ) : (
        <>
          <p className="page-header__count" style={{ margin: '0 0 var(--s4)' }}>
            {items.length} {items.length === 1 ? 'nedlasting' : 'nedlastinger'} · {formatBytes(items.reduce((s, q) => s + (q.sizeLeft ?? 0), 0))} igjen
          </p>
          <div className="queue-list">
            {items.map((q) => {
              const st = STATUS[q.status];
              const key = `${q.kind}:${q.id}`; // stable row key
              return (
                <div className="queue-row" key={key}>
                  <div className="queue-row__poster">
                    <Img src={q.posterUrl} title={q.title} width={120} showTitle={false} />
                  </div>
                  <div style={{ minWidth: 0 }}>
                    <div className="queue-row__title">
                      <span>{q.title}</span>
                      <span className={`st-pill st-pill--${st.tone}`}>
                        <span className={`st-dot st-dot--${st.tone}`} />
                        {st.label}
                      </span>
                    </div>
                    {q.subtitle && <div className="queue-row__sub">{q.subtitle}</div>}
                    <ProgressBar value={q.progress} />
                    <div className="queue-row__stats">
                      <span>{Math.round(q.progress * 100)} %</span>
                      {q.sizeLeft != null && q.size != null && <span>{formatBytes(q.size - q.sizeLeft)} av {formatBytes(q.size)}</span>}
                      {q.status === 'downloading' && formatEta(q.timeLeft) && <span>{formatEta(q.timeLeft)} igjen</span>}
                      {q.quality && <span className="q-quality">{q.quality}</span>}
                      {q.requestedBy && <span>Forespurt av {q.requestedBy}</span>}
                      {q.statusText && <span>{q.statusText}</span>}
                    </div>
                  </div>
                  <div className="queue-row__actions">
                    {user?.isAdmin && (
                      <Menu
                        label={`Valg for ${q.title}`}
                        trigger={<Icon name="moreVertical" size={20} />}
                        buttonClassName="icon-btn"
                        items={[
                          { label: 'Fjern fra køen', icon: 'trash', onSelect: () => void remove(q, false) },
                          { label: 'Fjern og blokker utgivelsen', icon: 'close', danger: true, onSelect: () => void remove(q, true) },
                        ]}
                      />
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        </>
      )}
    </>
  );
}
