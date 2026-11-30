// Server › Metadata og plugins: the media engine (built-in or Jellyfin), where metadata, subtitles and markers come
// from (TMDB, OpenSubtitles), Jellyfin plugins with their sources, and the subtitle files Skjold keeps.
import { useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { admin, type ProviderInfo } from '../../api/admin';
import { imageUrl } from '../../api/client';
import { api } from '../../api/endpoints';
import { engineApi, type CatalogPlugin, type EngineStatus, type InstalledPlugin, type PluginRepository } from '../../api/engine';
import { useToast } from '../../components/Toast';
import { languageName, formatRelative } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';
import {
  AIcon, APill, Button, ButtonLink, Choice, Dot, Drawer, Empty, ErrorBox, Field, fmtBytes, Initials, Loading, Note, Page, Row, SaveBar, Section, Seg, Sheet, TextField, Toggle,
  refreshAdminSystem, usePoll, useSettingsForm, useShowAdvanced,
} from './ui';

export function MetadataPage() {
  const [params, setParams] = useSearchParams();
  const [subs, setSubs] = useState(params.get('vis') === 'undertekstfiler');
  const engine = usePoll(() => engineApi.status(), 0);
  return (
    <Page title="Metadata og plugins" description="Motoren som skanner og henter informasjon, kildene for metadata og undertekster, og plugins." advanced={engine.data?.mode === 'jellyfin'}>
      <EngineSection engine={engine} />
      <ProvidersSection onSubtitleFiles={() => setSubs(true)} />
      <PluginsSection status={engine.data ?? null} onChanged={() => void engine.reload()} />
      {subs && (
        <SubtitleFilesDrawer
          onClose={() => {
            setSubs(false);
            if (params.get('vis')) setParams({}, { replace: true });
          }}
        />
      )}
    </Page>
  );
}

/* ───────────────────────────── Motor */
type EngineChoice = 'builtin' | 'managed' | 'external';
const choiceOf = (s: EngineStatus): EngineChoice => (s.mode === 'builtin' ? 'builtin' : s.managed ? 'managed' : 'external');
const MASK = '••••••••';

function EngineSection({ engine }: { engine: ReturnType<typeof usePoll<EngineStatus>> }) {
  const notify = useToast();
  const adv = useShowAdvanced();
  const data = engine.data;
  const [choice, setChoice] = useState<EngineChoice>('builtin');
  const [url, setUrl] = useState('');
  const [apiKey, setApiKey] = useState('');
  const [busy, setBusy] = useState<string | null>(null);
  const [log, setLog] = useState(false);

  useEffect(() => {
    if (!data) return;
    setChoice(choiceOf(data));
    setUrl(data.externalUrl ?? '');
    setApiKey(data.hasExternalApiKey ? MASK : '');
    // only on first load / after saving
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [data?.mode, data?.managed, data?.externalUrl]);
  // Poll while Jellyfin is starting / restarting
  const reload = engine.reload;
  const fast = !!data && data.mode === 'jellyfin' && !data.ready;
  useEffect(() => {
    const t = window.setInterval(() => void reload(), fast ? 2000 : 15000);
    return () => window.clearInterval(t);
  }, [fast, reload]);

  if (engine.error && !data) return <Section title="Motor"><Empty title="Kunne ikke hente motoren">{errorMessage(engine.error)}</Empty></Section>;
  if (!data) return <Section title="Motor"><Loading /></Section>;

  const dirty = choice !== choiceOf(data) || (choice === 'external' && (url !== (data.externalUrl ?? '') || (apiKey !== '' && apiKey !== MASK)));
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
        const ok = window.confirm('Bytte til Jellyfin? Bibliotekene opprettes i Jellyfin med de samme mappene, og historikk og favoritter flyttes etter første skanning. Nedlastinger i appene må lastes ned på nytt.');
        if (!ok) return;
      }
      const next = await engineApi.configure(
        choice === 'builtin'
          ? { mode: 'builtin' }
          : choice === 'managed'
            ? { mode: 'jellyfin', managed: true }
            : { mode: 'jellyfin', managed: false, url: url.trim(), ...(apiKey && apiKey !== MASK ? { apiKey: apiKey.trim() } : {}) },
      );
      engine.setData(next);
      refreshAdminSystem();
      notify(choice === 'builtin' ? 'Bruker innebygd motor' : next.ready ? `Koblet til Jellyfin ${next.version}` : 'Lagret – Jellyfin starter', 'success');
    });
  const discard = () => {
    setChoice(choiceOf(data));
    setUrl(data.externalUrl ?? '');
    setApiKey(data.hasExternalApiKey ? MASK : '');
    notify('Endringene er forkastet', 'info');
  };
  const test = () =>
    run('test', async () => {
      const r = await engineApi.test(url.trim(), apiKey && apiKey !== MASK ? apiKey.trim() : undefined);
      notify(r.ok ? `Tilkoblet: ${r.serverName ?? 'Jellyfin'} ${r.version ?? ''}` : r.error ?? 'Tilkoblingen feilet', r.ok ? 'success' : 'error');
    });
  const restart = () =>
    run('restart', async () => {
      engine.setData(await engineApi.restart());
      notify('Jellyfin startes på nytt', 'success');
    });
  const migrate = () =>
    run('migrate', async () => {
      await engineApi.migrate({ libraries: true, watchState: true });
      notify('Flytter biblioteker og historikk – følg med under Aktivitet', 'success');
    });
  const jellyfin = data.mode === 'jellyfin';
  const state: [string, 'green' | 'amber' | 'red'] = !jellyfin ? ['Innebygd motor', 'green'] : data.ready ? [`Jellyfin ${data.version ?? ''} kjører`, 'green'] : data.starting ? ['Jellyfin starter …', 'amber'] : ['Jellyfin svarer ikke', 'red'];

  return (
    <>
      <Section title="Motor" description="Skanning, metadata, omslag, gjenkjenning, transkoding og forhåndsvisninger. Skjold beholder brukere, innlogging og design.">
        <Row
          label={
            <>
              <Dot tone={state[1]} /> {state[0]}
            </>
          }
          help={
            jellyfin
              ? [data.managed ? 'Innebygd i Skjold' : 'Ekstern server', data.url, data.startedAt ? `startet ${formatRelative(data.startedAt)}` : null].filter(Boolean).join(' · ')
              : 'Skjolds egen skanner, metadata og transkoder.'
          }
          disabledReason={jellyfin && data.error && !data.ready ? data.error : null}
        >
          {jellyfin && data.managed && (
            <Button size="sm" variant="ghost" onClick={() => setLog(true)}>
              Logg
            </Button>
          )}
          {jellyfin && (
            <Button size="sm" icon="refresh" onClick={() => void restart()} disabled={!!busy}>
              Start på nytt
            </Button>
          )}
        </Row>
        {jellyfin && data.restartRequired && (
          <div className="arow">
            <Note tone="amber" action={<Button size="sm" variant="primary" onClick={() => void restart()} disabled={!!busy}>Start på nytt</Button>}>
              Endringer i plugins tas i bruk når Jellyfin starter på nytt.
            </Note>
          </div>
        )}
        <div className="arow arow--stack">
          <Choice
            label="Medie-motor"
            value={choice}
            onChange={setChoice}
            options={[
              { value: 'builtin', label: 'Innebygd', hint: 'Skjolds egen motor. Krever en TMDB-nøkkel under Kilder.' },
              {
                value: 'managed',
                label: (
                  <>
                    Jellyfin, innebygd <APill tone="gold">Anbefalt</APill>
                  </>
                ),
                hint: data.managedAvailable ? 'Kjører i samme container og lytter bare lokalt – ingen ekstra porter.' : 'Finnes ikke i denne installasjonen. Bruk Docker-imaget, eller velg ekstern Jellyfin.',
                disabled: !data.managedAvailable,
              },
              { value: 'external', label: 'Ekstern Jellyfin', hint: 'En Jellyfin-server du allerede har, med en API-nøkkel.' },
            ]}
          />
        </div>
        {choice === 'external' && (
          <>
            <Row label="Adresse" help="Mediemappene må ha de samme stiene for Skjold og Jellyfin.">
              <TextField wide mono label="Jellyfin-adresse" value={url} placeholder="http://192.168.1.10:8096" onChange={setUrl} />
            </Row>
            <Row label="API-nøkkel" help="Jellyfin › Kontrollpanel › API-nøkler.">
              <TextField wide secret label="Jellyfin API-nøkkel" value={apiKey} onChange={setApiKey} />
              <Button onClick={() => void test()} disabled={!url.trim() || !!busy}>
                {busy === 'test' ? 'Tester …' : 'Test'}
              </Button>
            </Row>
          </>
        )}
        {jellyfin && adv && (
          <Row label="Flytt fra innebygd motor" help={`Oppretter bibliotekene i Jellyfin og flytter sett, posisjon og favoritter. Trygt å kjøre flere ganger.${data.migratedAt ? ` Sist flyttet ${formatRelative(data.migratedAt)}.` : ''}`}>
            <Button onClick={() => void migrate()} disabled={!data.ready || !!busy}>
              {busy === 'migrate' ? 'Starter …' : 'Flytt nå'}
            </Button>
          </Row>
        )}
      </Section>
      <SaveBar dirty={dirty} saving={busy === 'save'} onSave={() => void save()} onDiscard={discard} note={choice !== choiceOf(data) ? 'Motoren byttes når du lagrer.' : undefined} />
      {log && <EngineLogDrawer onClose={() => setLog(false)} />}
    </>
  );
}

