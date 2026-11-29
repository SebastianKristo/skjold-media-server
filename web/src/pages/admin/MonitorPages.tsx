// OVERVÅK: Dashbord, Aktivitet, Logger › Serverlogg / Varsler / Oppgaver.
import { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { imageUrl } from '../../api/client';
import { api } from '../../api/endpoints';
import { admin, type LiveSession, type LogLine, type RangeId } from '../../api/admin';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { readLocal, writeLocal } from '../../utils/storage';
import { formatDateTime, formatTimeOfDay, useWebPrefs } from '../../utils/webPrefs';
import { TasksPanel } from '../settings/TasksPanel';
import { AIcon, APill, Dot, Empty, ErrorBox, fmtAgo, fmtBytes, fmtClock, fmtDuration, LineChart, Loading, METHOD_LABEL, METHOD_TONE, PageHeader, Seg, usePoll } from './ui';

/* ───────────────────────────── Dashbord */
export function DashboardPage() {
  const o = usePoll(() => admin.overview(), 10_000);
  const [range, setRange] = useState<RangeId>(() => readLocal('skjold.admin.range', '24h'));
  const m = usePoll(() => admin.metrics(range), 60_000, [range]);
  const [dismissed, setDismissed] = useState<string[]>(() => readLocal('skjold.admin.dismissed', []));
  const [, tick] = useState(0);
  const notify = useToast();
  useWebPrefs();
  useEffect(() => {
    const t = window.setInterval(() => tick((x) => x + 1), 15_000);
    return () => window.clearInterval(t);
  }, []);

  const d = o.data;
  const attention = d?.attention.filter((a) => !dismissed.includes(a.id)) ?? [];
  const dismiss = (id: string) => {
    const next = [...dismissed, id];
    setDismissed(next);
    writeLocal('skjold.admin.dismissed', next);
  };
  const scanAll = () =>
    admin.scanAll().then(
      () => notify('Skanner alle biblioteker', 'success'),
      (e: unknown) => notify(errorMessage(e), 'error'),
    );
  const fmtT = (iso: string) => {
    const dt = new Date(iso);
    return range === '1h' || range === '24h' ? formatTimeOfDay(dt) : dt.toLocaleDateString('nb-NO', { day: 'numeric', month: 'short' });
  };
  const updated = o.at ? (Date.now() - o.at < 60_000 ? 'Oppdatert for under ett minutt siden' : `Oppdatert ${fmtAgo(new Date(o.at).toISOString())}`) : '';

  return (
    <>
      <PageHeader
        title="Dashbord"
        description="Status for serveren, det som spilles nå og trafikken ut."
        actions={
          <>
            <span className="a-updated">{updated}</span>
            <button className="abtn" onClick={() => void o.reload()}>
              <AIcon name="refresh" size={15} /> Oppdater
            </button>
            <button className="abtn abtn--primary" onClick={scanAll}>
              <AIcon name="scan" size={15} /> Skann alle biblioteker
            </button>
          </>
        }
      />
      {o.error && !d ? (
        <ErrorBox error={o.error} onRetry={o.reload} />
      ) : !d ? (
        <Loading />
      ) : (
        <>
          {attention.length > 0 && (
            <section className="a-attn" aria-label="Trenger oppmerksomhet">
              <div className="a-attn__head">
                <AIcon name="alert" /> Trenger oppmerksomhet <span className="num">({attention.length})</span>
              </div>
              {attention.map((a) => (
                <div key={a.id} className="a-attn__item">
                  <Dot tone={a.level === 'error' ? 'red' : 'amber'} />
                  <div>
                    <div className="a-attn__title">{a.title}</div>
                    <div className="a-attn__text">{a.text}</div>
                  </div>
                  <Link className="a-link" to={a.href}>
                    {a.action} →
                  </Link>
                  <button className="abtn abtn--icon abtn--ghost abtn--sm" aria-label={`Skjul «${a.title}»`} onClick={() => dismiss(a.id)}>
                    <AIcon name="close" size={14} />
                  </button>
                </div>
              ))}
            </section>
          )}

          <div className="a-stats">
            <Stat label="Aktive strømmer" value={d.stats.activeStreams} sub={d.stats.transcodes ? `${d.stats.transcodes} transkoder` : 'ingen transkoding'} />
            <Stat label="Utgående nå" value={d.stats.outMbps.toLocaleString('nb-NO')} unit="Mbps" sub="HLS, direkte og nedlasting" />
            <Stat label="Profiler · 24 t" value={d.stats.profiles24h} unit={`/ ${d.stats.users}`} sub="har spilt noe" />
            <Stat label="Filmer" value={d.stats.movies.toLocaleString('nb-NO')} sub={`${d.stats.movieFiles.toLocaleString('nb-NO')} filer`} />
            <Stat label="Serier" value={d.stats.shows.toLocaleString('nb-NO')} sub={`${d.stats.episodes.toLocaleString('nb-NO')} episoder`} />
            <Stat
              label="Lagring"
              value={d.stats.storage.totalBytes ? fmtBytes(d.stats.storage.totalBytes - d.stats.storage.freeBytes).split(' ')[0]! : '–'}
              unit={d.stats.storage.totalBytes ? fmtBytes(d.stats.storage.totalBytes - d.stats.storage.freeBytes).split(' ')[1] : undefined}
              sub={[
                d.stats.storage.totalBytes ? `av ${fmtBytes(d.stats.storage.totalBytes)}` : null,
                d.stats.storage.mediaBytes != null ? `${fmtBytes(d.stats.storage.mediaBytes)} i ${d.stats.files.toLocaleString('nb-NO')} filer` : `${d.stats.files.toLocaleString('nb-NO')} filer`,
              ].filter(Boolean).join(' · ')}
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
                <>
                  <span title={`Skjold bruker ${d.system.load.processCpuPct.toLocaleString('nb-NO')} % CPU · last ${d.system.load.loadPct.toLocaleString('nb-NO')} % av ${d.system.load.cores} kjerner`} style={{ display: 'inline-flex', gap: 7, alignItems: 'center' }}>
                    <AIcon name="cpu" size={14} /> {d.system.hardware === 'none' ? 'CPU (libx264)' : `${d.system.hardware.toUpperCase()}${d.system.hwEncoding ? '' : ' · dekoding'}`}
                  </span>
                </>
              }
            />
            <StripItem
              label="Feil · 24 t"
              value={
                <Link to="/admin/logger/varsler" className="a-link" style={{ color: d.system.errors24h ? 'var(--a-red)' : 'var(--a-text)' }}>
                  <span className="num">{d.system.errors24h}</span> <span className="a-muted">+ {d.system.warnings24h} advarsler</span>
                </Link>
              }
            />
          </div>

          <section className="a-section">
            <div className="a-section__title">
              <h2>Spilles nå</h2>
              <span>
                <Link className="a-link" to="/admin/aktivitet">
                  Aktivitet →
                </Link>
              </span>
            </div>
            <div className="agroup">
              {d.sessions.length === 0 ? <Empty title="Ingenting spilles akkurat nå" /> : d.sessions.map((s) => <SessionRow key={s.id} s={s} onStopped={o.reload} />)}
            </div>
          </section>

          <div className="a-section__title">
            <h2>Aktivitet over tid</h2>
            <Seg value={range} onChange={(r) => (setRange(r), writeLocal('skjold.admin.range', r))} options={[{ value: '1h', label: '1 t' }, { value: '24h', label: '24 t' }, { value: '7d', label: '7 d' }, { value: '30d', label: '30 d' }]} />
          </div>
          <div className="a-grid2">
            <div className="a-card">
              <div className="a-card__head">
                <h3>Avspillingsaktivitet</h3>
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
        </>
      )}
    </>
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

export function SessionRow({ s, onStopped }: { s: LiveSession; onStopped: () => void }) {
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
      <button className="abtn abtn--sm abtn--danger" onClick={stop} disabled={busy}>
        <AIcon name="stop" size={13} /> Stopp
      </button>
    </div>
  );
}

/* ───────────────────────────── Aktivitet */
export function ActivityPage() {
  const s = usePoll(() => admin.sessions(), 3000);
  const t = usePoll(() => api.tasks(), 3000);
  const running = t.data?.filter((x) => x.status === 'running' || x.status === 'queued') ?? [];
  return (
    <>
      <PageHeader title="Aktivitet" description="Det som spilles og kjører på serveren akkurat nå. Oppdateres automatisk." actions={<button className="abtn" onClick={() => void s.reload()}><AIcon name="refresh" size={15} /> Oppdater</button>} />
      <section className="a-section">
        <div className="a-section__title">
          <h2>Spilles nå</h2>
          <span className="num">{s.data?.length ?? 0}</span>
        </div>
        <div className="agroup">
          {s.error && !s.data ? <Empty title="Kunne ikke hente øktene">{errorMessage(s.error)}</Empty> : !s.data ? <Loading /> : s.data.length === 0 ? <Empty title="Ingenting spilles akkurat nå" /> : s.data.map((x) => <SessionRow key={x.id} s={x} onStopped={s.reload} />)}
        </div>
      </section>
      <section className="a-section">
        <div className="a-section__title">
          <h2>Bakgrunnsoppgaver</h2>
          <span>
            <Link className="a-link" to="/admin/logger/oppgaver">
              Alle oppgaver →
            </Link>
          </span>
        </div>
        <div className="agroup">
          {running.length === 0 ? (
            <Empty title="Ingen oppgaver kjører" />
          ) : (
            running.map((x) => (
              <div key={x.id} className="arow">
                <div>
                  <div className="arow__label">{x.title}</div>
                  <div className="a-progress">
                    <span style={{ width: `${Math.round(x.progress * 100)}%` }} />
                  </div>
                </div>
                <div className="arow__control">
                  <span className="num a-muted">{x.status === 'queued' ? 'I kø' : `${Math.round(x.progress * 100)} %`}</span>
                </div>
              </div>
            ))
          )}
        </div>
      </section>
    </>
  );
}

/* ───────────────────────────── Logger › Serverlogg */
export function LogsPage() {
  const [level, setLevel] = useState('info');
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
  return (
    <>
      <PageHeader
        title="Serverlogg"
        crumb="Logger"
        description="De siste 2 000 linjene fra serveren (holdes i minnet). Følger med automatisk."
        actions={
          <button className="abtn" onClick={() => {
            const blob = new Blob([lines.map((l) => `${l.time} ${l.level.toUpperCase()} [${l.source}] ${l.msg}`).join('\n')], { type: 'text/plain' });
            const a = document.createElement('a');
            a.href = URL.createObjectURL(blob);
            a.download = `skjold-logg-${new Date().toISOString().slice(0, 19)}.txt`;
            a.click();
          }}>
            Last ned
          </button>
        }
      />
      <div className="a-filters">
        {(['debug', 'info', 'warn', 'error'] as const).map((l) => (
          <button key={l} className={`a-fpill ${level === l ? 'is-on' : ''}`} onClick={() => setLevel(l)}>
            {{ debug: 'Alt', info: 'Info og over', warn: 'Advarsler og feil', error: 'Bare feil' }[l]}
          </button>
        ))}
        <input className="ainput" style={{ height: 32 }} placeholder="Filtrer …" aria-label="Filtrer loggen" value={q} onChange={(e) => setQ(e.target.value)} />
        <label className="a-muted" style={{ display: 'flex', gap: 6, alignItems: 'center', fontSize: 12.5, marginLeft: 'auto' }}>
          <input type="checkbox" checked={follow} onChange={(e) => setFollow(e.target.checked)} /> Følg med
        </label>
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

/* ───────────────────────────── Logger › Varsler */
const SOURCE: Record<string, string> = { scan: 'Skanning', task: 'Oppgave', ffmpeg: 'ffmpeg', cloud: 'Skjold Cloud', jellyfin: 'Jellyfin', maintenance: 'Vedlikehold', metadata: 'Metadata', server: 'Server' };

export function AlertsPage() {
  const [level, setLevel] = useState<string>('');
  const a = usePoll(() => admin.alerts(level || undefined), 15_000, [level]);
  const notify = useToast();
  const navigate = useNavigate();
  const items = useMemo(() => a.data?.alerts ?? [], [a.data]);
  return (
    <>
      <PageHeader
        title="Varsler"
        crumb="Logger"
        description="Feil og advarsler: feilede skanninger og oppgaver, ffmpeg-feil, Skjold Cloud og Jellyfin."
        actions={
          <>
            <button className="abtn" onClick={() => navigate('/admin/logger/serverlogg')}>Serverlogg</button>
            <button className="abtn" disabled={!items.length} onClick={() => admin.clearAlerts().then(() => (notify('Varslene er fjernet', 'success'), a.reload()), (e) => notify(errorMessage(e), 'error'))}>
              Fjern alle
            </button>
          </>
        }
      />
      <div className="a-filters">
        <button className={`a-fpill ${level === '' ? 'is-on' : ''}`} onClick={() => setLevel('')}>Alle</button>
        <button className={`a-fpill ${level === 'error' ? 'is-on' : ''}`} onClick={() => setLevel('error')}>Feil · {a.data?.errors ?? 0}</button>
        <button className={`a-fpill ${level === 'warning' ? 'is-on' : ''}`} onClick={() => setLevel('warning')}>Advarsler · {a.data?.warnings ?? 0}</button>
        <span className="a-faint" style={{ fontSize: 12 }}>Tallene gjelder siste 24 timer</span>
      </div>
      {a.error && !a.data ? (
        <ErrorBox error={a.error} onRetry={a.reload} />
      ) : !a.data ? (
        <Loading />
      ) : items.length === 0 ? (
        <div className="agroup"><Empty title="Ingen varsler">Alt ser bra ut.</Empty></div>
      ) : (
        <div className="atable-wrap">
          <table className="atable">
            <thead>
              <tr>
                <th>Nivå</th>
                <th>Kilde</th>
                <th>Melding</th>
                <th>Sist</th>
              </tr>
            </thead>
            <tbody>
              {items.map((x) => (
                <tr key={x.id}>
                  <td>
                    <APill tone={x.level === 'error' ? 'red' : 'amber'}>{x.level === 'error' ? 'Feil' : 'Advarsel'}</APill>
                  </td>
                  <td className="a-muted">{SOURCE[x.source] ?? x.source}</td>
                  <td>
                    {x.message}
                    {x.count > 1 && <span className="num a-faint"> ×{x.count}</span>}
                  </td>
                  <td className="num a-muted" style={{ whiteSpace: 'nowrap' }}>{formatDateTime(x.lastAt)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

/* ───────────────────────────── Logger › Oppgaver */
export function TasksPage() {
  return (
    <>
      <PageHeader title="Oppgaver" crumb="Logger" description="Skanninger, analyser, vedlikehold og konvertering for nedlasting." />
      <TasksPanel />
    </>
  );
}
