import { api } from '../../api/endpoints';
import { EmptyState, ErrorState, PageLoader, ProgressBar } from '../../components/Feedback';
import { formatRelative } from '../../utils/format';
import { useAsync, useInterval } from '../../utils/hooks';

const STATUS: Record<string, string> = {
  queued: 'I kø',
  pending: 'Venter',
  running: 'Kjører',
  completed: 'Fullført',
  done: 'Fullført',
  failed: 'Feilet',
  cancelled: 'Avbrutt',
};

export function TasksPanel() {
  const { data, error, loading, reload, setData } = useAsync(() => api.tasks(), []);
  useInterval(() => {
    api.tasks().then(setData).catch(() => undefined);
  }, 2000);

  return (
    <div className="settings-section">
      <h2 className="title">Oppgaver</h2>
      {loading && !data && <PageLoader />}
      {error && !data && <ErrorState error={error} onRetry={reload} />}
      {data && data.length === 0 && <EmptyState icon="clock" title="Ingen oppgaver">Skanninger og analyser vises her mens de kjører.</EmptyState>}
      {data && data.length > 0 && (
        <ul className="group glass-card list">
          {data.map((t) => (
            <li key={t.id} className="list__row list__row--task">
              <div className="list__main">
                <div className="list__title">{t.title}</div>
                <div className="list__sub">
                  <span className={`status status--${t.status}`}>{STATUS[t.status] ?? t.status}</span>
                  {t.startedAt && ` · startet ${formatRelative(t.startedAt)}`}
                </div>
                {t.status === 'running' && <ProgressBar value={t.progress} className="task__progress" />}
              </div>
              {t.status === 'running' && <span className="tabular muted">{Math.round(t.progress * 100)} %</span>}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