function EngineLogDrawer({ onClose }: { onClose: () => void }) {
  const l = usePoll(() => engineApi.log(), 3000);
  return (
    <Drawer title="Jellyfin-logg" onClose={onClose} wide>
      {l.error && !l.data ? (
        <ErrorBox error={l.error} onRetry={l.reload} />
      ) : !l.data ? (
        <Loading />
      ) : (
        <>
          {l.data.ffmpeg && (
            <>
              <h3 style={{ margin: '0 0 6px' }}>Siste ffmpeg-logg</h3>
              <p className="a-faint" style={{ margin: '0 0 8px' }}>
                {l.data.ffmpeg.file} · {new Date(l.data.ffmpeg.modified).toLocaleString('nb-NO')}
              </p>
              {l.data.ffmpeg.errors.length > 0 && <pre className="a-pre" style={{ color: 'var(--a-red, #ff6b6b)' }}>{l.data.ffmpeg.errors.join('\n')}</pre>}
              <pre className="a-pre">{l.data.ffmpeg.lines.join('\n')}</pre>
              <h3 style={{ margin: '16px 0 6px' }}>Jellyfin</h3>
            </>
          )}
          <pre className="a-pre">{l.data.lines.join('\n') || 'Ingen linjer ennå.'}</pre>
        </>
      )}
    </Drawer>
  );
}

