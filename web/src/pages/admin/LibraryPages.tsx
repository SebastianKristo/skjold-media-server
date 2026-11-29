// ADMINISTRER: Biblioteker (table + health cards), Samlinger, Undertekstfiler, Avspilling › Historikk / Hopp-over-markører,
// Nedlastinger › Forberedte filer.
import { useEffect, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { api } from '../../api/endpoints';
import { imageUrl } from '../../api/client';
import { admin, type AdminLibrary, type HealthItem, type HistoryRow } from '../../api/admin';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { languageName } from '../../utils/format';
import { formatDateTime } from '../../utils/webPrefs';
import { FolderBrowser } from '../settings/FolderBrowser';
import {
  AIcon, APill, Dot, Drawer, Empty, ErrorBox, fmtAgo, fmtBytes, fmtDuration, Loading, METHOD_LABEL, METHOD_TONE, PageHeader, Section, Select, Sheet, Switch, TextInput,
  usePoll, useSettingsForm, Row,
} from './ui';

/* ───────────────────────────── Biblioteker */
export function LibrariesPage() {
  const l = usePoll(() => admin.libraries(), 15_000);
  const h = usePoll(() => admin.libraryHealth(), 0);
  const f = useSettingsForm();
  const notify = useToast();
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const [edit, setEdit] = useState<AdminLibrary | 'new' | null>(null);
  const [drawer, setDrawer] = useState<'umatchede' | 'matcher' | 'feilsoking' | null>(() => (params.get('vis') as 'umatchede') ?? null);
  const [dragId, setDragId] = useState<string | null>(null);
  const [overId, setOverId] = useState<string | null>(null);
  const libs = l.data?.libraries ?? [];
  const jf = l.data?.engine === 'jellyfin';

  const act = (p: Promise<unknown>, ok: string) => p.then(() => (notify(ok, 'success'), void l.reload()), (e) => notify(errorMessage(e), 'error'));
  const reorder = (from: string, to: string) => {
    if (from === to) return;
    const ids = libs.map((x) => x.id);
    const a = ids.indexOf(from);
    const b = ids.indexOf(to);
    ids.splice(a, 1);
    ids.splice(b, 0, from);
    l.setData((d) => (d ? { ...d, libraries: ids.map((i) => libs.find((x) => x.id === i)!) } : d));
    admin.patchSettings({ libraryOrder: ids }).then(() => notify('Rekkefølgen er lagret', 'success'), (e) => notify(errorMessage(e), 'error'));
  };
  const monitorPill = (x: AdminLibrary) => {
    const ms = x.monitors;
    if (!ms.length) return null;
    const bad = ms.find((m) => m.status === 'unsupported' || m.status === 'error');
    if (bad) return <span title={bad.message ?? ''}><APill tone="amber">Overvåking: {bad.status === 'error' ? 'feil' : 'filsystemet støttes ikke'}</APill></span>;
    if (ms.every((m) => m.status === 'active')) return <APill tone="green">Overvåking: aktiv</APill>;
    return <APill>Overvåking: av</APill>;
  };

  return (
    <>
      <PageHeader
        title="Biblioteker"
        description="Mapper, skanning og overvåking. Dra i håndtaket for å endre rekkefølgen i menyen."
        actions={
          <>
            <button className="abtn" onClick={() => act(admin.scanAll(), 'Skanner alle biblioteker')}>
              <AIcon name="scan" size={15} /> Skann alle
            </button>
            <button className="abtn" onClick={() => act(admin.catalogMaintenance(), 'Katalogvedlikehold er startet')} title="Tømmer papirkurven, rydder bufferen og optimaliserer databasen">
              <AIcon name="wand" size={15} /> Katalogvedlikehold
            </button>
            <button className="abtn abtn--primary" onClick={() => setEdit('new')}>
              <AIcon name="plus" size={15} /> Legg til bibliotek
            </button>
          </>
        }
      />
      {l.error && !l.data ? (
        <ErrorBox error={l.error} onRetry={l.reload} />
      ) : !l.data ? (
        <Loading />
      ) : libs.length === 0 ? (
        <div className="agroup">
          <Empty title="Ingen biblioteker ennå">Legg til en mappe med filmer eller serier for å komme i gang.</Empty>
        </div>
      ) : (
        <div className="atable-wrap">
          <table className="atable">
            <thead>
              <tr>
                <th style={{ width: 30 }} aria-label="Rekkefølge" />
                <th>Navn</th>
                <th>Stier</th>
                <th>Type</th>
                <th>Status</th>
                <th>Sist skannet</th>
                <th style={{ textAlign: 'right' }}>Handlinger</th>
              </tr>
            </thead>
            <tbody>
              {libs.map((x) => (
                <tr
                  key={x.id}
                  className={`${dragId === x.id ? 'is-dragging' : ''} ${overId === x.id && dragId !== x.id ? 'is-over' : ''}`}
                  onDragOver={(e) => {
                    e.preventDefault();
                    setOverId(x.id);
                  }}
                  onDrop={() => {
                    if (dragId) reorder(dragId, x.id);
                    setDragId(null);
                    setOverId(null);
                  }}
                >
                  <td>
                    <button className="a-drag" draggable onDragStart={() => setDragId(x.id)} onDragEnd={() => (setDragId(null), setOverId(null))} aria-label={`Flytt ${x.name}`}>
                      <AIcon name="drag" />
                    </button>
                  </td>
                  <td>
                    <div style={{ fontWeight: 500 }}>{x.name}</div>
                    <div className="a-faint num" style={{ fontSize: 12 }}>
                      {x.itemCount.toLocaleString('nb-NO')} {x.type === 'shows' ? 'serier' : 'filmer'}
                      {x.files != null && ` · ${x.files.toLocaleString('nb-NO')} filer`}
                      {x.sizeBytes ? ` · ${fmtBytes(x.sizeBytes)}` : ''}
                    </div>
                  </td>
                  <td className="a-paths">
                    {x.paths.map((p) => (
                      <div key={p}>{p}</div>
                    ))}
                  </td>
                  <td>
                    <APill tone="gold">{x.type === 'shows' ? 'Serier' : 'Filmer'}</APill>
                  </td>
                  <td>
                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                      <APill tone="green">
                        <Dot tone="green" /> Aktivert
                      </APill>
                      {monitorPill(x)}
                      {x.trash > 0 && <APill tone="amber">{x.trash} i papirkurven</APill>}
                      {x.refreshStatus && x.refreshStatus !== 'Idle' && <APill tone="blue">Skanner</APill>}
                    </div>
                  </td>
                  <td className="a-muted" style={{ whiteSpace: 'nowrap' }}>
                    {x.lastScanAt ? formatDateTime(x.lastScanAt) : jf ? '–' : 'Aldri'}
                  </td>
                  <td>
                    <div className="a-actions">
                      <button className="abtn abtn--icon abtn--sm abtn--ghost" title="Skann" aria-label={`Skann ${x.name}`} onClick={() => act(api.scanLibrary(x.id), `Skanner ${x.name}`)}>
                        <AIcon name="scan" size={15} />
                      </button>
                      <button className="abtn abtn--icon abtn--sm abtn--ghost" title="Oppdater metadata" aria-label={`Oppdater metadata for ${x.name}`} onClick={() => act(admin.refreshLibraryMetadata(x.id), `Oppdaterer metadata for ${x.name}`)}>
                        <AIcon name="refresh" size={15} />
                      </button>
                      <button className="abtn abtn--icon abtn--sm abtn--ghost" title="Analyser (markører og forhåndsvisninger)" aria-label={`Analyser ${x.name}`} onClick={() => act(admin.analyzeLibrary(x.id), `Analyserer ${x.name}`)}>
                        <AIcon name="wand" size={15} />
                      </button>
                      <button className="abtn abtn--icon abtn--sm abtn--ghost" title="Rediger" aria-label={`Rediger ${x.name}`} onClick={() => setEdit(x)}>
                        <AIcon name="edit" size={15} />
                      </button>
                      <button
                        className="abtn abtn--icon abtn--sm abtn--ghost"
                        title="Slett"
                        aria-label={`Slett ${x.name}`}
                        onClick={() => window.confirm(`Slette biblioteket «${x.name}»? Filene på disken røres ikke.`) && act(api.deleteLibrary(x.id), 'Biblioteket er slettet')}
                      >
                        <AIcon name="trash" size={15} />
                      </button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {l.data && !jf && l.data.trash > 0 && (
        <div className="a-card" style={{ marginTop: 12, display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12 }}>
          <span>
            <b className="num">{l.data.trash}</b> {l.data.trash === 1 ? 'fil mangler' : 'filer mangler'} på disken og ligger i papirkurven.
          </span>
          <button className="abtn abtn--sm" onClick={() => act(admin.emptyTrash(), 'Papirkurven er tømt')}>Tøm papirkurven</button>
        </div>
      )}

      <div className="a-cards3">
        <HealthCard n={h.data?.unmatched.count} title="Umatchede elementer" sub="Mangler treff hos TMDB – velg riktig tittel" onClick={() => setDrawer('umatchede')} />
        <HealthCard n={h.data?.pending.count} title="Metadata-matcher" sub={h.data?.pending.tmdb === false ? 'Venter – TMDB-nøkkel mangler' : 'Venter på metadata'} onClick={() => setDrawer('matcher')} />
        <HealthCard n={h.data?.troubleshooting.count} title="Feilsøking" sub="Mapper uten årstall eller id-er" onClick={() => setDrawer('feilsoking')} />
      </div>

      {f.form && (
        <div style={{ marginTop: 24 }}>
          <Section title="Hurtigvalg">
            <Row label="Skann automatisk ved endringer" help="Flere valg under Biblioteker › Innstillinger.">
              <Switch
                checked={f.form.libraryAutoScan}
                onChange={(v) => admin.patchSettings({ libraryAutoScan: v }).then(() => (f.reload(), l.reload(), notify(v ? 'Overvåking er slått på' : 'Overvåking er slått av', 'success')), (e) => notify(errorMessage(e), 'error'))}
                label="Skann automatisk ved endringer"
              />
            </Row>
          </Section>
        </div>
      )}

      {edit && <LibrarySheet lib={edit === 'new' ? null : edit} onClose={() => setEdit(null)} onSaved={() => (setEdit(null), void l.reload())} />}
      {drawer && h.data && (
        <Drawer
          title={drawer === 'umatchede' ? 'Umatchede elementer' : drawer === 'matcher' ? 'Metadata-matcher' : 'Feilsøking'}
          onClose={() => {
            setDrawer(null);
            if (params.get('vis')) setParams({}, { replace: true });
          }}
        >
          {drawer === 'umatchede' && <HealthList items={h.data.unmatched.items} empty="Alle elementer har treff" action={(i) => navigate(`/item/${i.id}?action=identify`)} actionLabel="Fiks treff" />}
          {drawer === 'matcher' && (
            <div className="a-muted">
              {h.data.pending.count > 0
                ? h.data.pending.tmdb === false
                  ? `${h.data.pending.count} elementer venter på metadata. Legg inn en TMDB-nøkkel under Integrasjoner › Leverandører.`
                  : `${h.data.pending.count} elementer venter på metadata. De hentes ved neste skanning eller med «Oppdater metadata».`
                : 'Ingen elementer venter på metadata.'}
              {h.data.pending.tmdb === false && (
                <div style={{ marginTop: 12 }}>
                  <Link className="abtn abtn--sm" to="/admin/integrasjoner/leverandorer">Sett opp TMDB →</Link>
                </div>
              )}
            </div>
          )}
          {drawer === 'feilsoking' && (
            <>
              <p className="a-muted" style={{ margin: 0 }}>
                Mapper uten årstall eller id gir oftere feil treff. Gi dem navn som <span className="mono">Tittel (2019)</span> eller <span className="mono">Tittel (2019) {'{tmdb-12345}'}</span>.
              </p>
              <HealthList items={h.data.troubleshooting.items} empty="Ingen mapper å se på" action={(i) => navigate(`/item/${i.id}?action=identify`)} actionLabel="Fiks treff" />
            </>
          )}
        </Drawer>
      )}
    </>
  );
}

function HealthCard({ n, title, sub, onClick }: { n: number | undefined; title: string; sub: string; onClick: () => void }) {
  return (
    <button className="a-linkcard" onClick={onClick}>
      <div>
        <div className="a-linkcard__n">{n ?? '–'}</div>
        <div className="a-linkcard__t">{title}</div>
        <div className="a-linkcard__s">{sub}</div>
      </div>
      <AIcon name="chevron" />
    </button>
  );
}

function HealthList({ items, empty, action, actionLabel }: { items: HealthItem[]; empty: string; action: (i: HealthItem) => void; actionLabel: string }) {
  if (!items.length) return <Empty title={empty} />;
  return (
    <div className="agroup">
      {items.map((i) => (
        <div key={i.id} className="arow">
          <div>
            <div className="arow__label">
              {i.title} {i.year && <span className="a-faint num">({i.year})</span>} <APill>{i.type === 'show' ? 'Serie' : 'Film'}</APill>
            </div>
            {i.path && <div className="arow__help mono" style={{ fontSize: 11.5 }}>{i.path}</div>}
          </div>
          <div className="arow__control">
            <button className="abtn abtn--sm" onClick={() => action(i)}>
              {actionLabel} →
            </button>
          </div>
        </div>
      ))}
    </div>
  );
}

function LibrarySheet({ lib, onClose, onSaved }: { lib: AdminLibrary | null; onClose: () => void; onSaved: () => void }) {
  const [name, setName] = useState(lib?.name ?? '');
  const [type, setType] = useState<'movies' | 'shows'>(lib?.type ?? 'movies');
  const [paths, setPaths] = useState<string[]>(lib?.paths ?? []);
  const [browse, setBrowse] = useState(false);
  const [busy, setBusy] = useState(false);
  const notify = useToast();
  const save = async () => {
    setBusy(true);
    try {
      if (lib) await api.updateLibrary(lib.id, { name, paths });
      else await api.createLibrary({ name, type, paths });
      notify(lib ? 'Biblioteket er oppdatert' : 'Biblioteket er lagt til – skanning har startet', 'success');
      onSaved();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <>
      <Sheet
        title={lib ? `Rediger ${lib.name}` : 'Legg til bibliotek'}
        onClose={onClose}
        footer={
          <>
            <button className="abtn" onClick={onClose}>Avbryt</button>
            <button className="abtn abtn--primary" disabled={busy || !name.trim() || !paths.length} onClick={() => void save()}>
              {busy ? 'Lagrer …' : lib ? 'Lagre endringer' : 'Legg til'}
            </button>
          </>
        }
      >
        <label className="a-field">
          <span>Navn</span>
          <TextInput label="Navn" value={name} onChange={setName} placeholder="Filmer" />
        </label>
        <label className="a-field">
          <span>Type</span>
          <Select label="Type" disabled={!!lib} value={type} onChange={setType} options={[{ value: 'movies', label: 'Filmer' }, { value: 'shows', label: 'Serier' }]} />
        </label>
        <div className="a-field">
          <span>Mapper</span>
          {paths.map((p) => (
            <div key={p} style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
              <span className="mono" style={{ flex: 1, fontSize: 12.5 }}>{p}</span>
              <button className="abtn abtn--icon abtn--sm abtn--ghost" aria-label={`Fjern ${p}`} onClick={() => setPaths(paths.filter((x) => x !== p))}>
                <AIcon name="close" size={14} />
              </button>
            </div>
          ))}
          <div>
            <button className="abtn abtn--sm" onClick={() => setBrowse(true)}>
              <AIcon name="plus" size={14} /> Legg til mappe
            </button>
          </div>
        </div>
      </Sheet>
      {browse && <FolderBrowser initial={paths[paths.length - 1]} onPick={(p) => (setPaths([...new Set([...paths, p])]), setBrowse(false))} onClose={() => setBrowse(false)} />}
    </>
  );
}

/* ───────────────────────────── Samlinger */
export function CollectionsPage() {
  const c = usePoll(() => admin.collections(), 0);
  const f = useSettingsForm();
  const notify = useToast();
  return (
    <>
      <PageHeader title="Samlinger" crumb="Biblioteker" description="Filmserier som «Ringenes herre» samlet i én flis." />
      {c.error && !c.data ? (
        <ErrorBox error={c.error} onRetry={c.reload} />
      ) : !c.data ? (
        <Loading />
      ) : (
        <>
          <Section>
            <Row label="Lag samlinger automatisk" help="Filmer som hører til samme samling hos TMDB, legges i en samling når biblioteket skannes." disabledReason={c.data.supported ? null : c.data.reason ?? null}>
              <Switch
                disabled={!c.data.supported || !f.form}
                checked={!!f.form?.autoCollections}
                onChange={(v) => admin.patchSettings({ autoCollections: v }).then(() => (f.reload(), notify('Lagret – gjelder fra neste skanning', 'success')), (e) => notify(errorMessage(e), 'error'))}
                label="Lag samlinger automatisk"
              />
            </Row>
          </Section>
          {c.data.supported && (
            <Section title="Samlinger" aside={`${c.data.items.length}`}>
              {c.data.items.length === 0 ? (
                <Empty title="Ingen samlinger ennå" />
              ) : (
                c.data.items.map((x) => (
                  <div key={x.id} className="a-session" style={{ gridTemplateColumns: '40px minmax(0,1fr) auto' }}>
                    {x.posterUrl ? <img className="a-session__thumb" style={{ width: 40, height: 58 }} src={imageUrl(x.posterUrl, 100) ?? undefined} alt="" /> : <span className="a-session__thumb" style={{ width: 40, height: 58 }} />}
                    <div className="a-session__title">{x.name}</div>
                    <span className="num a-muted">{x.count} filmer</span>
                  </div>
                ))
              )}
            </Section>
          )}
        </>
      )}
    </>
  );
}

/* ───────────────────────────── Undertekstfiler */
export function SubtitleFilesPage() {
  const s = usePoll(() => admin.subtitleFiles(), 0);
  const notify = useToast();
  const [filter, setFilter] = useState<'all' | 'downloaded' | 'uploaded' | 'edited'>('all');
  const rows = (s.data ?? []).filter((x) => filter === 'all' || (filter === 'edited' ? x.edited || x.offsetMs !== 0 : x.source === filter));
  const SRC: Record<string, string> = { downloaded: 'Lastet ned', uploaded: 'Lastet opp', embedded: 'Innebygd', external: 'Ved siden av filen' };
  return (
    <>
      <PageHeader title="Undertekstfiler" crumb="Biblioteker" description="Undertekster som er lastet ned, lastet opp eller redigert i Skjold." />
      <div className="a-filters">
        {([['all', 'Alle'], ['downloaded', 'Lastet ned'], ['uploaded', 'Lastet opp'], ['edited', 'Redigert']] as const).map(([v, label]) => (
          <button key={v} className={`a-fpill ${filter === v ? 'is-on' : ''}`} onClick={() => setFilter(v)}>
            {label}
          </button>
        ))}
      </div>
      {s.error && !s.data ? (
        <ErrorBox error={s.error} onRetry={s.reload} />
      ) : !s.data ? (
        <Loading />
      ) : rows.length === 0 ? (
        <div className="agroup"><Empty title="Ingen undertekstfiler" /></div>
      ) : (
        <div className="atable-wrap">
          <table className="atable">
            <thead>
              <tr>
                <th>Tittel</th>
                <th>Språk</th>
                <th>Kilde</th>
                <th>Endringer</th>
                <th>Størrelse</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.id}>
                  <td>
                    <Link className="a-link" to={`/item/${x.itemId}`} style={{ color: 'var(--a-text)' }}>{x.itemTitle ?? x.itemId}</Link>
                    {x.title && <div className="a-faint" style={{ fontSize: 12 }}>{x.title}</div>}
                  </td>
                  <td>{x.language ? languageName(x.language) : '–'}</td>
                  <td>
                    <APill>{SRC[x.source] ?? x.source}</APill> {x.provider && <span className="a-faint">{x.provider}</span>}
                  </td>
                  <td>
                    {x.edited && <APill tone="gold">Redigert</APill>} {x.offsetMs !== 0 && <APill mono>{x.offsetMs > 0 ? '+' : ''}{(x.offsetMs / 1000).toFixed(1)} s</APill>}
                  </td>
                  <td className="num a-muted">{fmtBytes(x.sizeBytes)}</td>
                  <td>
                    <div className="a-actions">
                      <Link className="abtn abtn--sm abtn--ghost" to={`/subtitles/${x.id}/edit`}>Rediger</Link>
                      {(x.edited || x.offsetMs !== 0) && (x.source === 'embedded' || x.source === 'external') ? (
                        <button className="abtn abtn--sm abtn--ghost" onClick={() => api.deleteSubtitle(x.id, true).then(() => (notify('Endringene er fjernet', 'success'), s.reload()), (e) => notify(errorMessage(e), 'error'))}>Tilbakestill</button>
                      ) : (
                        <button className="abtn abtn--sm abtn--danger" onClick={() => window.confirm('Slette undertekstfilen?') && api.deleteSubtitle(x.id).then(() => (notify('Slettet', 'success'), s.reload()), (e) => notify(errorMessage(e), 'error'))}>Slett</button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

/* ───────────────────────────── Avspilling › Hopp-over-markører */
export function MarkersPage() {
  const m = usePoll(() => admin.markers(), 0);
  const notify = useToast();
  const MODE: Record<string, string> = { never: 'Aldri', scheduled: 'Planlagt', scheduledAndAdded: 'Planlagt og ved nye filer' };
  const pct = (a: number, b: number) => (b ? Math.round((a / b) * 100) : 0);
  return (
    <>
      <PageHeader
        title="Hopp-over-markører"
        crumb="Avspilling"
        description="Intro og rulletekst per serie. Markørene brukes til «Hopp over intro», «Neste episode» og fullføring."
        actions={<Link className="abtn" to="/admin/biblioteker/innstillinger?finn=Intromarkører">Innstillinger</Link>}
      />
      {m.error && !m.data ? (
        <ErrorBox error={m.error} onRetry={m.reload} />
      ) : !m.data ? (
        <Loading />
      ) : !m.data.supported ? (
        <div className="agroup">
          <Empty title="Markørene kommer fra Jellyfin">
            <div className="a-muted">{m.data.reason}</div>
            <div className="a-muted" style={{ marginTop: 6 }}>Manuelle markører i Skjold: <span className="num">{m.data.overrides ?? 0}</span></div>
            <Link className="abtn abtn--sm" style={{ marginTop: 12 }} to="/admin/integrasjoner/plugins">Plugins →</Link>
          </Empty>
        </div>
      ) : (
        <>
          <div className="a-filters">
            <APill>Intro: {MODE[m.data.modes.intro]}</APill>
            <APill>Rulletekst: {MODE[m.data.modes.credits]}</APill>
            {m.data.movies && <APill>Filmer med rulletekst: <span className="num">{m.data.movies.credits}/{m.data.movies.total}</span></APill>}
          </div>
          {m.data.shows.length === 0 ? (
            <div className="agroup"><Empty title="Ingen serier ennå" /></div>
          ) : (
            <div className="atable-wrap">
              <table className="atable">
                <thead>
                  <tr>
                    <th>Serie</th>
                    <th>Episoder</th>
                    <th>Intro</th>
                    <th>Rulletekst</th>
                    <th>Manuelle</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {m.data.shows.map((s) => (
                    <tr key={s.id}>
                      <td><Link to={`/item/${s.id}`} className="a-link" style={{ color: 'var(--a-text)' }}>{s.title}</Link></td>
                      <td className="num">{s.episodes}</td>
                      <td><Coverage n={s.intro} total={s.episodes} pct={pct(s.intro, s.episodes)} /></td>
                      <td><Coverage n={s.credits} total={s.episodes} pct={pct(s.credits, s.episodes)} /></td>
                      <td className="num a-muted">{s.manual}</td>
                      <td>
                        <div className="a-actions">
                          <button className="abtn abtn--sm" onClick={() => api.detectSegments(s.id).then(() => notify(`Analyserer ${s.title}`, 'success'), (e) => notify(errorMessage(e), 'error'))}>
                            Analyser
                          </button>
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  );
}

function Coverage({ n, total, pct }: { n: number; total: number; pct: number }) {
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 120 }}>
      <div className="a-progress" style={{ flex: 1, marginTop: 0 }}>
        <span style={{ width: `${pct}%`, background: pct >= 80 ? 'var(--a-green)' : pct >= 30 ? 'var(--a-gold)' : 'var(--a-amber)' }} />
      </div>
      <span className="num a-muted" style={{ fontSize: 12 }}>{n}/{total}</span>
    </div>
  );
}

/* ───────────────────────────── Nedlastinger › Forberedte filer */
export function PreparedDownloadsPage() {
  const d = usePoll(() => admin.downloads(), 5000);
  const notify = useToast();
  const STATUS: Record<string, [string, 'green' | 'amber' | 'red' | 'gold' | undefined]> = { ready: ['Klar', 'green'], processing: ['Konverterer', 'gold'], queued: ['I kø', undefined], failed: ['Feilet', 'red'] };
  return (
    <>
      <PageHeader title="Forberedte filer" crumb="Nedlastinger" description="Filer som er konvertert for nedlasting til enhetene, for alle brukere." actions={<Link className="abtn" to="/admin/nedlastinger/innstillinger">Innstillinger</Link>} />
      {d.error && !d.data ? (
        <ErrorBox error={d.error} onRetry={d.reload} />
      ) : !d.data ? (
        <Loading />
      ) : (
        <>
          <div className="a-filters">
            <APill mono>{d.data.dir}</APill>
            <APill>{fmtBytes(d.data.diskBytes)} på disk</APill>
            <APill>{d.data.jobs.length} jobber</APill>
          </div>
          {d.data.jobs.length === 0 ? (
            <div className="agroup"><Empty title="Ingen nedlastinger" /></div>
          ) : (
            <div className="atable-wrap">
              <table className="atable">
                <thead>
                  <tr>
                    <th>Tittel</th>
                    <th>Bruker</th>
                    <th>Kvalitet</th>
                    <th>Status</th>
                    <th>Størrelse</th>
                    <th>Opprettet</th>
                    <th />
                  </tr>
                </thead>
                <tbody>
                  {d.data.jobs.map((j) => (
                    <tr key={j.id}>
                      <td>{j.title ?? j.itemId}</td>
                      <td>{j.user ?? '–'}</td>
                      <td><APill mono>{j.original ? 'original' : j.quality}</APill></td>
                      <td>
                        <APill tone={STATUS[j.status]?.[1]}>{STATUS[j.status]?.[0] ?? j.status}{j.status === 'processing' ? ` ${Math.round(j.progress * 100)} %` : ''}</APill>
                        {j.error && <div className="a-faint" style={{ fontSize: 11.5 }}>{j.error.slice(0, 120)}</div>}
                      </td>
                      <td className="num a-muted">{fmtBytes(j.size)}</td>
                      <td className="a-muted">{formatDateTime(j.createdAt)}</td>
                      <td>
                        <div className="a-actions">
                          <button className="abtn abtn--sm abtn--danger" onClick={() => window.confirm('Slette nedlastingen? Brukeren må laste ned på nytt.') && admin.deleteDownload(j.id).then(() => (notify('Slettet', 'success'), d.reload()), (e) => notify(errorMessage(e), 'error'))}>
                            Slett
                          </button>
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  );
}

/* ───────────────────────────── Avspilling › Historikk */
export function HistoryPage() {
  const [userId, setUserId] = useState('');
  const [device, setDevice] = useState('');
  const [status, setStatus] = useState('');
  const [offset, setOffset] = useState(0);
  const LIMIT = 25;
  const h = usePoll(() => admin.history({ userId: userId || undefined, device: device || undefined, status: status || undefined, limit: LIMIT, offset }), 0, [userId, device, status, offset]);
  const [open, setOpen] = useState<{ row: HistoryRow; tab: 'logg' | 'ffmpeg' } | null>(null);
  useEffect(() => setOffset(0), [userId, device, status]);
  const reset = () => {
    setUserId('');
    setDevice('');
    setStatus('');
  };
  return (
    <>
      <PageHeader
        title="Historikk"
        crumb="Avspilling"
        description="Avsluttede avspillinger med metode, sett tid og logg."
        actions={
          <>
            <button className="abtn" onClick={reset}>Nullstill</button>
            <button className="abtn" onClick={() => void h.reload()}><AIcon name="refresh" size={15} /> Oppdater</button>
          </>
        }
      />
      <div className="a-filters">
        <Select label="Bruker" value={userId} onChange={setUserId} options={[{ value: '', label: 'Alle brukere' }, ...(h.data?.users ?? []).map((u) => ({ value: u.id, label: u.username }))]} />
        <Select label="Enhet" value={device} onChange={setDevice} options={[{ value: '', label: 'Alle enheter' }, ...(h.data?.devices ?? []).map((d) => ({ value: d, label: d }))]} />
        <Select label="Status" value={status} onChange={setStatus} options={[{ value: '', label: 'Alle forsøk' }, { value: 'completed', label: 'Fullført' }, { value: 'partial', label: 'Delvis' }]} />
      </div>
      <div className="a-stats" style={{ gridTemplateColumns: 'repeat(3, minmax(0,1fr))' }}>
        <div className="a-stat"><div className="a-stat__label">Rader</div><div className="a-stat__value">{h.data?.total ?? '–'}</div></div>
        <div className="a-stat"><div className="a-stat__label">Fullført</div><div className="a-stat__value">{h.data?.completed ?? '–'}</div></div>
        <div className="a-stat"><div className="a-stat__label">Delvis</div><div className="a-stat__value">{h.data?.partial ?? '–'}</div></div>
      </div>
      {h.error && !h.data ? (
        <ErrorBox error={h.error} onRetry={h.reload} />
      ) : !h.data ? (
        <Loading />
      ) : h.data.rows.length === 0 ? (
        <div className="agroup"><Empty title="Ingen avspillinger ennå">Avsluttede avspillinger vises her.</Empty></div>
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
                  <td className="a-muted">{r.device}{r.remote && <> <APill tone="blue">Utenfra</APill></>}</td>
                  <td><APill tone={METHOD_TONE[r.method]}>{METHOD_LABEL[r.method]}</APill></td>
                  <td className="num">{fmtDuration(r.watchSec)} <span className="a-faint">/ {fmtDuration(r.duration)}</span></td>
                  <td><APill tone={r.status === 'completed' ? 'green' : undefined}>{r.status === 'completed' ? 'Fullført' : 'Delvis'}</APill></td>
                  <td className="a-muted" style={{ whiteSpace: 'nowrap' }}>{formatDateTime(r.startedAt)}</td>
                  <td>
                    <div className="a-actions">
                      <button className="a-link" onClick={() => setOpen({ row: r, tab: 'logg' })}>Vis logg</button>
                      {r.hasLog && <button className="a-link" style={{ marginLeft: 10 }} onClick={() => setOpen({ row: r, tab: 'ffmpeg' })}>FFmpeg-logg</button>}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          <div className="a-pager">
            <span className="num">{offset + 1}–{Math.min(offset + LIMIT, h.data.total)} av {h.data.total}</span>
            <span style={{ display: 'flex', gap: 6 }}>
              <button className="abtn abtn--sm" disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - LIMIT))}>Forrige</button>
              <button className="abtn abtn--sm" disabled={offset + LIMIT >= h.data.total} onClick={() => setOffset(offset + LIMIT)}>Neste</button>
            </span>
          </div>
        </div>
      )}
      {open && <HistoryDrawer row={open.row} tab={open.tab} onClose={() => setOpen(null)} />}
    </>
  );
}

function HistoryDrawer({ row, tab, onClose }: { row: HistoryRow; tab: 'logg' | 'ffmpeg'; onClose: () => void }) {
  const [t, setT] = useState(tab);
  const [entry, setEntry] = useState<(HistoryRow & { ffmpegLog: string | null }) | null>(null);
  const [err, setErr] = useState<unknown>(null);
  useEffect(() => {
    admin.historyEntry(row.id).then(setEntry, setErr);
  }, [row.id]);
  const END: Record<string, string> = { stop: 'Spilleren ble lukket', closed: 'Spilleren ble lukket', idle: 'Ingen kontakt på 5 min', restart: 'Byttet kvalitet/lydspor', admin: 'Stoppet av administrator' };
  return (
    <Drawer title={row.title ?? 'Avspilling'} onClose={onClose}>
      <div className="a-seg" style={{ alignSelf: 'flex-start' }}>
        <button className={t === 'logg' ? 'is-on' : ''} onClick={() => setT('logg')}>Detaljer</button>
        <button className={t === 'ffmpeg' ? 'is-on' : ''} onClick={() => setT('ffmpeg')} disabled={!row.hasLog}>FFmpeg-logg</button>
      </div>
      {err != null ? (
        <ErrorBox error={err} />
      ) : !entry ? (
        <Loading />
      ) : t === 'logg' ? (
        <dl className="a-kv">
          <dt>Bruker</dt><dd>{entry.username}</dd>
          <dt>Enhet</dt><dd>{entry.device}{entry.ip ? <span className="mono a-muted"> · {entry.ip}</span> : null}</dd>
          <dt>Metode</dt><dd>{METHOD_LABEL[entry.method]} {entry.quality && <APill mono>{entry.quality}</APill>}</dd>
          <dt>Motor</dt><dd>{entry.engine === 'jellyfin' ? 'Jellyfin' : 'Innebygd'}</dd>
          <dt>Startet</dt><dd>{formatDateTime(entry.startedAt)}</dd>
          <dt>Avsluttet</dt><dd>{formatDateTime(entry.endedAt)} <span className="a-muted">({fmtAgo(entry.endedAt)})</span></dd>
          <dt>Sett</dt><dd className="num">{fmtDuration(entry.watchSec)} av {fmtDuration(entry.duration)}</dd>
          <dt>Siste posisjon</dt><dd className="num">{fmtDuration(entry.position)}</dd>
          <dt>Status</dt><dd>{entry.status === 'completed' ? 'Fullført (merket som sett)' : 'Delvis'}</dd>
          <dt>Avslutning</dt><dd>{END[entry.endReason ?? ''] ?? entry.endReason ?? '–'}</dd>
          <dt>Element</dt><dd><Link className="a-link" to={`/item/${entry.itemId}`}>Åpne</Link></dd>
        </dl>
      ) : entry.ffmpegLog ? (
        <pre className="a-pre">{entry.ffmpegLog}</pre>
      ) : (
        <Empty title="Ingen ffmpeg-logg">Direkte avspilling og Jellyfin-økter har ingen logg i Skjold.</Empty>
      )}
    </Drawer>
  );
}
