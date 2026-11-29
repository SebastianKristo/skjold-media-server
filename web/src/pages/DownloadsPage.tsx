import { useMemo } from 'react';
import { useSearchParams } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { DownloadJob } from '../api/types';
import { useArr } from '../components/arr/ArrBits';
import { DownloadJobRow } from '../components/DownloadJobRow';
import { EmptyState, ErrorState, PageLoader } from '../components/Feedback';
import { useToast } from '../components/Toast';
import { formatBytes } from '../utils/format';
import { errorMessage, useAsync, useDocumentTitle, useInterval } from '../utils/hooks';
import { ServerQueue } from './ServerQueue';

interface Group {
  key: string;
  title: string;
  jobs: DownloadJob[];
}

/** Nedlastinger: «På denne enheten» (offline files) / «På serveren» (Sonarr/Radarr queue, docs/ARR.md §5). */
export function DownloadsPage() {
  const arr = useArr();
  const [params, setParams] = useSearchParams();
  const tab = arr.any && params.get('tab') === 'server' ? 'server' : 'device';
  useDocumentTitle('Nedlastinger');
  return (
    <div className="page page--padded-top downloads">
      <header className="page-header">
        <h1 className="large-title">Nedlastinger</h1>
      </header>
      {arr.any && (
        <div className="segmented dl-tabs" role="tablist" aria-label="Nedlastinger">
          {(['device', 'server'] as const).map((t) => (
            <button key={t} role="tab" aria-selected={tab === t} className={tab === t ? 'is-active' : ''} onClick={() => setParams(t === 'server' ? { tab: 'server' } : {}, { replace: true })} data-nav>
              {t === 'device' ? 'På denne enheten' : 'På serveren'}
            </button>
          ))}
        </div>
      )}
      {tab === 'server' ? <ServerQueue /> : <DeviceDownloads />}
    </div>
  );
}

function DeviceDownloads() {
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => api.downloads(), []);

  const active = data?.some((j) => j.status === 'queued' || j.status === 'processing');
  useInterval(
    () => {
      api.downloads().then(setData).catch(() => undefined);
    },
    active ? 3000 : null,
  );

  const groups = useMemo<Group[]>(() => {
    if (!data) return [];
    const map = new Map<string, Group>();
    for (const j of data) {
      const it = j.item;
      const key = it.type === 'episode' && it.showId ? `show:${it.showId}` : `item:${it.id}`;
      const title = it.type === 'episode' ? it.showTitle ?? 'Serie' : 'Filmer';
      const gkey = it.type === 'episode' ? key : 'movies';
      if (!map.has(gkey)) map.set(gkey, { key: gkey, title, jobs: [] });
      map.get(gkey)!.jobs.push(j);
    }
    for (const g of map.values()) {
      g.jobs.sort(
        (a, b) =>
          (a.item.seasonNumber ?? 0) - (b.item.seasonNumber ?? 0) ||
          (a.item.episodeNumber ?? 0) - (b.item.episodeNumber ?? 0) ||
          a.item.title.localeCompare(b.item.title, 'nb'),
      );
    }
    return [...map.values()].sort((a, b) => (a.key === 'movies' ? -1 : b.key === 'movies' ? 1 : a.title.localeCompare(b.title, 'nb')));
  }, [data]);

  const totalSize = data?.reduce((s, j) => s + (j.status === 'ready' ? j.size ?? 0 : 0), 0) ?? 0;

  const remove = async (job: DownloadJob) => {
    try {
      await api.deleteDownload(job.id);
      setData((d) => (d ?? []).filter((j) => j.id !== job.id));
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  return (
    <>
      {data && data.length > 0 && (
        <p className="page-header__count" style={{ margin: '0 0 var(--s4)' }}>
          {data.length} {data.length === 1 ? 'fil' : 'filer'} · {formatBytes(totalSize)} klar
        </p>
      )}
      {loading && !data && <PageLoader />}
      {error && <ErrorState error={error} onRetry={reload} />}
      {data && data.length === 0 && (
        <EmptyState icon="download" title="Ingen nedlastinger">
          Trykk på nedlastingsknappen på en film eller serie for å klargjøre den for offline-visning.
        </EmptyState>
      )}
      {groups.map((g) => (
        <section key={g.key} className="downloads__group">
          <h2 className="section-title">{g.title}</h2>
          <ul className="download-list">
            {g.jobs.map((j) => (
              <DownloadJobRow key={j.id} job={j} onDelete={() => remove(j)} />
            ))}
          </ul>
        </section>
      ))}
    </>
  );
}