/* ───────────────────────────── Kilder */
const STATUS: Record<ProviderInfo['status'], [string, 'green' | 'amber' | undefined]> = { connected: ['Tilkoblet', 'green'], needsSetup: ['Trenger oppsett', 'amber'], disconnected: ['Ikke tilkoblet', undefined] };

function ProvidersSection({ onSubtitleFiles }: { onSubtitleFiles: () => void }) {
  const p = usePoll(() => admin.providers(), 0);
  const [sheet, setSheet] = useState<'opensubtitles' | 'tmdb' | null>(null);
  const jf = p.data?.engine === 'jellyfin';
  const prov = (x: ProviderInfo, icon: 'subtitles' | 'wand' | 'film', setup?: () => void) => (
    <Row
      key={x.id}
      label={
        <>
          <AIcon name={icon} size={15} /> {x.name}
        </>
      }
      help={
        <>
          <Dot tone={STATUS[x.status][1]} /> {STATUS[x.status][0]}
          {x.detail && <span className="a-faint"> · {x.detail}</span>}
        </>
      }
    >
      {setup && (
        <Button size="sm" variant={x.status === 'connected' ? 'secondary' : 'primary'} onClick={setup}>
          {x.status === 'connected' ? 'Endre' : 'Sett opp'}
        </Button>
      )}
    </Row>
  );
  return (
    <>
      <Section title="Kilder" id="kilder" description="Hvor Skjold henter titler, omslag, undertekster og markører.">
        {p.error && !p.data ? (
          <Empty title="Kunne ikke hente kildene">{errorMessage(p.error)}</Empty>
        ) : !p.data ? (
          <Loading />
        ) : (
          <>
            {p.data.metadata.map((x) => prov(x, 'film', jf ? undefined : () => setSheet('tmdb')))}
            {jf && (
              <Row label="Flere metadatakilder" help="TVDB, OMDb, AniDB og andre installeres som plugins.">
                <ButtonLink size="sm" to="/settings/server/metadata#plugins">
                  Til plugins
                </ButtonLink>
              </Row>
            )}
            {p.data.subtitles.map((x) => prov(x, 'subtitles', () => setSheet('opensubtitles')))}
            {p.data.markers.map((x) => (
              <Row
                key={x.id}
                label={
                  <>
                    <AIcon name="wand" size={15} /> {x.name}
                  </>
                }
                help={
                  <>
                    <Dot tone="green" /> Alltid på{x.detail && <span className="a-faint"> · {x.detail}</span>}
                  </>
                }
              >
                <ButtonLink size="sm" to="/settings/server/biblioteker?vis=markorer">
                  Vis dekning
                </ButtonLink>
              </Row>
            ))}
            <Row label="Undertekstfiler" help="Undertekster som er lastet ned, lastet opp eller redigert i Skjold.">
              <Button size="sm" onClick={onSubtitleFiles}>
                Vis filer
              </Button>
            </Row>
          </>
        )}
      </Section>
      {sheet === 'opensubtitles' && <OpenSubtitlesSheet onClose={() => (setSheet(null), void p.reload())} />}
      {sheet === 'tmdb' && <TmdbSheet onClose={() => (setSheet(null), void p.reload())} />}
    </>
  );
}

