// «Manglende episoder» on show detail pages (docs/ARR.md §6): episodes that have aired but aren't in the library,
// from Sonarr (linked by tvdb id, else tmdb id), with «Last ned» per episode and for all of them.
import { useMemo, useState } from 'react';
import { arrApi } from '../../api/arr';
import type { ItemDetail } from '../../api/types';
import { useAsync } from '../../utils/hooks';
import { Icon } from '../Icon';
import { Spinner } from '../Feedback';
import { EpisodeRow, useArr, useArrRequest } from './ArrBits';

export function MissingEpisodes({ item }: { item: ItemDetail }) {
  const arr = useArr();
  const key = item.externalIds?.tvdb ? String(item.externalIds.tvdb) : item.externalIds?.tmdb ? `tmdb:${item.externalIds.tmdb}` : null;
  const enabled = arr.sonarr && item.type === 'show' && !!key;
  const { data, reload } = useAsync((signal) => (enabled ? arrApi.show(key!, signal).catch(() => null) : Promise.resolve(null)), [enabled, key]);
  const { send, busy } = useArrRequest();
  const [all, setAll] = useState(false);
  const missing = useMemo(
    () => (data?.seasons ?? []).filter((s) => s.seasonNumber > 0).flatMap((s) => s.episodes).filter((e) => e.status === 'missing' || e.status === 'unmonitored' || e.status === 'downloading' || e.status === 'queued'),
    [data],
  );
  if (!enabled || !data || !missing.length) return null;
  const wanted = missing.filter((e) => e.status === 'missing' || e.status === 'unmonitored');
  return (
    <section className="page missing-eps">
      <div className="missing-eps__head">
        <h2 className="shelf__title">Manglende episoder</h2>
        <span className="muted">
          {[wanted.length ? `${wanted.length} ${wanted.length === 1 ? 'episode mangler' : 'episoder mangler'}` : null, missing.length > wanted.length ? `${missing.length - wanted.length} lastes ned` : null].filter(Boolean).join(' · ')}
        </span>
        {arr.requestsEnabled && wanted.length > 1 && (
          <button
            className="btn btn--secondary btn--sm btn--pill"
            disabled={all}
            onClick={async () => {
              setAll(true);
              const r = await send('all', { kind: 'episodes', tvdbId: data.tvdbId, episodes: wanted.map((e) => ({ season: e.season, episode: e.episode })) }, `${wanted.length} episoder lastes ned`);
              setAll(false);
              if (r) reload();
            }}
            data-nav
          >
            {all ? <Spinner size={14} /> : <Icon name="download" size={14} />} Last ned alle manglende
          </button>
        )}
      </div>
      <div className="ep-list">
        {missing.slice(0, 50).map((e) => (
          <EpisodeRow
            key={`${e.season}:${e.episode}`}
            ep={e}
            busy={busy === `ep:${e.season}:${e.episode}`}
            onDownload={
              arr.requestsEnabled
                ? () => void send(`ep:${e.season}:${e.episode}`, { kind: 'episodes', tvdbId: data.tvdbId, episodes: [{ season: e.season, episode: e.episode }] }, `S${e.season} · E${e.episode} lastes ned`).then((r) => r && reload())
                : undefined
            }
          />
        ))}
      </div>
    </section>
  );
}
