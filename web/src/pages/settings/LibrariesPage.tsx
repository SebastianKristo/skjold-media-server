// Server › Biblioteker: the libraries (add, edit, scan, order), their health, and how libraries behave – scanning,
// «Fortsett å se», watched, previews and markers, collections and the rows on the home page. One form, one save bar.
import { useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { admin, type AdminLibrary, type HealthItem, type HomeSectionId, type MarkerMode } from '../../api/admin';
import { imageUrl } from '../../api/client';
import { api } from '../../api/endpoints';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { formatDateTime } from '../../utils/webPrefs';
import { FolderBrowser } from './FolderBrowser';
import {
  AIcon, APill, Button, Drawer, Empty, ErrorBox, Field, fmtBytes, FormBody, Loading, Note, NumberField, Page, Row, Section, Select, Sheet, TextField, Toggle,
  patchSettingsNow, useAdminSystem, usePoll, useSettingsForm, Seg,
} from './ui';

const JF = 'Med Jellyfin som motor';
const MARKER_OPTIONS: { value: MarkerMode; label: string }[] = [
  { value: 'never', label: 'Aldri' },
  { value: 'scheduled', label: 'I vedlikeholdsvinduet' },
  { value: 'scheduledAndAdded', label: 'I vinduet og når noe legges til' },
];
const SECTION_LABEL: Record<HomeSectionId, [string, string]> = {
  continueWatching: ['Fortsett å se', 'Påbegynte filmer og episoder'],
  nextUp: ['Neste episode', 'Neste uspilte episode i serier du følger'],
  recentMovies: ['Nylig lagt til – filmer', 'De nyeste filmene'],
  recentShows: ['Nylig lagt til – serier', 'Serier med nye episoder'],
  because: ['Fordi du så …', 'Anbefalt ut fra det du har sett'],
  genre: ['Sjangre', 'Rader for sjangrene du ser mest'],
  toprated: ['Høyest rangert', 'Best vurdert på TMDB'],
  favorites: ['Favoritter', 'Det du har merket som favoritt'],
  unwatched: ['Noe du ikke har sett', 'Tilfeldige filmer du ikke har sett'],
};

type DrawerId = 'umatchede' | 'matcher' | 'feilsoking' | 'markorer' | 'samlinger';

export function LibrariesPage() {
  const l = usePoll(() => admin.libraries(), 15_000);
  const h = usePoll(() => admin.libraryHealth(), 0);
  const col = usePoll(() => admin.collections(), 0);
  const f = useSettingsForm();
  const sys = useAdminSystem();
  const s = f.form;
  const jf = (s?.engineMode ?? sys?.engine.mode) === 'jellyfin';
  const notify = useToast();
  const [params, setParams] = useSearchParams();
  const [edit, setEdit] = useState<AdminLibrary | 'new' | null>(null);
  const [drawer, setDrawer] = useState<DrawerId | null>(() => (params.get('vis') as DrawerId) ?? null);
  const [dragId, setDragId] = useState<string | null>(null);
  const [overId, setOverId] = useState<string | null>(null);
  const [dragRow, setDragRow] = useState<number | null>(null);
  const libs = l.data?.libraries ?? [];

  const act = (p: Promise<unknown>, ok: string) => p.then(() => (notify(ok, 'success'), void l.reload()), (e) => notify(errorMessage(e), 'error'));
  const reorder = (from: string, to: string) => {
    if (from === to) return;
    const ids = libs.map((x) => x.id);
    const a = ids.indexOf(from);
    const b = ids.indexOf(to);
    ids.splice(a, 1);
    ids.splice(b, 0, from);
    l.setData((d) => (d ? { ...d, libraries: ids.map((i) => libs.find((x) => x.id === i)!) } : d));
    patchSettingsNow({ libraryOrder: ids }).then(() => notify('Rekkefølgen er lagret', 'success'), (e) => notify(errorMessage(e), 'error'));
  };
  const monitorPill = (x: AdminLibrary) => {
    const ms = x.monitors;
    if (!ms.length) return null;
    const bad = ms.find((m) => m.status === 'unsupported' || m.status === 'error');
    if (bad) return <span title={bad.message ?? ''}><APill tone="amber">Overvåking: {bad.status === 'error' ? 'feil' : 'støttes ikke'}</APill></span>;
    if (ms.every((m) => m.status === 'active')) return <APill tone="green">Overvåkes</APill>;
    return null;
  };
  const closeDrawer = () => {
    setDrawer(null);
    if (params.get('vis')) setParams({}, { replace: true });
  };
  const home = s?.homeSections ?? [];
  const moveHome = (from: number, to: number) => {
    if (to < 0 || to >= home.length || from === to) return;
    const next = [...home];
    const [x] = next.splice(from, 1);
    next.splice(to, 0, x!);
    f.set('homeSections', next);
  };

  return (
    <Page
      title="Biblioteker"
      description="Mappene med filmer og serier, og hvordan de skannes og vises."
      advanced
      actions={
        <>
          <Button icon="scan" onClick={() => act(admin.scanAll(), 'Skanner alle biblioteker')}>
            Skann alle
          </Button>
          <Button variant="primary" icon="plus" onClick={() => setEdit('new')}>
            Legg til bibliotek
          </Button>
        </>
      }
    >
      <Section title="Bibliotekene dine" description="Dra i håndtaket for å endre rekkefølgen i menyen." aside={l.data ? `${libs.length}` : undefined}>
        {l.error && !l.data ? (
          <Empty title="Kunne ikke hente bibliotekene">{errorMessage(l.error)}</Empty>
        ) : !l.data ? (
          <Loading />
        ) : libs.length === 0 ? (
          <Empty title="Ingen biblioteker ennå">Legg til en mappe med filmer eller serier for å komme i gang.</Empty>
        ) : (
          libs.map((x) => (
            <div
              key={x.id}
              className={`slib ${dragId === x.id ? 'is-dragging' : ''} ${overId === x.id && dragId !== x.id ? 'is-over' : ''}`}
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
              <button className="a-drag" draggable onDragStart={() => setDragId(x.id)} onDragEnd={() => (setDragId(null), setOverId(null))} aria-label={`Flytt ${x.name}`}>
                <AIcon name="drag" />
              </button>
              <span className="slib__icon" aria-hidden>
                <AIcon name={x.type === 'shows' ? 'tv' : 'film'} size={18} />
              </span>
              <div className="slib__main">
                <div className="slib__name">
                  {x.name}
                  {monitorPill(x)}
                  {x.trash > 0 && <APill tone="amber">{x.trash} i papirkurven</APill>}
                  {x.refreshStatus && x.refreshStatus !== 'Idle' && <APill tone="blue">Skanner</APill>}
                </div>
                <div className="slib__meta num">
                  {x.itemCount.toLocaleString('nb-NO')} {x.type === 'shows' ? 'serier' : 'filmer'}
                  {x.files != null && ` · ${x.files.toLocaleString('nb-NO')} filer`}
                  {x.sizeBytes ? ` · ${fmtBytes(x.sizeBytes)}` : ''} · skannet {x.lastScanAt ? formatDateTime(x.lastScanAt) : jf ? '–' : 'aldri'}
                </div>
                <div className="slib__paths mono">{x.paths.join('  ·  ')}</div>
              </div>
              <div className="slib__actions">
                <Button size="sm" variant="ghost" iconOnly icon="scan" title="Skann" aria-label={`Skann ${x.name}`} onClick={() => act(api.scanLibrary(x.id), `Skanner ${x.name}`)} />
                <Button size="sm" variant="ghost" iconOnly icon="refresh" title="Oppdater metadata" aria-label={`Oppdater metadata for ${x.name}`} onClick={() => act(admin.refreshLibraryMetadata(x.id), `Oppdaterer metadata for ${x.name}`)} />
                <Button size="sm" variant="ghost" iconOnly icon="wand" title="Analyser (markører og forhåndsvisninger)" aria-label={`Analyser ${x.name}`} onClick={() => act(admin.analyzeLibrary(x.id), `Analyserer ${x.name}`)} />
                <Button size="sm" variant="ghost" iconOnly icon="edit" title="Rediger" aria-label={`Rediger ${x.name}`} onClick={() => setEdit(x)} />
                <Button
                  size="sm"
                  variant="ghost"
                  iconOnly
                  icon="trash"
                  title="Slett"
                  aria-label={`Slett ${x.name}`}
                  onClick={() => window.confirm(`Slette biblioteket «${x.name}»? Filene på disken røres ikke.`) && act(api.deleteLibrary(x.id), 'Biblioteket er slettet')}
                />
              </div>
            </div>
          ))
        )}
        {l.data && !jf && l.data.trash > 0 && (
          <div className="arow">
            <Note tone="amber" action={<Button size="sm" onClick={() => act(admin.emptyTrash(), 'Papirkurven er tømt')}>Tøm papirkurven</Button>}>
              <b className="num">{l.data.trash}</b> {l.data.trash === 1 ? 'fil mangler' : 'filer mangler'} på disken og ligger i papirkurven.
            </Note>
          </div>
        )}
      </Section>

      <Section title="Helse">
        <HealthRow n={h.data?.unmatched.count} label="Uten treff" help="Elementer som mangler metadata – velg riktig tittel." onOpen={() => setDrawer('umatchede')} />
        <HealthRow n={h.data?.pending.count} label="Venter på metadata" help={h.data?.pending.tmdb === false ? 'TMDB-nøkkelen mangler.' : 'Hentes ved neste skanning.'} onOpen={() => setDrawer('matcher')} />
        <HealthRow n={h.data?.troubleshooting.count} label="Mapper å se på" help="Mapper uten årstall eller id gir oftere feil treff." onOpen={() => setDrawer('feilsoking')} />
      </Section>

      <FormBody f={f} note={jf ? 'Lagres i Skjold og overføres til Jellyfin.' : undefined}>
        {s && (
          <>
            <Section title="Skanning" id="skanning">
              <Row label="Skann biblioteker automatisk" help={jf ? 'Jellyfin følger med på mappene og skanner når filer endres.' : 'Skanner når filer legges til, flyttes eller slettes. Nettverksdisker varsler ikke – bruk jevnlig skanning for dem.'}>
                <Toggle checked={s.libraryAutoScan} onChange={(v) => f.set('libraryAutoScan', v)} label="Skann biblioteker automatisk" />
              </Row>
              <Row label="Forsinkelse før skanning" help="Hvor lenge serveren venter etter siste endring, så kopier kan bli ferdige." advanced>
                <NumberField value={s.libraryMonitorDelaySec} min={5} max={3600} unit="sekunder" label="Forsinkelse før skanning" onChange={(v) => f.set('libraryMonitorDelaySec', v)} />
              </Row>
              <Row label="Skann jevnlig" help="Finner endringer som overvåkingen ikke ser.">
                {s.libraryScanIntervalHours > 0 && (
                  <Select
                    label="Hvor ofte"
                    value={s.libraryScanIntervalHours}
                    onChange={(v) => f.set('libraryScanIntervalHours', v)}
                    options={[1, 2, 3, 6, 12, 24, 48].map((n) => ({ value: n, label: n === 1 ? 'Hver time' : n < 24 ? `Hver ${n}. time` : n === 24 ? 'Hver dag' : 'Annenhver dag' }))}
                  />
                )}
                <Toggle checked={s.libraryScanIntervalHours > 0} onChange={(v) => f.set('libraryScanIntervalHours', v ? 6 : 0)} label="Skann jevnlig" />
              </Row>
              <Row
                label="Tøm papirkurven etter skanning"
                help="Av: filer som mangler, beholdes til du tømmer papirkurven. Frakoblede disker tømmes aldri automatisk."
                disabledReason={jf ? `${JF} fjerner Jellyfin manglende filer selv.` : null}
              >
                <Toggle checked={s.libraryEmptyTrash} onChange={(v) => f.set('libraryEmptyTrash', v)} label="Tøm papirkurven etter skanning" disabled={jf} />
              </Row>
              <Row label="Tillat sletting av media" help="Administratorer kan slette filer fra disken via «…»-menyen. Kan ikke angres.">
                <Toggle checked={s.allowMediaDeletion} onChange={(v) => f.set('allowMediaDeletion', v)} label="Tillat sletting av media" />
              </Row>
              <Row label="Rydd i katalogen" help="Tømmer papirkurven, rydder bufferen og optimaliserer databasen nå." advanced>
                <Button icon="wand" onClick={() => act(admin.catalogMaintenance(), 'Katalogvedlikehold er startet')}>
                  Rydd nå
                </Button>
              </Row>
            </Section>

            <Section title="Fortsett å se">
              <Row label="Hvor lenge" help="Påbegynte filmer og episoder som er sett innenfor perioden.">
                <Select label="Hvor lenge" value={s.cwWeeks} onChange={(v) => f.set('cwWeeks', v)} options={[1, 2, 4, 8, 12, 16, 26, 52].map((w) => ({ value: w, label: w === 1 ? '1 uke' : `${w} uker` }))} />
              </Row>
              <Row label="Maks antall" help="Påbegynte og neste episoder til sammen.">
                <Select label="Maks antall" value={s.cwMaxItems} onChange={(v) => f.set('cwMaxItems', v)} options={[10, 15, 20, 30, 40, 60, 100].map((n) => ({ value: n, label: String(n) }))} />
              </Row>
              <Row label="Ta med sesongpremierer" help="Første episode i en ny sesong når du har sett forrige.">
                <Toggle checked={s.cwSeasonPremieres} onChange={(v) => f.set('cwSeasonPremieres', v)} label="Ta med sesongpremierer" />
              </Row>
            </Section>

            <Section title="Sett">
              <Row label="Regnes som sett etter" help="Andel av spilletiden.">
                <Select label="Regnes som sett etter" value={s.playedThresholdPct} onChange={(v) => f.set('playedThresholdPct', v)} options={[70, 75, 80, 85, 90, 92, 95, 98, 100].map((n) => ({ value: n, label: `${n} %` }))} />
              </Row>
              <Row label="Merk som sett" help="Når en video merkes som sett mens den spilles." disabledReason={jf ? `${JF} gjelder det som kommer først.` : null} advanced>
                <Select
                  label="Merk som sett"
                  disabled={jf}
                  value={s.playCompletion}
                  onChange={(v) => f.set('playCompletion', v)}
                  options={[
                    { value: 'threshold', label: 'Ved andelen over' },
                    { value: 'credits', label: 'Når rulleteksten starter' },
                    { value: 'earliest', label: 'Det som kommer først' },
                  ]}
                />
              </Row>
            </Section>

            <Section title="Forhåndsvisninger og markører">
              <Row label="Forhåndsvisninger i tidslinjen" help="Små bilder når du drar i tidslinjen.">
                <Select label="Forhåndsvisninger i tidslinjen" value={s.trickplayMode} onChange={(v) => f.set('trickplayMode', v)} options={MARKER_OPTIONS} />
              </Row>
              <Row label="Intromarkører" help="Finner introen så «Hopp over intro» kan vises." disabledReason={jf ? `${JF} kommer markørene fra Jellyfin (f.eks. Intro Skipper).` : null}>
                <Select label="Intromarkører" disabled={jf} value={s.introMarkersMode} onChange={(v) => f.set('introMarkersMode', v)} options={MARKER_OPTIONS} />
              </Row>
              <Row label="Rulletekstmarkører" help="Finner rulleteksten for «Neste episode»." disabledReason={jf ? `${JF} kommer markørene fra Jellyfin.` : null}>
                <Select label="Rulletekstmarkører" disabled={jf} value={s.creditsMarkersMode} onChange={(v) => f.set('creditsMarkersMode', v)} options={MARKER_OPTIONS} />
              </Row>
              <Row label="Hopp-over-markører" help={jf ? 'Jellyfin, med manuelle markører fra Skjold på toppen.' : 'Lydavtrykk sammenlignet mellom episoder, pluss kapittelnavn.'}>
                <Button onClick={() => setDrawer('markorer')}>Vis dekning</Button>
              </Row>
            </Section>

            <Section title="Samlinger" id="samlinger">
              <Row label="Lag samlinger automatisk" help="Filmer i samme filmserie samles i én flis ved skanning." disabledReason={col.data && !col.data.supported ? col.data.reason ?? null : null}>
                <Toggle checked={s.autoCollections} onChange={(v) => f.set('autoCollections', v)} label="Lag samlinger automatisk" disabled={!!col.data && !col.data.supported} />
              </Row>
              {col.data?.supported && (
                <Row label="Samlinger" help={`${col.data.items.length} filmserier.`}>
                  <Button onClick={() => setDrawer('samlinger')}>Vis samlinger</Button>
                </Row>
              )}
            </Section>

            <Section title="Forsiden" id="forsiden" description="Radene på forsiden for alle brukere. Dra eller bruk pilene for å endre rekkefølgen.">
              {home.map((x, i) => (
                <div
                  key={x.id}
                  className={`arow arow--media ${dragRow === i ? 'is-dragging' : ''}`}
                  draggable
                  onDragStart={() => setDragRow(i)}
                  onDragOver={(e) => e.preventDefault()}
                  onDrop={() => {
                    if (dragRow !== null) moveHome(dragRow, i);
                    setDragRow(null);
                  }}
                  onDragEnd={() => setDragRow(null)}
                >
                  <span className="a-drag" aria-hidden>
                    <AIcon name="drag" />
                  </span>
                  <div className="arow__text">
                    <div className="arow__label">{SECTION_LABEL[x.id][0]}</div>
                    <div className="arow__help">{SECTION_LABEL[x.id][1]}</div>
                  </div>
                  <div className="arow__control">
                    <Button size="sm" variant="ghost" iconOnly aria-label="Flytt opp" disabled={i === 0} onClick={() => moveHome(i, i - 1)}>
                      ↑
                    </Button>
                    <Button size="sm" variant="ghost" iconOnly aria-label="Flytt ned" disabled={i === home.length - 1} onClick={() => moveHome(i, i + 1)}>
                      ↓
                    </Button>
                    <Toggle checked={x.enabled} onChange={(v) => f.set('homeSections', home.map((y) => (y.id === x.id ? { ...y, enabled: v } : y)))} label={SECTION_LABEL[x.id][0]} />
                  </div>
                </div>
              ))}
            </Section>
          </>
        )}
      </FormBody>

      {edit && <LibrarySheet lib={edit === 'new' ? null : edit} onClose={() => setEdit(null)} onSaved={() => (setEdit(null), void l.reload())} />}
      {(drawer === 'umatchede' || drawer === 'matcher' || drawer === 'feilsoking') && (
        <HealthDrawer kind={drawer} health={h.data ?? null} onClose={closeDrawer} />
      )}
      {drawer === 'markorer' && <MarkersDrawer onClose={closeDrawer} />}
      {drawer === 'samlinger' && <CollectionsDrawer c={col} onClose={closeDrawer} />}
    </Page>
  );
}

function HealthRow({ n, label, help, onOpen }: { n: number | undefined; label: string; help: string; onOpen: () => void }) {
  return (
    <Row label={label} help={help}>
      <span className={`scount num ${n ? 'is-on' : ''}`}>{n ?? '–'}</span>
      <Button size="sm" onClick={onOpen} disabled={n === undefined}>
        Vis
      </Button>
    </Row>
  );
}

function HealthDrawer({ kind, health, onClose }: { kind: 'umatchede' | 'matcher' | 'feilsoking'; health: Awaited<ReturnType<typeof admin.libraryHealth>> | null; onClose: () => void }) {
  const navigate = useNavigate();
  const fix = (i: HealthItem) => navigate(`/item/${i.id}?action=identify`);
  return (
    <Drawer title={kind === 'umatchede' ? 'Uten treff' : kind === 'matcher' ? 'Venter på metadata' : 'Mapper å se på'} onClose={onClose}>
      {!health ? (
        <Loading />
      ) : kind === 'umatchede' ? (
        <HealthList items={health.unmatched.items} empty="Alle elementer har treff" onFix={fix} />
      ) : kind === 'matcher' ? (
        <div className="a-muted">
          {health.pending.count > 0
            ? health.pending.tmdb === false
              ? `${health.pending.count} elementer venter på metadata. Legg inn en TMDB-nøkkel under Metadata og plugins.`
              : `${health.pending.count} elementer venter på metadata. De hentes ved neste skanning eller med «Oppdater metadata».`
            : 'Ingen elementer venter på metadata.'}
          {health.pending.tmdb === false && (
            <div style={{ marginTop: 16 }}>
              <Link className="abtn abtn--sm" to="/settings/server/metadata#kilder">
                Sett opp TMDB
              </Link>
            </div>
          )}
        </div>
      ) : (
        <>
          <p className="a-muted" style={{ margin: 0 }}>
            Gi mappene navn som <span className="mono">Tittel (2019)</span> eller <span className="mono">Tittel (2019) {'{tmdb-12345}'}</span>.
          </p>
          <HealthList items={health.troubleshooting.items} empty="Ingen mapper å se på" onFix={fix} />
        </>
      )}
    </Drawer>
  );
}

function HealthList({ items, empty, onFix }: { items: HealthItem[]; empty: string; onFix: (i: HealthItem) => void }) {
  if (!items.length) return <div className="agroup"><Empty title={empty} /></div>;
  return (
    <div className="agroup">
      {items.map((i) => (
        <Row
          key={i.id}
          label={
            <>
              {i.title} {i.year && <span className="a-faint num">({i.year})</span>} <APill>{i.type === 'show' ? 'Serie' : 'Film'}</APill>
            </>
          }
          help={i.path ? <span className="mono">{i.path}</span> : undefined}
        >
          <Button size="sm" onClick={() => onFix(i)}>
            Fiks treff
          </Button>
        </Row>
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
      notify(lib ? 'Biblioteket er oppdatert' : 'Biblioteket er lagt til – skanningen har startet', 'success');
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
            <Button onClick={onClose}>Avbryt</Button>
            <Button variant="primary" disabled={busy || !name.trim() || !paths.length} onClick={() => void save()}>
              {busy ? 'Lagrer …' : lib ? 'Lagre endringer' : 'Legg til'}
            </Button>
          </>
        }
      >
        <Field label="Type" hint={lib ? 'Typen kan ikke endres etterpå.' : undefined}>
          {lib ? (
            <span>{lib.type === 'shows' ? 'Serier' : 'Filmer'}</span>
          ) : (
            <Seg label="Type" value={type} onChange={setType} options={[{ value: 'movies', label: 'Filmer' }, { value: 'shows', label: 'Serier' }]} />
          )}
        </Field>
        <Field label="Navn">
          <TextField wide label="Navn" value={name} onChange={setName} placeholder={type === 'shows' ? 'Serier' : 'Filmer'} />
        </Field>
        <Field label="Mapper">
          <div className="agroup">
            {paths.length === 0 && <Row label="Ingen mapper ennå" />}
            {paths.map((p) => (
              <Row key={p} label={<span className="mono" style={{ fontWeight: 400, fontSize: 13 }}>{p}</span>}>
                <Button size="sm" variant="ghost" iconOnly icon="close" aria-label={`Fjern ${p}`} onClick={() => setPaths(paths.filter((x) => x !== p))} />
              </Row>
            ))}
          </div>
          <div>
            <Button size="sm" icon="plus" onClick={() => setBrowse(true)}>
              Legg til mappe
            </Button>
          </div>
        </Field>
      </Sheet>
      {browse && <FolderBrowser initial={paths[paths.length - 1]} onPick={(p) => (setPaths([...new Set([...paths, p])]), setBrowse(false))} onClose={() => setBrowse(false)} />}
    </>
  );
}

function MarkersDrawer({ onClose }: { onClose: () => void }) {
  const m = usePoll(() => admin.markers(), 0);
  const notify = useToast();
  const pct = (a: number, b: number) => (b ? Math.round((a / b) * 100) : 0);
  return (
    <Drawer title="Hopp-over-markører" onClose={onClose} wide>
      {m.error && !m.data ? (
        <ErrorBox error={m.error} onRetry={m.reload} />
      ) : !m.data ? (
        <Loading />
      ) : !m.data.supported ? (
        <div className="agroup">
          <Empty title="Markørene kommer fra Jellyfin">
            <div className="a-muted">{m.data.reason}</div>
            <div className="a-muted" style={{ marginTop: 6 }}>
              Manuelle markører i Skjold: <span className="num">{m.data.overrides ?? 0}</span>
            </div>
          </Empty>
        </div>
      ) : (
        <>
          {m.data.movies && (
            <div className="a-filters">
              <APill>
                Filmer med rulletekst: <span className="num">{m.data.movies.credits}/{m.data.movies.total}</span>
              </APill>
            </div>
          )}
          <div className="agroup">
            {m.data.shows.length === 0 ? (
              <Empty title="Ingen serier ennå" />
            ) : (
              m.data.shows.map((s) => (
                <Row
                  key={s.id}
                  label={
                    <Link to={`/item/${s.id}`} className="a-link" style={{ color: 'var(--a-text)' }}>
                      {s.title}
                    </Link>
                  }
                  help={
                    <span className="scover">
                      <Coverage label="Intro" n={s.intro} total={s.episodes} pct={pct(s.intro, s.episodes)} />
                      <Coverage label="Rulletekst" n={s.credits} total={s.episodes} pct={pct(s.credits, s.episodes)} />
                      {s.manual > 0 && <span className="num">{s.manual} manuelle</span>}
                    </span>
                  }
                >
                  <Button size="sm" onClick={() => api.detectSegments(s.id).then(() => notify(`Analyserer ${s.title}`, 'success'), (e) => notify(errorMessage(e), 'error'))}>
                    Analyser
                  </Button>
                </Row>
              ))
            )}
          </div>
        </>
      )}
    </Drawer>
  );
}

function Coverage({ label, n, total, pct }: { label: string; n: number; total: number; pct: number }) {
  return (
    <span className="scover__item">
      {label}
      <span className="a-progress">
        <span style={{ width: `${pct}%`, background: pct >= 80 ? 'var(--a-green)' : pct >= 30 ? 'var(--a-gold)' : 'var(--a-amber)' }} />
      </span>
      <span className="num">
        {n}/{total}
      </span>
    </span>
  );
}

function CollectionsDrawer({ c, onClose }: { c: ReturnType<typeof usePoll<Awaited<ReturnType<typeof admin.collections>>>>; onClose: () => void }) {
  return (
    <Drawer title="Samlinger" onClose={onClose}>
      {c.error && !c.data ? (
        <ErrorBox error={c.error} onRetry={c.reload} />
      ) : !c.data ? (
        <Loading />
      ) : !c.data.supported ? (
        <div className="agroup">
          <Empty title="Samlinger er ikke tilgjengelig">{c.data.reason}</Empty>
        </div>
      ) : (
        <div className="agroup">
          {c.data.items.length === 0 ? (
            <Empty title="Ingen samlinger ennå" />
          ) : (
            c.data.items.map((x) => (
              <div key={x.id} className="arow arow--media">
                {x.posterUrl ? <img className="sposter" src={imageUrl(x.posterUrl, 100) ?? undefined} alt="" /> : <span className="sposter" />}
                <div className="arow__text">
                  <div className="arow__label">{x.name}</div>
                </div>
                <div className="arow__control">
                  <span className="num a-muted">{x.count} filmer</span>
                </div>
              </div>
            ))
          )}
        </div>
      )}
    </Drawer>
  );
}