function OpenSubtitlesSheet({ onClose }: { onClose: () => void }) {
  const f = useSettingsForm();
  const [test, setTest] = useState<string | null>(null);
  const s = f.form;
  return (
    <Sheet
      title="OpenSubtitles.com"
      onClose={onClose}
      footer={
        <>
          <Button onClick={() => admin.testOpenSubtitles().then((r) => setTest(r.ok ? `✓ ${r.detail}` : `✕ ${r.error}`), (e) => setTest(`✕ ${errorMessage(e)}`))} disabled={f.dirty}>
            Test tilkobling
          </Button>
          <Button variant="primary" disabled={!f.dirty || f.saving} onClick={() => void f.save().then(() => setTest(null))}>
            Lagre
          </Button>
        </>
      }
    >
      {!s ? (
        <Loading />
      ) : (
        <>
          <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>
            Lag en gratis konto og en API-nøkkel på opensubtitles.com under Konto › API-forbrukere.
          </p>
          <Field label="API-nøkkel">
            <TextField wide secret label="API-nøkkel" value={s.openSubtitlesApiKey} onChange={(v) => f.set('openSubtitlesApiKey', v)} />
          </Field>
          <Field label="Brukernavn">
            <TextField wide label="Brukernavn" value={s.openSubtitlesUsername} onChange={(v) => f.set('openSubtitlesUsername', v)} />
          </Field>
          <Field label="Passord">
            <TextField wide secret label="Passord" value={s.openSubtitlesPassword} onChange={(v) => f.set('openSubtitlesPassword', v)} />
          </Field>
          <Field label="Språk som søkes først" hint="Språkkoder i rekkefølge, f.eks. nor,eng.">
            <TextField wide mono label="Språk som søkes først" value={s.subtitleLanguages} onChange={(v) => f.set('subtitleLanguages', v)} placeholder="nor,eng" />
          </Field>
          {test && <div className={test.startsWith('✓') ? 'a-ok' : 'a-error'}>{test}</div>}
          {f.dirty && <div className="a-faint" style={{ fontSize: 12 }}>Lagre før du tester.</div>}
        </>
      )}
    </Sheet>
  );
}

function TmdbSheet({ onClose }: { onClose: () => void }) {
  const f = useSettingsForm();
  const s = f.form;
  return (
    <Sheet
      title="TMDB"
      onClose={onClose}
      footer={
        <Button variant="primary" disabled={!f.dirty || f.saving} onClick={() => void f.save().then((ok) => ok && onClose())}>
          Lagre
        </Button>
      }
    >
      {!s ? (
        <Loading />
      ) : (
        <>
          <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>
            Gratis nøkkel på themoviedb.org under Innstillinger › API. Brukes for omslag, beskrivelser og rollelister.
          </p>
          <Field label="API-nøkkel eller lesetoken">
            <TextField wide secret label="TMDB API-nøkkel" value={s.tmdbApiKey} onChange={(v) => f.set('tmdbApiKey', v)} />
          </Field>
        </>
      )}
    </Sheet>
  );
}

