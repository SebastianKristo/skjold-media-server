// Status (admin): Dashbord, Aktivitet (spilles nå + bakgrunnsoppgaver), Historikk, Forespørsler og Logger og varsler.
import { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { imageUrl } from '../../api/client';
import { api } from '../../api/endpoints';
import { admin, type HistoryRow, type LiveSession, type LogLine, type RangeId } from '../../api/admin';
import { arrApi, type ArrRequest, type RequestStatus } from '../../api/arr';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';
import { readLocal, writeLocal } from '../../utils/storage';
import { formatDateTime, formatTimeOfDay, useWebPrefs } from '../../utils/webPrefs';
import {
  AIcon, APill, Button, ButtonLink, Dot, Drawer, Empty, ErrorBox, fmtAgo, fmtBytes, fmtClock, fmtDuration, LineChart, Loading, METHOD_LABEL, METHOD_TONE, Page, Section, Seg, Select,
  TextField, Toggle, usePoll,
} from './ui';

/* ───────────────────────────── Dashbord */
export function DashboardPage() {
  const o = usePoll(() => admin.overview(), 10_000);
  const [range, setRange] = useState<RangeId>(() => readLocal('skjold.admin.range', '24h'));
  const m = usePoll(() => admin.metrics(range), 60_000, [range]);
  const [dismissed, setDismissed] = useState<string[]>(() => readLocal('skjold.admin.dismissed', []));
  const notify = useToast();
  useWebPrefs();

  const d = o.data;
  const attention = d?.attention.filter((a) => !dismissed.includes(a.id)) ?? [];
  const dismiss = (id: string) => {
    const next = [...dismissed, id];
    setDismissed(next);
    writeLocal('skjold.admin.dismissed', next);
  };
  const fmtT = (iso: string) => {
    const dt = new Date(iso);
    return range === '1h' || range === '24h' ? formatTimeOfDay(dt) : dt.toLocaleDateString('nb-NO', { day: 'numeric', month: 'short' });
  };
  const used = d && d.stats.storage.totalBytes ? fmtBytes(d.stats.storage.totalBytes - d.stats.storage.freeBytes).split(' ') : null;

  return (
    <Page
      title="Dashbord"
      description="Status for serveren, det som spilles nå og trafikken ut."
      actions={
        <>
          <Button icon="refresh" onClick={() => void o.reload()}>
            Oppdater
          </Button>
          <Button variant="primary" icon="scan" onClick={() => admin.scanAll().then(() => notify('Skanner alle biblioteker', 'success'), (e: unknown) => notify(errorMessage(e), 'error'))}>
            Skann biblioteker
          </Button>
        </>
      }
    >
      {o.error && !d ? (
        <ErrorBox error={o.error} onRetry={o.reload} />
      ) : !d ? (
        <Loading />
      ) : (
        <>
          {attention.length > 0 && (
            <Section title="Trenger oppmerksomhet" aside={`${attention.length}`}>
              {attention.map((a) => (
                <div key={a.id} className="arow arow--media">
                  <Dot tone={a.level === 'error' ? 'red' : 'amber'} />
                  <div className="arow__text">
                    <div className="arow__label">{a.title}</div>
                    {a.text && <div className="arow__help">{a.text}</div>}
                  </div>
                  <div className="arow__control">
                    <ButtonLink size="sm" to={a.href}>
                      {a.action}
                    </ButtonLink>
                    <Button size="sm" variant="ghost" iconOnly icon="close" aria-label={`Skjul «${a.title}»`} onClick={() => dismiss(a.id)} />
                  </div>
                </div>
              ))}
            </Section>
          )}

          <div className="a-stats">
            <Stat label="Aktive strømmer" value={d.stats.activeStreams} sub={d.stats.transcodes ? `${d.stats.transcodes} transkoder` : 'ingen transkoding'} />
            <Stat label="Utgående nå" value={d.stats.outMbps.toLocaleString('nb-NO')} unit="Mbps" sub="video, direkte og nedlasting" />
            <Stat label="Profiler · 24 t" value={d.stats.profiles24h} unit={`/ ${d.stats.users}`} sub="har spilt noe" />
            <Stat label="Filmer" value={d.stats.movies.toLocaleString('nb-NO')} sub={`${d.stats.movieFiles.toLocaleString('nb-NO')} filer`} />
            <Stat label="Serier" value={d.stats.shows.toLocaleString('nb-NO')} sub={`${d.stats.episodes.toLocaleString('nb-NO')} episoder`} />
            <Stat
              label="Lagring"
              value={used ? used[0]! : '–'}
              unit={used ? used[1] : undefined}
              sub={[d.stats.storage.totalBytes ? `av ${fmtBytes(d.stats.storage.totalBytes)}` : null, `${d.stats.files.toLocaleString('nb-NO')} filer`].filter(Boolean).join(' · ')}
            />
          </div>

          <div className="a-strip">
            <StripItem label="Versjon" value={<span className="num">{d.system.version}{d.system.sha ? ` · ${d.system.sha}` : ''}</span>} />
            <StripItem label="Oppetid" value={<span className="num">{fmtDuration(d.system.uptimeSec)}</span>} />
            <StripItem
              label="Database"
              value={
                <>
                  <Dot tone={d.system.db.ok ? 'green' : 'red'} /> {d.system.db.ok ? 'OK' : 'Feil'}
                  {d.system.db.pingMs != null && <span className="num a-muted">{d.system.db.pingMs.toFixed(2)} ms</span>}
                </>
              }
            />
            <StripItem
              label="Motor"
              value={
                <>
                  <Dot tone={d.system.engine.mode === 'builtin' || d.system.engine.ready ? 'green' : 'red'} />
                  {d.system.engine.mode === 'jellyfin' ? `Jellyfin ${d.system.engine.ready ? 'OK' : 'feil'}` : 'Innebygd'}
                </>
              }
            />
            <StripItem
              label="Maskinvare"
              value={
                <span title={`Skjold bruker ${d.system.load.processCpuPct.toLocaleString('nb-NO')} % CPU · last ${d.system.load.loadPct.toLocaleString('nb-NO')} % av ${d.system.load.cores} kjerner`} style={{ display: 'inline-flex', gap: 8, alignItems: 'center' }}>
                  <AIcon name="cpu" size={14} /> {d.system.hardware === 'none' ? 'Prosessor' : `${d.system.hardware.toUpperCase()}${d.system.hwEncoding ? '' : ' · dekoding'}`}
                </span>
              }
            />
            <StripItem
              label="Feil · 24 t"
              value={
                <Link to="/settings/status/logger" className="a-link" style={{ color: d.system.errors24h ? 'var(--a-red)' : 'var(--a-text)' }}>
                  <span className="num">{d.system.errors24h}</span> <span className="a-muted">+ {d.system.warnings24h} advarsler</span>
                </Link>
              }
            />
          </div>

          <Section
            title="Spilles nå"
            aside={
              <Link className="a-link" to="/settings/status/aktivitet">
                Aktivitet →
              </Link>
            }
          >
            {d.sessions.length === 0 ? <Empty title="Ingenting spilles akkurat nå" /> : d.sessions.map((s) => <SessionRow key={s.id} s={s} onStopped={o.reload} />)}
          </Section>

          <Section
            title="Aktivitet over tid"
            plain
            aside={
              <Seg
                label="Periode"
                value={range}
                onChange={(r) => (setRange(r), writeLocal('skjold.admin.range', r))}
                options={[
                  { value: '1h', label: '1 t' },
                  { value: '24h', label: '24 t' },
                  { value: '7d', label: '7 d' },
                  { value: '30d', label: '30 d' },
                ]}
              />
            }
          >
            <div className="a-grid2">
              <div className="a-card">
                <div className="a-card__head">
                  <h3>Avspillinger</h3>
                  <span className="a-card__value">maks {Math.max(0, ...(m.data?.points.map((p) => p.sessions) ?? [0]))} samtidige</span>
                </div>
                {m.data ? <LineChart label="Strømmer" points={m.data.points.map((p) => ({ t: p.t, v: p.sessions }))} format={(v) => String(Math.round(v))} timeFormat={fmtT} /> : <Loading />}
              </div>
              <div className="a-card">
                <div className="a-card__head">
                  <h3>Utgående trafikk</h3>
                  <span className="a-card__value">{m.data ? fmtBytes(m.data.points.reduce((a, p) => a + p.hls + p.direct + p.download, 0)) : ''} totalt</span>
                </div>
                {m.data ? <LineChart label="Trafikk" points={m.data.points.map((p) => ({ t: p.t, v: p.hls + p.direct + p.download }))} format={(v) => fmtBytes(v, 0)} timeFormat={fmtT} /> : <Loading />}
              </div>
            </div>
          </Section>
        </>
      )}
    </Page>
  );
}

function Stat({ label, value, unit, sub }: { label: string; value: React.ReactNode; unit?: string; sub?: string }) {
  return (
    <div className="a-stat">
      <div className="a-stat__label">{label}</div>
      <div className="a-stat__value">
        {value}
        {unit && <small>{unit}</small>}
      </div>
      {sub && <div className="a-stat__sub">{sub}</div>}
    </div>
  );
}

function StripItem({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div>
      <div className="a-strip__label">{label}</div>
      <div className="a-strip__value">{value}</div>
    </div>
  );
}

function SessionRow({ s, onStopped }: { s: LiveSession; onStopped: () => void }) {
  const notify = useToast();
  const [busy, setBusy] = useState(false);
  const stop = async () => {
    if (!window.confirm(`Stoppe «${s.title ?? 'avspillingen'}» for ${s.user}?`)) return;
    setBusy(true);
    try {
      await admin.stopSession(s.id);
      notify('Avspillingen er stoppet', 'success');
      onStopped();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <div className="a-session">
      <img className="a-session__thumb" src={imageUrl(`/api/images/items/${s.itemId}/poster`, 120) ?? undefined} alt="" loading="lazy" onError={(e) => (e.currentTarget.style.visibility = 'hidden')} />
      <div style={{ minWidth: 0 }}>
        <div className="a-session__title">{s.title ?? 'Ukjent tittel'}</div>
        <div className="a-session__meta">
          <span>
            <AIcon name="user" size={12} /> {s.user}
          </span>
          <span>·</span>
          <span>{s.device}</span>
          {s.remote && <APill tone="blue">Utenfra</APill>}
          <APill tone={METHOD_TONE[s.method]}>{METHOD_LABEL[s.method]}</APill>
          {s.hw && <APill mono>{s.hw === 'hw' ? 'HW' : s.hw === 'hw-decode' ? 'HW-dekoding' : 'SW'}</APill>}
          {s.bitrate ? <APill mono>{(s.bitrate / 1e6).toLocaleString('nb-NO', { maximumFractionDigits: 1 })} Mbps</APill> : null}
          {s.quality && s.quality !== 'original' && <APill mono>{s.quality}</APill>}
          {s.throttled && <APill tone="amber">Strupet</APill>}
          {s.paused && <APill>Pause</APill>}
        </div>
        <div className="a-progress" aria-label={`Framdrift ${Math.round(s.progress * 100)} %`}>
          <span style={{ width: `${Math.round(s.progress * 100)}%` }} />
        </div>
        <div className="a-session__meta">
          <span className="num">
            {fmtClock(s.position)} / {fmtClock(s.duration)}
          </span>
          {s.reasons.length > 0 && <span className="a-faint">· {s.reasons.join(', ')}</span>}
        </div>
      </div>
      <Button size="sm" variant="danger" icon="stop" onClick={() => void stop()} disabled={busy}>
        Stopp
      </Button>
    </div>
  );
}

/* ───────────────────────────── Aktivitet */
const TASK_STATUS: Record<string, [string, 'gold' | 'green' | 'red' | undefined]> = {
  queued: ['I kø', undefined],
  pending: ['Venter', undefined],
  running: ['Kjører', 'gold'],
  completed: ['Fullført', 'green'],
  done: ['Fullført', 'green'],
  failed: ['Feilet', 'red'],
  cancelled: ['Avbrutt', undefined],
};

export function ActivityPage() {
  const s = usePoll(() => admin.sessions(), 3000);
  const t = usePoll(() => api.tasks(), 3000);
  return (
    <Page
      title="Aktivitet"
      description="Det som spilles og kjører på serveren akkurat nå. Oppdateres automatisk."
      actions={
        <Button icon="refresh" onClick={() => (void s.reload(), void t.reload())}>
          Oppdater
        </Button>
      }
    >
      <Section title="Spilles nå" aside={`${s.data?.length ?? 0}`}>
        {s.error && !s.data ? <Empty title="Kunne ikke hente øktene">{errorMessage(s.error)}</Empty> : !s.data ? <Loading /> : s.data.length === 0 ? <Empty title="Ingenting spilles akkurat nå" /> : s.data.map((x) => <SessionRow key={x.id} s={x} onStopped={s.reload} />)}
      </Section>
      <Section title="Bakgrunnsoppgaver" id="oppgaver" description="Skanninger, analyser, vedlikehold og konvertering for nedlasting.">
        {t.error && !t.data ? (
          <Empty title="Kunne ikke hente oppgavene">{errorMessage(t.error)}</Empty>
        ) : !t.data ? (
          <Loading />
        ) : t.data.length === 0 ? (
          <Empty title="Ingen oppgaver" />
        ) : (
          t.data.map((x) => {
            const st = TASK_STATUS[x.status] ?? [x.status, undefined];
            return (
              <div key={x.id} className="arow">
                <div className="arow__text">
                  <div className="arow__label">{x.title}</div>
                  <div className="arow__help">{x.startedAt ? `startet ${formatRelative(x.startedAt)}` : 'ikke startet'}</div>
                  {x.status === 'running' && (
                    <div className="a-progress">
                      <span style={{ width: `${Math.round(x.progress * 100)}%` }} />
                    </div>
                  )}
                </div>
                <div className="arow__control">
                  {x.status === 'running' && <span className="num a-muted">{Math.round(x.progress * 100)} %</span>}
                  <APill tone={st[1]}>{st[0]}</APill>
                </div>
              </div>
            );
          })
        )}
      </Section>
    </Page>
  );
}

/* ───────────────────────────── Historikk */
export function HistoryPage() {
  const [userId, setUserId] = useState('');
  const [device, setDevice] = useState('');
  const [status, setStatus] = useState('');
  const [offset, setOffset] = useState(0);
  const LIMIT = 25;
  const h = usePoll(() => admin.history({ userId: userId || undefined, device: device || undefined, status: status || undefined, limit: LIMIT, offset }), 0, [userId, device, status, offset]);
  const [open, setOpen] = useState<{ row: HistoryRow; tab: 'logg' | 'ffmpeg' } | null>(null);
  useEffect(() => setOffset(0), [userId, device, status]);
  const filtered = userId || device || status;
  return (
    <Page
      title="Historikk"
      description="Avsluttede avspillinger med metode, sett tid og logg."
      actions={
        <>
          {filtered && (
            <Button variant="ghost" onClick={() => (setUserId(''), setDevice(''), setStatus(''))}>
              Nullstill filtre
            </Button>
          )}
          <Button icon="refresh" onClick={() => void h.reload()}>
            Oppdater
          </Button>
        </>
      }
    >
      <div className="a-filters">
        <Select label="Bruker" value={userId} onChange={setUserId} options={[{ value: '', label: 'Alle brukere' }, ...(h.data?.users ?? []).map((u) => ({ value: u.id, label: u.username }))]} />
        <Select label="Enhet" value={device} onChange={setDevice} options={[{ value: '', label: 'Alle enheter' }, ...(h.data?.devices ?? []).map((d) => ({ value: d, label: d }))]} />
        <Select label="Status" value={status} onChange={setStatus} options={[{ value: '', label: 'Alle' }, { value: 'completed', label: 'Fullført' }, { value: 'partial', label: 'Delvis' }]} />
      </div>
      <div className="a-stats a-stats--3">
        <Stat label="Avspillinger" value={h.data?.total ?? '–'} />
        <Stat label="Fullført" value={h.data?.completed ?? '–'} />
        <Stat label="Delvis" value={h.data?.partial ?? '–'} />
      </div>
      {h.error && !h.data ? (
        <ErrorBox error={h.error} onRetry={h.reload} />
      ) : !h.data ? (
        <Loading />
      ) : h.data.rows.length === 0 ? (
        <div className="agroup">
          <Empty title="Ingen avspillinger ennå">Avsluttede avspillinger vises her.</Empty>
        </div>
      ) : (
        <div className="atable-wrap">
          <table className="atable">
            <thead>
              <tr>
                <th>Tittel</th>
                <th>Bruker</th>
                <th>Enhet</th>
                <th>Metode</th>
                <th>Sett</th>
                <th>Status</th>
                <th>Startet</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {h.data.rows.map((r) => (
                <tr key={r.id}>
                  <td style={{ maxWidth: 280 }}>
                    <div style={{ whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>{r.title ?? r.itemId}</div>
                  </td>
                  <td>{r.username}</td>
                  <td className="a-muted">
                    {r.device}
                    {r.remote && (
                      <>
                        {' '}
                        <APill tone="blue">Utenfra</APill>
                      </>
                    )}
                  </td>
                  <td>
                    <APill tone={METHOD_TONE[r.method]}>{METHOD_LABEL[r.method]}</APill>
                  </td>
                  <td className="num">
                    {fmtDuration(r.watchSec)} <span className="a-faint">/ {fmtDuration(r.duration)}</span>
                  </td>
                  <td>
                    <APill tone={r.status === 'completed' ? 'green' : undefined}>{r.status === 'completed' ? 'Fullført' : 'Delvis'}</APill>
                  </td>
                  <td className="a-muted" style={{ whiteSpace: 'nowrap' }}>
                    {formatDateTime(r.startedAt)}
                  </td>
                  <td>
                    <div className="a-actions">
                      <button className="a-link" onClick={() => setOpen({ row: r, tab: 'logg' })}>
                        Detaljer
                      </button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          <div className="a-pager">
            <span className="num">
              {offset + 1}–{Math.min(offset + LIMIT, h.data.total)} av {h.data.total}
            </span>
            <span style={{ display: 'flex', gap: 8 }}>
              <Button size="sm" disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - LIMIT))}>
                Forrige
              </Button>
              <Button size="sm" disabled={offset + LIMIT >= h.data.total} onClick={() => setOffset(offset + LIMIT)}>
                Neste
              </Button>
            </span>
          </div>
        </div>
      )}
      {open && <HistoryDrawer row={open.row} tab={open.tab} onClose={() => setOpen(null)} />}
    </Page>
  );
}

function HistoryDrawer({ row, tab, onClose }: { row: HistoryRow; tab: 'logg' | 'ffmpeg'; onClose: () => void }) {
  const [t, setT] = useState(tab);
  const [entry, setEntry] = useState<(HistoryRow & { ffmpegLog: string | null }) | null>(null);
  const [err, setErr] = useState<unknown>(null);
  useEffect(() => {
    admin.historyEntry(row.id).then(setEntry, setErr);
  }, [row.id]);
  const END: Record<string, string> = { stop: 'Spilleren ble lukket', closed: 'Spilleren ble lukket', idle: 'Ingen kontakt på 5 min', restart: 'Byttet kvalitet eller lydspor', admin: 'Stoppet av administrator' };
  return (
    <Drawer title={row.title ?? 'Avspilling'} onClose={onClose} wide={t === 'ffmpeg'}>
      {row.hasLog && (
        <Seg
          label="Visning"
          value={t}
          onChange={setT}
          options={[
            { value: 'logg', label: 'Detaljer' },
            { value: 'ffmpeg', label: 'FFmpeg-logg' },
          ]}
        />
      )}
      {err != null ? (
        <ErrorBox error={err} />
      ) : !entry ? (
        <Loading />
      ) : t === 'logg' ? (
        <dl className="a-kv">
          <dt>Bruker</dt>
          <dd>{entry.username}</dd>
          <dt>Enhet</dt>
          <dd>
            {entry.device}
            {entry.ip ? <span className="mono a-muted"> · {entry.ip}</span> : null}
          </dd>
          <dt>Metode</dt>
          <dd>
            {METHOD_LABEL[entry.method]} {entry.quality && <APill mono>{entry.quality}</APill>}
          </dd>
          <dt>Motor</dt>
          <dd>{entry.engine === 'jellyfin' ? 'Jellyfin' : 'Innebygd'}</dd>
          <dt>Startet</dt>
          <dd>{formatDateTime(entry.startedAt)}</dd>
          <dt>Avsluttet</dt>
          <dd>
            {formatDateTime(entry.endedAt)} <span className="a-muted">({fmtAgo(entry.endedAt)})</span>
          </dd>
          <dt>Sett</dt>
          <dd className="num">
            {fmtDuration(entry.watchSec)} av {fmtDuration(entry.duration)}
          </dd>
          <dt>Siste posisjon</dt>
          <dd className="num">{fmtDuration(entry.position)}</dd>
          <dt>Status</dt>
          <dd>{entry.status === 'completed' ? 'Fullført (merket som sett)' : 'Delvis'}</dd>
          <dt>Avslutning</dt>
          <dd>{END[entry.endReason ?? ''] ?? entry.endReason ?? '–'}</dd>
          <dt>Element</dt>
          <dd>
            <Link className="a-link" to={`/item/${entry.itemId}`}>
              Åpne
            </Link>
          </dd>
        </dl>
      ) : entry.ffmpegLog ? (
        <pre className="a-pre">{entry.ffmpegLog}</pre>
      ) : (
        <Empty title="Ingen ffmpeg-logg">Direkte avspilling og Jellyfin-økter har ingen logg i Skjold.</Empty>
      )}
    </Drawer>
  );
}

/* ───────────────────────────── Forespørsler */
const REQ: Record<RequestStatus, { label: string; tone?: 'gold' | 'green' | 'amber' | 'red' | 'blue' }> = {
  pending: { label: 'Venter', tone: 'amber' },
  approved: { label: 'Godkjent', tone: 'blue' },
  declined: { label: 'Avslått', tone: 'red' },
  done: { label: 'Ferdig', tone: 'green' },
  failed: { label: 'Feilet', tone: 'red' },
};

export function RequestsPage() {
  const { system } = useAuth();
  const notify = useToast();
  const [filter, setFilter] = useState<'pending' | 'approved' | 'declined' | 'all'>('pending');
  const status = filter === 'all' ? undefined : filter === 'approved' ? 'approved,done,failed' : filter;
  const r = usePoll(() => arrApi.requests({ status }), 15_000, [status]);
  const counts = usePoll(() => arrApi.requests({ status: 'pending' }), 15_000);
  const [busy, setBusy] = useState<string | null>(null);
  const arrOn = !!(system?.arr?.sonarr || system?.arr?.radarr);

  const act = async (req: ArrRequest, what: 'approve' | 'decline' | 'delete') => {
    let message: string | undefined;
    if (what === 'decline') {
      const m = window.prompt(`Avslå «${req.title}»? Du kan legge ved en melding til ${req.username}:`, '');
      if (m === null) return;
      message = m.trim() || undefined;
    }
    if (what === 'delete' && !window.confirm(`Slette forespørselen om «${req.title}»?`)) return;
    setBusy(req.id);
    try {
      if (what === 'approve') {
        const out = await arrApi.approve(req.id);
        notify(out.status === 'failed' ? out.message ?? 'Kunne ikke starte nedlastingen' : `«${req.title}» er godkjent og lastes ned`, out.status === 'failed' ? 'error' : 'success');
      } else if (what === 'decline') {
        await arrApi.decline(req.id, message);
        notify('Forespørselen er avslått', 'success');
      } else {
        await arrApi.withdraw(req.id);
      }
      void r.reload();
      void counts.reload();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const pending = counts.data?.length ?? 0;
  return (
    <Page
      title="Forespørsler"
      description="Filmer og serier brukerne har bedt om. Godkjente forespørsler sendes til Sonarr eller Radarr med en gang."
      actions={
        <ButtonLink to="/settings/server/nedlastere" icon="settings">
          Nedlastere
        </ButtonLink>
      }
    >
      {!arrOn && (
        <Section>
          <div className="arow">
            <div className="arow__text">
              <div className="arow__label">Sonarr og Radarr er ikke satt opp</div>
              <div className="arow__help">Koble dem til for at brukerne skal kunne be om filmer og serier.</div>
            </div>
            <div className="arow__control">
              <ButtonLink variant="primary" to="/settings/server/nedlastere">
                Sett opp
              </ButtonLink>
            </div>
          </div>
        </Section>
      )}
      <div className="a-filters">
        <Seg
          label="Vis"
          value={filter}
          onChange={setFilter}
          options={[
            { value: 'pending', label: <>Ventende{pending ? <span className="a-count">{pending}</span> : null}</> },
            { value: 'approved', label: 'Godkjent' },
            { value: 'declined', label: 'Avslått' },
            { value: 'all', label: 'Alle' },
          ]}
        />
      </div>
      {r.error && !r.data ? (
        <ErrorBox error={r.error} onRetry={r.reload} />
      ) : !r.data ? (
        <Loading />
      ) : r.data.length === 0 ? (
        <div className="agroup">
          <Empty title={filter === 'pending' ? 'Ingen ventende forespørsler' : 'Ingen forespørsler'}>
            <div className="a-muted">Brukere ber om innhold fra «Søk og last ned».</div>
          </Empty>
        </div>
      ) : (
        <div className="agroup">
          {r.data.map((x) => {
            const st = REQ[x.status];
            return (
              <div key={x.id} className="arow arow--media">
                <span className="sposter">{x.posterUrl && <img src={imageUrl(x.posterUrl) ?? undefined} alt="" loading="lazy" onError={(e) => (e.currentTarget.style.visibility = 'hidden')} />}</span>
                <div className="arow__text">
                  <div className="arow__label">
                    {x.title}
                    {x.year ? <span className="a-faint">({x.year})</span> : null}
                    <APill tone={st.tone}>{st.label}</APill>
                  </div>
                  <div className="arow__help">
                    {x.kind === 'movie' ? 'Film' : 'Serie'} · {x.summary} · {x.username}, {fmtAgo(x.createdAt)}
                    {(x.message || x.decidedBy) && <div className="a-faint">{x.message ?? `av ${x.decidedBy}`}</div>}
                  </div>
                </div>
                <div className="arow__control">
                  {(x.status === 'pending' || x.status === 'failed' || x.status === 'declined') && (
                    <Button size="sm" variant="primary" icon="check" disabled={busy === x.id || !arrOn} onClick={() => void act(x, 'approve')}>
                      {x.status === 'failed' ? 'Prøv igjen' : 'Godkjenn'}
                    </Button>
                  )}
                  {x.status === 'pending' && (
                    <Button size="sm" disabled={busy === x.id} onClick={() => void act(x, 'decline')}>
                      Avslå
                    </Button>
                  )}
                  <Button size="sm" variant="ghost" iconOnly icon="trash" aria-label={`Slett forespørselen om ${x.title}`} disabled={busy === x.id} onClick={() => void act(x, 'delete')} />
                </div>
              </div>
            );
          })}
        </div>
      )}
    </Page>
  );
}

/* ───────────────────────────── Logger og varsler */
const SOURCE: Record<string, string> = { scan: 'Skanning', task: 'Oppgave', ffmpeg: 'ffmpeg', cloud: 'Skjold Cloud', jellyfin: 'Jellyfin', maintenance: 'Vedlikehold', metadata: 'Metadata', server: 'Server' };

export function LogsPage() {
  const [params, setParams] = useSearchParams();
  const view = params.get('vis') === 'serverlogg' ? 'serverlogg' : 'varsler';
  return (
    <Page
      title="Logger og varsler"
      description="Feil og advarsler fra skanninger, oppgaver, ffmpeg, Skjold Cloud og Jellyfin – og hele serverloggen."
      actions={
        <Seg
          label="Vis"
          value={view}
          onChange={(v) => setParams(v === 'serverlogg' ? { vis: 'serverlogg' } : {}, { replace: true })}
          options={[
            { value: 'varsler', label: 'Varsler' },
            { value: 'serverlogg', label: 'Serverlogg' },
          ]}
        />
      }
    >
      {view === 'varsler' ? <Alerts /> : <ServerLog />}
    </Page>
  );
}

function Alerts() {
  const [level, setLevel] = useState<string>('');
  const a = usePoll(() => admin.alerts(level || undefined), 15_000, [level]);
  const notify = useToast();
  const items = useMemo(() => a.data?.alerts ?? [], [a.data]);
  return (
    <>
      <div className="a-filters">
        <Seg
          label="Nivå"
          value={level || 'all'}
          onChange={(v) => setLevel(v === 'all' ? '' : v)}
          options={[
            { value: 'all', label: 'Alle' },
            { value: 'error', label: <>Feil<span className="num">{a.data?.errors ?? 0}</span></> },
            { value: 'warning', label: <>Advarsler<span className="num">{a.data?.warnings ?? 0}</span></> },
          ]}
        />
        <span className="a-faint" style={{ fontSize: 12 }}>
          Tallene gjelder siste 24 timer
        </span>
        <span style={{ marginLeft: 'auto' }}>
          <Button size="sm" variant="ghost" disabled={!items.length} onClick={() => admin.clearAlerts().then(() => (notify('Varslene er fjernet', 'success'), a.reload()), (e) => notify(errorMessage(e), 'error'))}>
            Fjern alle
          </Button>
        </span>
      </div>
      {a.error && !a.data ? (
        <ErrorBox error={a.error} onRetry={a.reload} />
      ) : !a.data ? (
        <Loading />
      ) : items.length === 0 ? (
        <div className="agroup">
          <Empty title="Ingen varsler">Alt ser bra ut.</Empty>
        </div>
      ) : (
        <div className="agroup">
          {items.map((x) => (
            <div key={x.id} className="arow arow--media">
              <Dot tone={x.level === 'error' ? 'red' : 'amber'} />
              <div className="arow__text">
                <div className="arow__label" style={{ fontWeight: 400 }}>
                  {x.message}
                  {x.count > 1 && <span className="num a-faint">×{x.count}</span>}
                </div>
                <div className="arow__help">
                  {x.level === 'error' ? 'Feil' : 'Advarsel'} · {SOURCE[x.source] ?? x.source} · {formatDateTime(x.lastAt)}
                </div>
              </div>
            </div>
          ))}
        </div>
      )}
    </>
  );
}

function ServerLog() {
  const [level, setLevel] = useState<'debug' | 'info' | 'warn' | 'error'>('info');
  const [q, setQ] = useState('');
  const [lines, setLines] = useState<LogLine[]>([]);
  const [follow, setFollow] = useState(true);
  const last = useRef(0);
  const box = useRef<HTMLDivElement>(null);
  const [err, setErr] = useState<unknown>(null);
  useEffect(() => {
    last.current = 0;
    setLines([]);
    let stop = false;
    const load = async () => {
      try {
        const r = await admin.logs({ level, q: q || undefined, after: last.current || undefined });
        if (stop) return;
        last.current = r.lastSeq;
        if (r.lines.length) setLines((l) => [...l, ...r.lines].slice(-1500));
        setErr(null);
      } catch (e) {
        setErr(e);
      }
    };
    void load();
    const t = window.setInterval(load, 2500);
    return () => {
      stop = true;
      window.clearInterval(t);
    };
  }, [level, q]);
  useEffect(() => {
    if (follow && box.current) box.current.scrollTop = box.current.scrollHeight;
  }, [lines, follow]);
  const download = () => {
    const blob = new Blob([lines.map((l) => `${l.time} ${l.level.toUpperCase()} [${l.source}] ${l.msg}`).join('\n')], { type: 'text/plain' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `skjold-logg-${new Date().toISOString().slice(0, 19)}.txt`;
    a.click();
  };
  return (
    <>
      <div className="a-filters">
        <Select
          label="Nivå"
          value={level}
          onChange={setLevel}
          options={[
            { value: 'debug', label: 'Alt' },
            { value: 'info', label: 'Info og over' },
            { value: 'warn', label: 'Advarsler og feil' },
            { value: 'error', label: 'Bare feil' },
          ]}
        />
        <TextField label="Filtrer loggen" value={q} onChange={setQ} placeholder="Filtrer …" />
        <label className="a-inline">
          <Toggle checked={follow} onChange={setFollow} label="Følg med" /> Følg med
        </label>
        <span style={{ marginLeft: 'auto' }}>
          <Button size="sm" icon="download" onClick={download}>
            Last ned
          </Button>
        </span>
      </div>
      {err != null && !lines.length ? (
        <ErrorBox error={err} />
      ) : (
        <div className="a-log" ref={box} role="log" aria-live="off">
          {lines.length === 0 && <div className="a-empty">Ingen linjer ennå</div>}
          {lines.map((l) => (
            <div key={l.seq} className="a-log__line">
              <span className="a-faint">{formatTimeOfDay(l.time)}</span>
              <span className={`a-log__lvl--${l.level}`}>{l.level.toUpperCase()}</span>
              <span className="a-muted">{l.source}</span>
              <span>{l.msg}</span>
            </div>
          ))}
        </div>
      )}
    </>
  );
}
