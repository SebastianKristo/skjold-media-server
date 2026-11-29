// Brukere, Innlogging og sikkerhet (Innlogging / Enheter og økter), Server › Skjold Cloud, Integrasjoner (Plugins / Leverandører / Motor).
import { useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { imageUrl, mediaUrl, request } from '../../api/client';
import { api } from '../../api/endpoints';
import { engineApi, type CatalogPlugin, type InstalledPlugin } from '../../api/engine';
import { admin, type DeviceInfo, type ProviderInfo } from '../../api/admin';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { formatDateTime } from '../../utils/webPrefs';
import { CloudSettings } from '../settings/CloudSettings';
import { EngineSettings } from '../settings/EngineSettings';
import { PluginsSettings } from '../settings/PluginsSettings';
import { SkjoldIdServerSettings } from '../settings/PasswordlessSettings';
import { profilesApi } from '../../api/arr';
import { ProfileFormModal } from '../../components/ProfilePicker';
import { AIcon, APill, Dot, Drawer, Empty, ErrorBox, fmtAgo, Initials, Loading, PageHeader, Row, Section, Seg, Sheet, Switch, TextInput, usePoll, useSettingsForm } from './ui';

/* ───────────────────────────── Brukere */
interface AdminUserRow {
  id: string;
  username: string;
  displayName?: string | null;
  isAdmin: boolean;
  avatarUrl?: string | null;
  skjoldLinked?: boolean;
  hasPassword?: boolean;
  createdAt?: string;
  lastSeenAt?: string | null;
  // household profiles (docs/PROFILES.md)
  avatar?: { kind: 'emoji'; value: string; bg: string } | null;
  isKid?: boolean;
  maxRating?: string | null;
  hasPin?: boolean;
  inHousehold?: boolean;
}

export function UsersPage() {
  const { user: me } = useAuth();
  const u = usePoll(() => request<AdminUserRow[]>('/api/users'), 0);
  const notify = useToast();
  const [adding, setAdding] = useState(false);
  const [pw, setPw] = useState<AdminUserRow | null>(null);
  const [profile, setProfile] = useState<AdminUserRow | null>(null);
  const [addingProfile, setAddingProfile] = useState(false);
  const act = (p: Promise<unknown>, ok: string) => p.then(() => (notify(ok, 'success'), void u.reload()), (e) => notify(errorMessage(e), 'error'));
  return (
    <>
      <PageHeader
        title="Brukere"
        description="Kontoer og husstandsprofiler på serveren. Barneprofiler ser bare innhold innenfor aldersgrensen; en PIN-kode beskytter profilen i «Hvem ser på?»."
        actions={
          <>
            <button className="abtn" onClick={() => setAddingProfile(true)}>
              <AIcon name="plus" size={15} /> Ny profil
            </button>
            <button className="abtn abtn--primary" onClick={() => setAdding(true)}>
              <AIcon name="plus" size={15} /> Legg til bruker
            </button>
          </>
        }
      />
      {u.error && !u.data ? (
        <ErrorBox error={u.error} onRetry={u.reload} />
      ) : !u.data ? (
        <Loading />
      ) : (
        <div className="atable-wrap">
          <table className="atable">
            <thead>
              <tr>
                <th>Bruker</th>
                <th>Rolle</th>
                <th>Profil</th>
                <th>Sist sett</th>
                <th>Opprettet</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {u.data.map((x) => (
                <tr key={x.id}>
                  <td>
                    <div style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
                      {x.avatar && !x.avatarUrl ? (
                        <span style={{ width: 36, height: 36, borderRadius: '50%', display: 'grid', placeItems: 'center', background: x.avatar.bg, fontSize: 19, flex: 'none' }} aria-hidden>
                          {x.avatar.value}
                        </span>
                      ) : (
                        <Initials round size={36} name={x.displayName || x.username} src={mediaUrl(x.avatarUrl ?? `/api/users/${x.id}/avatar`)} />
                      )}
                      <div>
                        <div style={{ fontWeight: 500, display: 'flex', gap: 8, alignItems: 'center' }}>
                          {x.displayName || x.username} {x.id === me?.id && <span className="a-faint">(deg)</span>}
                          {x.skjoldLinked && (
                            <APill tone="gold">
                              <AIcon name="shield" size={11} /> Skjold
                            </APill>
                          )}
                        </div>
                        {x.displayName && x.displayName !== x.username && <div className="a-faint mono" style={{ fontSize: 12 }}>{x.username}</div>}
                      </div>
                    </div>
                  </td>
                  <td>
                    <APill tone={x.isAdmin ? 'gold' : undefined}>{x.isAdmin ? 'Administrator' : x.isKid ? 'Barn' : 'Bruker'}</APill>
                  </td>
                  <td>
                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                      {x.isKid && <APill tone="green">Maks {x.maxRating === 'A' ? 'A' : `${x.maxRating} år`}</APill>}
                      {x.hasPin && <APill>PIN</APill>}
                      {x.inHousehold !== false ? <APill tone="blue">Husstand</APill> : <span className="a-faint">–</span>}
                    </div>
                  </td>
                  <td className="a-muted">{x.lastSeenAt ? fmtAgo(x.lastSeenAt) : 'aldri'}</td>
                  <td className="a-muted">{x.createdAt ? formatDateTime(x.createdAt) : '–'}</td>
                  <td>
                    <div className="a-actions">
                      {x.id !== me?.id && !x.isKid && (
                        <button className="abtn abtn--sm abtn--ghost" onClick={() => act(request(`/api/users/${encodeURIComponent(x.id)}`, { method: 'PATCH', body: { isAdmin: !x.isAdmin } }), x.isAdmin ? 'Ikke lenger administrator' : 'Er nå administrator')}>
                          {x.isAdmin ? 'Fjern admin' : 'Gjør til admin'}
                        </button>
                      )}
                      <button className="abtn abtn--sm abtn--ghost" onClick={() => setProfile(x)}>
                        Profil
                      </button>
                      <button className="abtn abtn--sm abtn--ghost" onClick={() => setPw(x)}>
                        Nytt passord
                      </button>
                      {x.id !== me?.id && (
                        <button className="abtn abtn--icon abtn--sm abtn--ghost" aria-label={`Slett ${x.username}`} onClick={() => window.confirm(`Slette brukeren «${x.username}»?`) && act(api.deleteUser(x.id), 'Brukeren er slettet')}>
                          <AIcon name="trash" size={15} />
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {adding && <NewUserSheet onClose={() => setAdding(false)} onDone={() => (setAdding(false), void u.reload())} />}
      {pw && <PasswordSheet user={pw} onClose={() => setPw(null)} />}
      {addingProfile && (
        <ProfileFormModal
          title="Ny husstandsprofil"
          onClose={() => setAddingProfile(false)}
          onSave={async (body) => {
            await profilesApi.create(body);
            setAddingProfile(false);
            void u.reload();
          }}
        />
      )}
      {profile && (
        <ProfileFormModal
          title={`Profil for ${profile.displayName || profile.username}`}
          hasPin={profile.hasPin}
          isAdminUser={profile.isAdmin}
          initial={{
            name: profile.displayName || profile.username,
            avatar: profile.avatar ?? undefined,
            isKid: !!profile.isKid,
            maxRating: profile.maxRating ?? '7',
            inHousehold: profile.inHousehold !== false,
          }}
          onClose={() => setProfile(null)}
          onSave={async (body) => {
            await profilesApi.update(profile.id, body);
            setProfile(null);
            void u.reload();
          }}
        />
      )}
    </>
  );
}

function NewUserSheet({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const [f, setF] = useState({ username: '', password: '', isAdmin: false });
  const [busy, setBusy] = useState(false);
  const notify = useToast();
  const save = async () => {
    setBusy(true);
    try {
      await api.createUser({ ...f, username: f.username.trim() });
      notify(`Bruker «${f.username.trim()}» opprettet`, 'success');
      onDone();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Sheet title="Legg til bruker" onClose={onClose} footer={<><button className="abtn" onClick={onClose}>Avbryt</button><button className="abtn abtn--primary" disabled={busy || !f.username.trim() || f.password.length < 4} onClick={() => void save()}>Opprett</button></>}>
      <label className="a-field"><span>Brukernavn</span><TextInput label="Brukernavn" value={f.username} onChange={(v) => setF({ ...f, username: v })} /></label>
      <label className="a-field"><span>Passord (minst 4 tegn)</span><TextInput type="password" label="Passord" value={f.password} onChange={(v) => setF({ ...f, password: v })} /></label>
      <Row label="Administrator" help="Kan endre innstillinger, biblioteker og brukere.">
        <Switch checked={f.isAdmin} onChange={(v) => setF({ ...f, isAdmin: v })} label="Administrator" />
      </Row>
    </Sheet>
  );
}

function PasswordSheet({ user, onClose }: { user: AdminUserRow; onClose: () => void }) {
  const [pw, setPw] = useState('');
  const notify = useToast();
  return (
    <Sheet
      title={`Nytt passord for ${user.username}`}
      onClose={onClose}
      footer={
        <>
          <button className="abtn" onClick={onClose}>Avbryt</button>
          <button className="abtn abtn--primary" disabled={pw.length < 4} onClick={() => request(`/api/users/${encodeURIComponent(user.id)}`, { method: 'PATCH', body: { password: pw } }).then(() => (notify('Passordet er endret – andre enheter er logget ut', 'success'), onClose()), (e) => notify(errorMessage(e), 'error'))}>
            Lagre
          </button>
        </>
      }
    >
      <label className="a-field"><span>Nytt passord</span><TextInput type="password" label="Nytt passord" value={pw} onChange={setPw} /></label>
      <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>Brukeren logges ut på alle andre enheter.</p>
    </Sheet>
  );
}

/* ───────────────────────────── Innlogging og sikkerhet */
export function LoginSecurityPage() {
  const { system } = useAuth();
  const a = system?.auth;
  return (
    <>
      <PageHeader title="Innlogging" crumb="Innlogging og sikkerhet" description="Måter å logge inn på serveren." />
      <Section title="Innloggingsmåter">
        <Row label="Passord" help="Brukernavn og passord – alltid tilgjengelig.">
          <APill tone="green"><Dot tone="green" /> På</APill>
        </Row>
        <Row label="Passkeys" help="Logg inn med Face ID, Touch ID eller sikkerhetsnøkkel. Krever HTTPS (eller localhost). Hver bruker legger til sine under Innstillinger › Konto.">
          <APill tone={a?.passkeys ? 'green' : 'amber'}>{a?.passkeys ? 'Tilgjengelig' : 'Krever HTTPS'}</APill>
        </Row>
        <Row label="Koble til en enhet" help="TV-er og nye enheter viser en kode eller QR som godkjennes fra en innlogget enhet.">
          <APill tone={a?.deviceLogin !== false ? 'green' : undefined}>{a?.deviceLogin !== false ? 'På' : 'Av'}</APill>
          <Link className="abtn abtn--sm" to="/link">Godkjenn kode</Link>
        </Row>
        <Row label="Logg inn med Skjold" help="Knappen vises i appene når klient-ID og hemmelighet er satt under.">
          <APill tone={a?.skjoldId.enabled ? 'green' : undefined}>{a?.skjoldId.enabled ? 'På' : 'Ikke satt opp'}</APill>
        </Row>
      </Section>
      <div className="a-section">
        <SkjoldIdServerSettings />
      </div>
    </>
  );
}

/* ───────────────────────────── Enheter og økter (alle brukere) */
export function DevicesAdminPage() {
  const d = usePoll(() => admin.devices(true), 0);
  return (
    <>
      <PageHeader title="Enheter og økter" crumb="Innlogging og sikkerhet" description="Alle innloggede enheter på serveren. «Logg ut» tilbakekaller enhetens nøkkel med en gang." />
      {d.error && !d.data ? <ErrorBox error={d.error} onRetry={d.reload} /> : !d.data ? <Loading /> : <DeviceTable devices={d.data} showUser onChanged={d.reload} />}
    </>
  );
}

export function deviceIcon(t: string) {
  return /tv|appletv|androidtv/i.test(t) ? 'tv' : /ios|android|phone|mobile/i.test(t) ? 'phone' : 'monitor';
}

export function DeviceTable({ devices, showUser, onChanged }: { devices: DeviceInfo[]; showUser?: boolean; onChanged: () => void }) {
  const notify = useToast();
  const { logout } = useAuth();
  if (!devices.length) return <div className="agroup"><Empty title="Ingen enheter" /></div>;
  const revoke = async (x: DeviceInfo) => {
    if (!window.confirm(x.current ? 'Logge ut denne enheten (deg selv)?' : `Logge ut «${x.name}»?`)) return;
    try {
      const r = await admin.revokeDevice(x.id);
      if (r.current) return void logout();
      notify('Enheten er logget ut', 'success');
      onChanged();
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  return (
    <div className="atable-wrap">
      <table className="atable">
        <thead>
          <tr>
            <th>Enhet</th>
            {showUser && <th>Bruker</th>}
            <th>Type</th>
            <th>Sist brukt</th>
            <th>IP-adresse</th>
            <th />
          </tr>
        </thead>
        <tbody>
          {devices.map((x) => (
            <tr key={x.id}>
              <td>
                <div style={{ display: 'flex', gap: 10, alignItems: 'center' }}>
                  <AIcon name={deviceIcon(x.type)} />
                  <div>
                    <div style={{ fontWeight: 500 }}>
                      {x.name} {x.current && <APill tone="gold">Denne enheten</APill>}
                    </div>
                    {x.userAgent && <div className="a-faint" style={{ fontSize: 11.5, maxWidth: 360, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }} title={x.userAgent}>{x.userAgent}</div>}
                  </div>
                </div>
              </td>
              {showUser && <td>{x.username}</td>}
              <td className="a-muted">{x.type}</td>
              <td className="a-muted" title={x.lastSeenAt ?? ''}>{fmtAgo(x.lastSeenAt)}</td>
              <td className="mono a-muted">{x.ip ?? '–'}</td>
              <td>
                <div className="a-actions">
                  <button className="abtn abtn--sm abtn--danger" onClick={() => void revoke(x)}>
                    Logg ut
                  </button>
                </div>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/* ───────────────────────────── Skjold Cloud */
export function CloudPage() {
  return (
    <>
      <PageHeader title="Skjold Cloud" crumb="Server" description="Koble serveren til Skjold-hjem for «Logg inn med Skjold», brukersynk og ekstern tilgang uten portåpning." />
      <div className="a-section">
        <CloudSettings />
      </div>
    </>
  );
}

/* ───────────────────────────── Motor */
export function EnginePage() {
  return (
    <>
      <PageHeader title="Motor" crumb="Integrasjoner" description="Skjolds innebygde motor, eller Jellyfin under panseret for skanning, metadata, transkoding og plugins." />
      <div className="a-section">
        <EngineSettings />
      </div>
    </>
  );
}

/* ───────────────────────────── Plugins (Silo cards) */
type PFilter = 'all' | 'attention' | 'update' | 'off';
const ATTN = new Set(['malfunctioned', 'restart', 'notSupported']);

export function PluginsPage() {
  const status = usePoll(() => engineApi.status(), 0);
  const ready = status.data?.mode === 'jellyfin' && status.data.ready;
  const inst = usePoll(() => (ready ? engineApi.plugins() : Promise.resolve([] as InstalledPlugin[])), 0, [ready]);
  const cat = usePoll(() => (ready ? engineApi.catalog() : Promise.resolve([] as CatalogPlugin[])), 0, [ready]);
  const [tab, setTab] = useState<'installed' | 'catalog'>('installed');
  const [q, setQ] = useState('');
  const [filter, setFilter] = useState<PFilter>('all');
  const [cfg, setCfg] = useState<InstalledPlugin | null>(null);
  const [repos, setRepos] = useState(false);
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
  const catalog = (cat.data ?? []).filter((p) => !n || p.name.toLowerCase().includes(n) || p.description.toLowerCase().includes(n) || p.category.toLowerCase().includes(n));
  const act = (p: Promise<unknown>, ok: string) => p.then(() => (notify(ok, 'success'), void inst.reload(), void cat.reload()), (e) => notify(errorMessage(e), 'error'));

  if (status.data && status.data.mode !== 'jellyfin') {
    return (
      <>
        <PageHeader title="Plugins" crumb="Integrasjoner" description="Jellyfin-plugins: ekstra metadata­kilder, Intro Skipper, undertekst­leverandører." />
        <div className="agroup">
          <Empty title="Plugins krever Jellyfin som motor">
            <div className="a-muted">Bytt til Jellyfin under Integrasjoner › Motor for å installere plugins.</div>
            <Link className="abtn abtn--sm" style={{ marginTop: 12 }} to="/admin/integrasjoner/motor">Gå til Motor</Link>
          </Empty>
        </div>
      </>
    );
  }
  return (
    <>
      <PageHeader
        title="Plugins"
        crumb="Integrasjoner"
        description="Jellyfin-plugins: installer, oppdater og konfigurer."
        actions={
          <>
            <button className="abtn" onClick={() => setRepos(true)}>Plugin-kilder</button>
            <button className="abtn abtn--primary" onClick={() => (cat.reload(), inst.reload(), notify('Ser etter oppdateringer …', 'info'))}>
              <AIcon name="refresh" size={15} /> Se etter oppdateringer
            </button>
          </>
        }
      />
      {status.data?.restartRequired && (
        <div className="a-attn" style={{ padding: '12px 18px', display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <span>Jellyfin må startes på nytt for at endringene skal gjelde.</span>
          <button className="abtn abtn--sm" onClick={() => act(engineApi.restart(), 'Jellyfin starter på nytt')}>Start på nytt</button>
        </div>
      )}
      <div className="a-filters">
        <Seg value={tab} onChange={setTab} options={[{ value: 'installed', label: <>Installert<span className="num">{inst.data?.length ?? 0}</span></> }, { value: 'catalog', label: <>Katalog<span className="num">{cat.data?.length ?? 0}</span></> }]} />
        <input className="ainput" style={{ height: 34 }} placeholder="Søk i plugins" aria-label="Søk i plugins" value={q} onChange={(e) => setQ(e.target.value)} />
        {tab === 'installed' &&
          ([['all', 'Alle'], ['attention', 'Trenger oppmerksomhet'], ['update', 'Oppdatering tilgjengelig'], ['off', 'Av']] as const).map(([v, label]) => (
            <button key={v} className={`a-fpill ${filter === v ? 'is-on' : ''}`} onClick={() => setFilter(v)}>
              {label}
            </button>
          ))}
      </div>
      {!status.data || (tab === 'installed' ? !inst.data : !cat.data) ? (
        status.error || inst.error || cat.error ? <ErrorBox error={status.error ?? inst.error ?? cat.error} onRetry={() => (status.reload(), inst.reload(), cat.reload())} /> : <Loading />
      ) : tab === 'installed' ? (
        installed.length === 0 ? (
          <div className="agroup"><Empty title="Ingen plugins her" /></div>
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
                      <div className="num a-faint" style={{ fontSize: 12 }}>v{p.version}{up && <> → <span style={{ color: 'var(--a-gold-2)' }}>v{up.versions[0]!.version}</span></>}</div>
                    </div>
                  </div>
                  <div className="a-plugin__desc">{p.description || 'Ingen beskrivelse.'}</div>
                  <div className="a-plugin__foot">
                    <span style={{ display: 'flex', alignItems: 'center', gap: 7, fontSize: 12.5 }} className="a-muted">
                      <Dot tone={tone} /> {{ active: 'Aktiv', restart: 'Omstart kreves', disabled: 'Av', malfunctioned: 'Feilet', notSupported: 'Ikke støttet', superseded: 'Erstattet', deleted: 'Avinstalleres' }[p.status] ?? p.status}
                    </span>
                    <span className="a-caps">
                      {p.hasConfiguration && <span title="Har innstillinger"><AIcon name="settings" size={14} /></span>}
                      {p.canUninstall && <span title="Kan avinstalleres"><AIcon name="trash" size={14} /></span>}
                    </span>
                  </div>
                  <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                    {up && <button className="abtn abtn--sm abtn--gold" onClick={() => act(engineApi.install({ guid: up.guid, name: up.name, version: up.versions[0]!.version, repositoryUrl: up.versions[0]!.repositoryUrl }), `Oppdaterer ${p.name}`)}>Oppdater</button>}
                    {p.hasConfiguration && <button className="abtn abtn--sm" onClick={() => setCfg(p)}>Konfigurer</button>}
                    {p.status !== 'deleted' && <button className="abtn abtn--sm" onClick={() => act(engineApi.setEnabled(p, p.status === 'disabled'), p.status === 'disabled' ? 'Slått på' : 'Slått av')}>{p.status === 'disabled' ? 'Slå på' : 'Slå av'}</button>}
                    {p.canUninstall && <button className="abtn abtn--sm abtn--danger" onClick={() => window.confirm(`Avinstallere ${p.name}?`) && act(engineApi.uninstall(p), `${p.name} avinstalleres`)}>Avinstaller</button>}
                  </div>
                </article>
              );
            })}
          </div>
        )
      ) : catalog.length === 0 ? (
        <div className="agroup"><Empty title="Ingen treff i katalogen" /></div>
      ) : (
        <div className="a-plugins">
          {catalog.map((p) => (
            <article key={p.guid} className="a-plugin">
              <div className="a-plugin__top">
                <Initials name={p.name} src={p.imageUrl ? imageUrl(p.imageUrl) : null} />
                <div style={{ minWidth: 0 }}>
                  <div className="a-plugin__name">{p.name}</div>
                  <div className="a-faint" style={{ fontSize: 12 }}>{p.category}{p.versions[0] && <span className="num"> · v{p.versions[0].version}</span>}</div>
                </div>
              </div>
              <div className="a-plugin__desc">{p.description || p.overview}</div>
              <div className="a-plugin__foot">
                <span className="a-faint" style={{ fontSize: 12 }}>{p.versions[0]?.repositoryName ?? p.owner ?? ''}</span>
                {p.installed ? (
                  <APill tone="green">Installert{p.installedVersion ? ` v${p.installedVersion}` : ''}</APill>
                ) : (
                  <button className="abtn abtn--sm abtn--primary" disabled={!p.versions[0]} onClick={() => act(engineApi.install({ guid: p.guid, name: p.name, version: p.versions[0]?.version, repositoryUrl: p.versions[0]?.repositoryUrl }), `Installerer ${p.name}`)}>
                    Installer
                  </button>
                )}
              </div>
            </article>
          ))}
        </div>
      )}
      {cfg && <PluginConfigDrawer p={cfg} onClose={() => setCfg(null)} />}
      {repos && (
        <Drawer title="Plugin-kilder" onClose={() => (setRepos(false), cat.reload())}>
          <PluginsSettings />
        </Drawer>
      )}
    </>
  );
}

function PluginConfigDrawer({ p, onClose }: { p: InstalledPlugin; onClose: () => void }) {
  const c = usePoll(() => engineApi.configuration(p.id), 0);
  const [text, setText] = useState<string | null>(null);
  const notify = useToast();
  const value = text ?? (c.data ? JSON.stringify(c.data, null, 2) : '');
  const save = () => {
    let parsed: unknown;
    try {
      parsed = JSON.parse(value);
    } catch {
      return notify('Ugyldig JSON', 'error');
    }
    engineApi.saveConfiguration(p.id, parsed).then(() => (notify('Innstillingene er lagret', 'success'), onClose()), (e) => notify(errorMessage(e), 'error'));
  };
  return (
    <Drawer title={`${p.name} – innstillinger`} onClose={onClose} footer={<><button className="abtn" onClick={onClose}>Avbryt</button><button className="abtn abtn--primary" disabled={text === null} onClick={save}>Lagre endringer</button></>}>
      {c.error ? <ErrorBox error={c.error} /> : !c.data ? <Loading /> : <textarea className="a-pre" style={{ minHeight: '60vh', width: '100%', color: 'var(--a-text)' }} spellCheck={false} value={value} onChange={(e) => setText(e.target.value)} aria-label="Plugin-innstillinger (JSON)" />}
    </Drawer>
  );
}

/* ───────────────────────────── Leverandører */
const STATUS: Record<ProviderInfo['status'], [string, 'green' | 'amber' | undefined]> = { connected: ['Tilkoblet', 'green'], needsSetup: ['Trenger oppsett', 'amber'], disconnected: ['Ikke tilkoblet', undefined] };

export function ProvidersPage() {
  const p = usePoll(() => admin.providers(), 0);
  const [sheet, setSheet] = useState<'opensubtitles' | 'tmdb' | null>(null);
  const jf = p.data?.engine === 'jellyfin';
  const Prov = ({ x, icon, onSetup, setupLabel }: { x: ProviderInfo; icon: 'subtitles' | 'wand' | 'film'; onSetup?: () => void; setupLabel?: string }) => (
    <div className="a-prov">
      <span className="a-avatar" style={{ background: 'var(--a-surface-3)', color: 'var(--a-gold-2)' }}>
        <AIcon name={icon} size={18} />
      </span>
      <div style={{ minWidth: 0 }}>
        <div style={{ fontWeight: 500 }}>{x.name}</div>
        <div className="a-prov__status">
          <Dot tone={STATUS[x.status][1]} /> {STATUS[x.status][0]}
          {x.detail && <span className="a-faint">· {x.detail}</span>}
        </div>
      </div>
      {onSetup ? (
        <button className={`abtn abtn--sm ${x.status === 'connected' ? '' : 'abtn--primary'}`} onClick={onSetup}>
          {setupLabel ?? (x.status === 'connected' ? 'Endre' : x.status === 'needsSetup' ? 'Sett opp' : 'Koble til')}
        </button>
      ) : (
        <span />
      )}
    </div>
  );
  return (
    <>
      <PageHeader title="Leverandører" crumb="Integrasjoner" description="Hvor Skjold henter undertekster, markører og metadata." />
      {p.error && !p.data ? (
        <ErrorBox error={p.error} onRetry={p.reload} />
      ) : !p.data ? (
        <Loading />
      ) : (
        <>
          <div className="a-two">
            <div>
              <h2>Undertekstleverandører</h2>
              <p>Søk og last ned undertekster fra spilleren og detaljsiden. Språkene du velger søkes først.</p>
            </div>
            <div className="agroup">
              {p.data.subtitles.map((x) => (
                <Prov key={x.id} x={x} icon="subtitles" onSetup={() => setSheet('opensubtitles')} />
              ))}
            </div>
          </div>
          <div className="a-two">
            <div>
              <h2>Markørleverandører</h2>
              <p>Finner intro og rulletekst for «Hopp over intro» og «Neste episode».</p>
            </div>
            <div className="agroup">
              {p.data.markers.map((x) => (
                <div key={x.id} className="a-prov">
                  <span className="a-avatar" style={{ background: 'var(--a-surface-3)', color: 'var(--a-gold-2)' }}><AIcon name="wand" size={18} /></span>
                  <div>
                    <div style={{ fontWeight: 500 }}>{x.name}</div>
                    <div className="a-prov__status"><Dot tone="green" /> Alltid på <span className="a-faint">· {x.detail}</span></div>
                  </div>
                  <Link className="abtn abtn--sm" to="/admin/avspilling/hopp-over-markorer">Markører</Link>
                </div>
              ))}
            </div>
          </div>
          <div className="a-two">
            <div>
              <h2>Metadata</h2>
              <p>Titler, beskrivelser, omslag og rollelister. {jf ? 'Med Jellyfin som motor kommer flere kilder som plugins.' : ''}</p>
            </div>
            <div className="agroup">
              {p.data.metadata.map((x) => (
                <Prov key={x.id} x={x} icon="film" onSetup={jf ? undefined : () => setSheet('tmdb')} />
              ))}
              {jf && (
                <div className="a-prov">
                  <span />
                  <span className="a-muted">Flere metadatakilder (TVDB, OMDb, AniDB …)</span>
                  <Link className="abtn abtn--sm" to="/admin/integrasjoner/plugins">Plugins →</Link>
                </div>
              )}
            </div>
          </div>
        </>
      )}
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
          <button className="abtn" onClick={() => admin.testOpenSubtitles().then((r) => setTest(r.ok ? `✓ ${r.detail}` : `✕ ${r.error}`), (e) => setTest(`✕ ${errorMessage(e)}`))} disabled={f.dirty}>
            Test tilkobling
          </button>
          <button className="abtn abtn--primary" disabled={!f.dirty || f.saving} onClick={() => void f.save().then(() => setTest(null))}>
            Lagre
          </button>
        </>
      }
    >
      {!s ? (
        <Loading />
      ) : (
        <>
          <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>Lag en gratis konto og en API-nøkkel på opensubtitles.com → Konto → API-forbrukere. Hemmelige verdier vises maskert.</p>
          <label className="a-field"><span>API-nøkkel</span><TextInput mono label="API-nøkkel" value={s.openSubtitlesApiKey} onChange={(v) => f.set('openSubtitlesApiKey', v)} /></label>
          <label className="a-field"><span>Brukernavn</span><TextInput label="Brukernavn" value={s.openSubtitlesUsername} onChange={(v) => f.set('openSubtitlesUsername', v)} /></label>
          <label className="a-field"><span>Passord</span><TextInput type="password" label="Passord" value={s.openSubtitlesPassword} onChange={(v) => f.set('openSubtitlesPassword', v)} /></label>
          <label className="a-field"><span>Undertekstspråk (i rekkefølge)</span><TextInput mono label="Undertekstspråk" value={s.subtitleLanguages} onChange={(v) => f.set('subtitleLanguages', v)} placeholder="nor,eng" /></label>
          {test && <div className={test.startsWith('✓') ? '' : 'a-muted'} style={{ fontSize: 13, color: test.startsWith('✓') ? 'var(--a-green)' : 'var(--a-red)' }}>{test}</div>}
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
    <Sheet title="TMDB" onClose={onClose} footer={<button className="abtn abtn--primary" disabled={!f.dirty || f.saving} onClick={() => void f.save().then(onClose)}>Lagre</button>}>
      {!s ? (
        <Loading />
      ) : (
        <>
          <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>Gratis nøkkel på themoviedb.org → Innstillinger → API. Brukes for omslag, beskrivelser og rollelister.</p>
          <label className="a-field"><span>API-nøkkel (v3) eller lesetoken (v4)</span><TextInput mono label="TMDB API-nøkkel" value={s.tmdbApiKey} onChange={(v) => f.set('tmdbApiKey', v)} /></label>
        </>
      )}
    </Sheet>
  );
}