/* ───────────────────────────── Plugins */
type PFilter = 'all' | 'attention' | 'update' | 'off';
const ATTN = new Set(['malfunctioned', 'restart', 'notSupported']);
const PSTATUS: Record<string, string> = { active: 'Aktiv', restart: 'Omstart kreves', disabled: 'Av', malfunctioned: 'Feilet', notSupported: 'Ikke støttet', superseded: 'Erstattet', deleted: 'Avinstalleres' };

function PluginsSection({ status, onChanged }: { status: EngineStatus | null; onChanged: () => void }) {
  const ready = status?.mode === 'jellyfin' && status.ready;
  const inst = usePoll(() => (ready ? engineApi.plugins() : Promise.resolve([] as InstalledPlugin[])), 0, [ready]);
  const cat = usePoll(() => (ready ? engineApi.catalog() : Promise.resolve([] as CatalogPlugin[])), 0, [ready]);
  const [q, setQ] = useState('');
  const [filter, setFilter] = useState<PFilter>('all');
  const [cfg, setCfg] = useState<InstalledPlugin | null>(null);
  const [drawer, setDrawer] = useState<'catalog' | 'repos' | null>(null);
  const notify = useToast();

  const updates = useMemo(() => {
    const m = new Map<string, CatalogPlugin>();
    for (const c of cat.data ?? []) if (c.installed && c.installedVersion && c.versions[0] && c.versions[0].version !== c.installedVersion) m.set(c.name.toLowerCase(), c);
    return m;
  }, [cat.data]);
  const n = q.trim().toLowerCase();
  const installed = (inst.data ?? [])
    .filter((p) => !n || p.name.toLowerCase().includes(n) || p.description.toLowerCase().includes(n))
    .filter((p) => filter === 'all' || (filter === 'attention' ? ATTN.has(p.status) : filter === 'update' ? updates.has(p.name.toLowerCase()) : p.status === 'disabled'));
  const act = (p: Promise<unknown>, ok: string) =>
    p.then(
      () => (notify(ok, 'success'), void inst.reload(), void cat.reload(), onChanged()),
      (e) => notify(errorMessage(e), 'error'),
    );

  if (!status) return null;
  if (status.mode !== 'jellyfin')
    return (
      <Section title="Plugins" id="plugins">
        <Row label="Plugins krever Jellyfin som motor" help="Med Jellyfin kan du installere Intro Skipper, flere metadatakilder og undertekstleverandører. Velg motor over." />
      </Section>
    );
  return (
    <Section
      title="Plugins"
      id="plugins"
      plain
      aside={
        <>
          <Button size="sm" variant="ghost" onClick={() => setDrawer('repos')}>
            Plugin-kilder
          </Button>
          <Button size="sm" icon="refresh" onClick={() => (void cat.reload(), void inst.reload(), notify('Ser etter oppdateringer …', 'info'))}>
            Se etter oppdateringer
          </Button>
          <Button size="sm" variant="primary" icon="plus" onClick={() => setDrawer('catalog')} disabled={!ready}>
            Installer
          </Button>
        </>
      }
    >
      {!status.ready && (
        <div className="agroup" style={{ marginBottom: 16 }}>
          <div className="arow">
            <Note tone="amber">Jellyfin er ikke klar{status.error ? `: ${status.error}` : ' – prøv igjen om litt'}.</Note>
          </div>
        </div>
      )}
      <div className="a-filters">
        <TextField label="Søk i installerte plugins" value={q} onChange={setQ} placeholder="Søk i plugins" />
        {([['all', 'Alle'], ['attention', 'Trenger oppmerksomhet'], ['update', 'Oppdatering'], ['off', 'Av']] as const).map(([v, label]) => (
          <button key={v} type="button" className={`a-fpill ${filter === v ? 'is-on' : ''}`} onClick={() => setFilter(v)}>
            {label}
          </button>
        ))}
      </div>
      {inst.error && !inst.data ? (
        <ErrorBox error={inst.error} onRetry={inst.reload} />
      ) : !inst.data ? (
        <Loading />
      ) : installed.length === 0 ? (
        <div className="agroup">
          <Empty title="Ingen plugins her" />
        </div>
      ) : (
        <div className="a-plugins">
          {installed.map((p) => {
            const up = updates.get(p.name.toLowerCase());
            const tone = p.status === 'active' ? 'green' : ATTN.has(p.status) ? (p.status === 'malfunctioned' ? 'red' : 'amber') : undefined;
            return (
              <article key={`${p.id}-${p.version}`} className="a-plugin">
                <div className="a-plugin__top">
                  <Initials name={p.name} src={p.imageUrl ? imageUrl(p.imageUrl) : null} />
                  <div style={{ minWidth: 0 }}>
                    <div className="a-plugin__name">{p.name}</div>
                    <div className="num a-faint" style={{ fontSize: 12 }}>
                      v{p.version}
                      {up && (
                        <>
                          {' '}
                          → <span style={{ color: 'var(--a-gold-2)' }}>v{up.versions[0]!.version}</span>
                        </>
                      )}
                    </div>
                  </div>
                </div>
                <div className="a-plugin__desc">{p.description || 'Ingen beskrivelse.'}</div>
                <div className="a-plugin__foot">
                  <span className="a-muted" style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 12.5 }}>
                    <Dot tone={tone} /> {PSTATUS[p.status] ?? p.status}
                  </span>
                  {p.status !== 'deleted' && <Toggle checked={p.status !== 'disabled'} onChange={(on) => act(engineApi.setEnabled(p, on), on ? `${p.name} slås på ved neste omstart` : `${p.name} slås av ved neste omstart`)} label={`${p.name} på`} />}
                </div>
                <div className="a-plugin__actions">
                  {up && (
                    <Button size="sm" variant="gold" onClick={() => act(engineApi.install({ guid: up.guid, name: up.name, version: up.versions[0]!.version, repositoryUrl: up.versions[0]!.repositoryUrl }), `Oppdaterer ${p.name}`)}>
                      Oppdater
                    </Button>
                  )}
                  {p.hasConfiguration && (
                    <Button size="sm" onClick={() => setCfg(p)}>
                      Konfigurer
                    </Button>
                  )}
                  {p.canUninstall && (
                    <Button size="sm" variant="ghost" onClick={() => window.confirm(`Avinstallere ${p.name}?`) && act(engineApi.uninstall(p), `${p.name} fjernes ved neste omstart`)}>
                      Avinstaller
                    </Button>
                  )}
                </div>
              </article>
            );
          })}
        </div>
      )}
      {cfg && <PluginConfigDrawer p={cfg} onClose={() => setCfg(null)} />}
      {drawer === 'catalog' && <CatalogDrawer cat={cat} onInstall={(p, label) => act(p, label)} onClose={() => setDrawer(null)} />}
      {drawer === 'repos' && <ReposDrawer onClose={() => (setDrawer(null), void cat.reload())} />}
    </Section>
  );
}

function CatalogDrawer({ cat, onInstall, onClose }: { cat: ReturnType<typeof usePoll<CatalogPlugin[]>>; onInstall: (p: Promise<unknown>, label: string) => void; onClose: () => void }) {
  const [q, setQ] = useState('');
  const [category, setCategory] = useState<string>('');
  const categories = useMemo(() => [...new Set((cat.data ?? []).map((p) => p.category))].sort(), [cat.data]);
  const n = q.trim().toLowerCase();
  const list = (cat.data ?? []).filter((p) => (!category || p.category === category) && (!n || `${p.name} ${p.description} ${p.owner ?? ''}`.toLowerCase().includes(n)));
  return (
    <Drawer title="Installer plugins" onClose={onClose} wide>
      <div className="a-filters">
        <TextField label="Søk i katalogen" value={q} onChange={setQ} placeholder="Søk i katalogen" autoFocus />
        <button type="button" className={`a-fpill ${!category ? 'is-on' : ''}`} onClick={() => setCategory('')}>
          Alle
        </button>
        {categories.map((c) => (
          <button key={c} type="button" className={`a-fpill ${category === c ? 'is-on' : ''}`} onClick={() => setCategory(c)}>
            {c}
          </button>
        ))}
      </div>
      {cat.error && !cat.data ? (
        <ErrorBox error={cat.error} onRetry={cat.reload} />
      ) : !cat.data ? (
        <Loading />
      ) : list.length === 0 ? (
        <div className="agroup">
          <Empty title={cat.data.length ? 'Ingen treff' : 'Katalogen er tom'}>{cat.data.length ? null : 'Sjekk plugin-kildene og at serveren har internettilgang.'}</Empty>
        </div>
      ) : (
        <div className="agroup">
          {list.map((p) => (
            <div key={p.guid} className="arow arow--media">
              <Initials name={p.name} src={p.imageUrl ? imageUrl(p.imageUrl) : null} size={36} />
              <div className="arow__text">
                <div className="arow__label">{p.name}</div>
                <div className="arow__help">
                  {[p.category, p.versions[0] ? `v${p.versions[0].version}` : null, p.versions[0]?.repositoryName ?? p.owner].filter(Boolean).join(' · ')}
                  {p.description && <div>{p.description}</div>}
                </div>
              </div>
              <div className="arow__control">
                {p.installed ? (
                  <APill tone="green">Installert</APill>
                ) : (
                  <Button size="sm" variant="primary" disabled={!p.versions[0]} onClick={() => onInstall(engineApi.install({ guid: p.guid, name: p.name, version: p.versions[0]?.version, repositoryUrl: p.versions[0]?.repositoryUrl }), `${p.name} installeres – start Jellyfin på nytt for å ta den i bruk`)}>
                    Installer
                  </Button>
                )}
              </div>
            </div>
          ))}
        </div>
      )}
    </Drawer>
  );
}

function ReposDrawer({ onClose }: { onClose: () => void }) {
  const notify = useToast();
  const r = usePoll(() => engineApi.repositories(), 0);
  const suggested = usePoll(() => engineApi.suggestedRepositories(), 0);
  const [draft, setDraft] = useState<PluginRepository[] | null>(null);
  const [busy, setBusy] = useState(false);
  const list = draft ?? r.data ?? [];
  const introSkipper = suggested.data?.find((x) => /intro/i.test(x.name));
  const hasIntroSkipper = list.some((x) => /intro-skipper/i.test(x.url));
  const update = (i: number, patch: Partial<PluginRepository>) => setDraft(list.map((x, j) => (j === i ? { ...x, ...patch } : x)));
  const save = async (next = list) => {
    setBusy(true);
    try {
      r.setData(await engineApi.saveRepositories(next.filter((x) => x.url.trim())));
      setDraft(null);
      notify('Plugin-kildene er lagret – katalogen oppdateres', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Drawer
      title="Plugin-kilder"
      onClose={onClose}
      footer={
        <>
          <Button icon="plus" onClick={() => setDraft([...list, { name: '', url: '', enabled: true }])} style={{ marginRight: 'auto' }}>
            Legg til kilde
          </Button>
          <Button onClick={() => setDraft(null)} disabled={!draft || busy}>
            Forkast
          </Button>
          <Button variant="primary" onClick={() => void save()} disabled={busy || !draft}>
            Lagre
          </Button>
        </>
      }
    >
      {introSkipper && !hasIntroSkipper && (
        <div className="agroup">
          <div className="arow">
            <Note action={<Button size="sm" variant="primary" disabled={busy} onClick={() => void save([...list, { name: introSkipper.name, url: introSkipper.url, enabled: true }])}>Legg til</Button>}>
              <b>Intro Skipper</b> finner intro og rulletekst automatisk, så «Hopp over intro» virker på alle serier.
            </Note>
          </div>
        </div>
      )}
      {r.error && !r.data ? (
        <ErrorBox error={r.error} onRetry={r.reload} />
      ) : !r.data ? (
        <Loading />
      ) : (
        <div className="agroup">
          {list.length === 0 && <Empty title="Ingen kilder" />}
          {list.map((x, i) => (
            <div key={i} className="arow arow--stack">
              <div className="srepo">
                <TextField label="Navn" value={x.name} placeholder="Navn" onChange={(v) => update(i, { name: v })} />
                <TextField wide mono label="Adresse" value={x.url} placeholder="https://…/manifest.json" onChange={(v) => update(i, { url: v })} />
                <Toggle checked={x.enabled} onChange={(v) => update(i, { enabled: v })} label={`Bruk ${x.name || 'kilden'}`} />
                <Button size="sm" variant="ghost" iconOnly icon="trash" aria-label={`Fjern ${x.name || 'kilden'}`} onClick={() => setDraft(list.filter((_, j) => j !== i))} />
              </div>
            </div>
          ))}
        </div>
      )}
    </Drawer>
  );
}

function PluginConfigDrawer({ p, onClose }: { p: InstalledPlugin; onClose: () => void }) {
  const c = usePoll(() => engineApi.configuration(p.id), 0);
  const [text, setText] = useState<string | null>(null);
  const notify = useToast();
  const value = text ?? (c.data ? JSON.stringify(c.data, null, 2) : '');
  let parseError: string | null = null;
  try {
    if (value) JSON.parse(value);
  } catch (e) {
    parseError = (e as Error).message;
  }
  const save = () => {
    engineApi.saveConfiguration(p.id, JSON.parse(value)).then(
      () => (notify('Innstillingene er lagret', 'success'), onClose()),
      (e) => notify(errorMessage(e), 'error'),
    );
  };
  return (
    <Drawer
      title={`${p.name} – innstillinger`}
      onClose={onClose}
      wide
      footer={
        <>
          <Button onClick={onClose}>Avbryt</Button>
          <Button variant="primary" disabled={text === null || !!parseError} onClick={save}>
            Lagre endringer
          </Button>
        </>
      }
    >
      <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>
        Pluginens innstillinger som JSON. Noen endringer krever omstart av Jellyfin.
      </p>
      {c.error ? <ErrorBox error={c.error} /> : !c.data ? <Loading /> : <textarea className="a-pre a-code" spellCheck={false} value={value} onChange={(e) => setText(e.target.value)} aria-label="Plugin-innstillinger (JSON)" />}
      {parseError && <div className="a-error">Ugyldig JSON: {parseError}</div>}
    </Drawer>
  );
}

/* ───────────────────────────── Undertekstfiler */
function SubtitleFilesDrawer({ onClose }: { onClose: () => void }) {
  const s = usePoll(() => admin.subtitleFiles(), 0);
  const notify = useToast();
  const [filter, setFilter] = useState<'all' | 'downloaded' | 'uploaded' | 'edited'>('all');
  const rows = (s.data ?? []).filter((x) => filter === 'all' || (filter === 'edited' ? x.edited || x.offsetMs !== 0 : x.source === filter));
  const SRC: Record<string, string> = { downloaded: 'Lastet ned', uploaded: 'Lastet opp', embedded: 'Innebygd', external: 'Ved siden av filen' };
  return (
    <Drawer title="Undertekstfiler" onClose={onClose} wide>
      <Seg
        label="Filter"
        value={filter}
        onChange={setFilter}
        options={[
          { value: 'all', label: 'Alle' },
          { value: 'downloaded', label: 'Lastet ned' },
          { value: 'uploaded', label: 'Lastet opp' },
          { value: 'edited', label: 'Redigert' },
        ]}
      />
      {s.error && !s.data ? (
        <ErrorBox error={s.error} onRetry={s.reload} />
      ) : !s.data ? (
        <Loading />
      ) : rows.length === 0 ? (
        <div className="agroup">
          <Empty title="Ingen undertekstfiler" />
        </div>
      ) : (
        <div className="agroup">
          {rows.map((x) => (
            <Row
              key={x.id}
              label={
                <Link className="a-link" to={`/item/${x.itemId}`} style={{ color: 'var(--a-text)' }}>
                  {x.itemTitle ?? x.itemId}
                </Link>
              }
              help={
                <span className="sbadges">
                  {x.language ? languageName(x.language) : 'Ukjent språk'} · {SRC[x.source] ?? x.source}
                  {x.provider ? ` (${x.provider})` : ''} · {fmtBytes(x.sizeBytes)}
                  {x.edited && <APill tone="gold">Redigert</APill>}
                  {x.offsetMs !== 0 && (
                    <APill mono>
                      {x.offsetMs > 0 ? '+' : ''}
                      {(x.offsetMs / 1000).toFixed(1)} s
                    </APill>
                  )}
                </span>
              }
            >
              <ButtonLink size="sm" to={`/subtitles/${x.id}/edit`}>
                Rediger
              </ButtonLink>
              {(x.edited || x.offsetMs !== 0) && (x.source === 'embedded' || x.source === 'external') ? (
                <Button size="sm" variant="ghost" onClick={() => api.deleteSubtitle(x.id, true).then(() => (notify('Endringene er fjernet', 'success'), s.reload()), (e) => notify(errorMessage(e), 'error'))}>
                  Tilbakestill
                </Button>
              ) : (
                <Button size="sm" variant="ghost" iconOnly icon="trash" aria-label="Slett" onClick={() => window.confirm('Slette undertekstfilen?') && api.deleteSubtitle(x.id).then(() => (notify('Undertekstfilen er slettet', 'success'), s.reload()), (e) => notify(errorMessage(e), 'error'))} />
              )}
            </Row>
          ))}
        </div>
      )}
    </Drawer>
  );
}
