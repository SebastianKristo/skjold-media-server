// /settings – the user's own settings with a Plex-style sidebar: «<brukernavn>» (Konto, Enheter) and «Skjold Web»
// (per browser: Generelt, Kvalitet, Spiller, Feilsøking). Server administration lives under /admin.
import { useEffect, useMemo, useState } from 'react';
import { Link, Navigate, useLocation, useNavigate, useParams } from 'react-router-dom';
import type { Preferences, QualityId, SubtitleMode } from '../../api/types';
import { admin } from '../../api/admin';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { LANGUAGE_CHOICES } from '../../utils/format';
import { errorMessage, useMediaQuery } from '../../utils/hooks';
import { getWebPrefs, setWebPrefs, type WebPrefs, type WebQuality } from '../../utils/webPrefs';
import { AdvancedProvider, AIcon, Dot, PageHeader, Row, SaveBar, Section, Select, Switch, usePoll } from '../admin/ui';
import { DeviceTable } from '../admin/IntegrationPages';
import { AccountSettings } from './AccountSettings';
import { profilesApi } from '../../api/arr';
import { useProfiles } from '../../components/ProfilePicker';
import { SUB_BG, SUB_SIZE } from './subtitleStyle';
import '../../styles/admin.css';

const PAGES = [
  { section: 'konto', page: 'konto', label: 'Konto', group: 'user' },
  { section: 'konto', page: 'enheter', label: 'Enheter', group: 'user' },
  { section: 'web', page: 'generelt', label: 'Generelt', group: 'web' },
  { section: 'web', page: 'kvalitet', label: 'Kvalitet', group: 'web' },
  { section: 'web', page: 'spiller', label: 'Spiller', group: 'web' },
  { section: 'web', page: 'feilsoking', label: 'Feilsøking', group: 'web' },
] as const;

/** Old ?tab= links (apps, Skjold-ID return «/settings?tab=account», banners) → new routes. */
const LEGACY: Record<string, string> = {
  account: '/settings/konto/konto',
  playback: '/settings/web/spiller',
  libraries: '/admin/biblioteker/biblioteker',
  users: '/admin/brukere',
  server: '/admin/server/generelt',
  engine: '/admin/integrasjoner/motor',
  plugins: '/admin/integrasjoner/plugins',
  tasks: '/admin/logger/oppgaver',
};

export function SettingsPage() {
  const { user, system } = useAuth();
  const { section, page } = useParams();
  const loc = useLocation();
  const mobile = useMediaQuery('(max-width: 900px)');
  const params = new URLSearchParams(loc.search);
  const legacy = params.get('tab');
  if (legacy) {
    params.delete('tab');
    const rest = params.toString();
    return <Navigate to={`${LEGACY[legacy] ?? '/settings/konto/konto'}${rest ? `?${rest}` : ''}`} replace />;
  }
  const current = PAGES.find((p) => p.section === section && p.page === page);
  if (!current && !mobile) return <Navigate to="/settings/konto/konto" replace />;
  if (!user) return null;

  return (
    <div className={`uset ${current ? 'has-page' : ''}`}>
      <nav className="uset-side" aria-label="Innstillinger">
        <div className="uset-side__group">
          <AIcon name="user" size={13} /> {user.username}
        </div>
        {PAGES.filter((p) => p.group === 'user').map((p) => (
          <SideLink key={p.page} p={p} active={current === p} />
        ))}
        <div className="uset-side__group">
          <AIcon name="globe" size={13} /> Skjold Web
        </div>
        {PAGES.filter((p) => p.group === 'web').map((p) => (
          <SideLink key={p.page} p={p} active={current === p} />
        ))}
        {user.isAdmin && (
          <Link to="/admin/dashbord" className="uset-admin">
            <AIcon name="server" size={18} />
            <div style={{ flex: 1 }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 600 }}>
                {system?.name ?? 'Server'} <Dot tone="green" />
              </div>
              <small>Administrer server</small>
            </div>
            <AIcon name="chevron" size={14} />
          </Link>
        )}
      </nav>
      <main className="uset-main">
        <Link to="/settings" className="a-mback">
          <AIcon name="chevronLeft" size={16} /> Innstillinger
        </Link>
        {current && <SettingsBody page={current.page} />}
      </main>
    </div>
  );
}

function SideLink({ p, active }: { p: (typeof PAGES)[number]; active: boolean }) {
  return (
    <Link to={`/settings/${p.section}/${p.page}`} className={`adm-link ${active ? 'is-active' : ''}`} aria-current={active ? 'page' : undefined} data-nav>
      {p.label}
      <AIcon name="chevron" size={14} className="adm-link__chev" />
    </Link>
  );
}

function SettingsBody({ page }: { page: string }) {
  const [adv, setAdv] = useState(false);
  return (
    <AdvancedProvider open={adv} toggle={() => setAdv((a) => !a)}>
      {page === 'konto' && (
        <>
          <PageHeader title="Konto" description="Passord, passkeys, Skjold-konto og innlogging på andre enheter." />
          <div className="uset-legacy">
            <AccountSettings />
          </div>
        </>
      )}
      {page === 'enheter' && <MyDevices />}
      {(page === 'generelt' || page === 'kvalitet' || page === 'spiller' || page === 'feilsoking') && <WebPrefsPage page={page} />}
    </AdvancedProvider>
  );
}

function MyDevices() {
  const d = usePoll(() => admin.devices(false), 0);
  return (
    <>
      <PageHeader title="Enheter" description="Enheter som er logget inn på kontoen din. «Logg ut» tilbakekaller tilgangen med en gang." />
      <HouseholdDevice />
      {d.data ? <DeviceTable devices={d.data} onChanged={d.reload} /> : d.error ? <div className="a-muted">{errorMessage(d.error)}</div> : <div className="a-muted">Laster …</div>}
    </>
  );
}

/** «Del enheten med husstanden» (docs/PROFILES.md): this browser shows «Hvem ser på?» and can switch profiles without passwords. */
function HouseholdDevice() {
  const { device, refreshDevice } = useProfiles();
  const notify = useToast();
  const [busy, setBusy] = useState(false);
  if (!device) return null;
  const toggle = async (on: boolean) => {
    setBusy(true);
    try {
      await profilesApi.setDevice(on);
      refreshDevice();
      notify(on ? 'Enheten deles nå med husstanden' : 'Enheten deles ikke lenger', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Section title="Denne enheten">
      <Row
        label="Del enheten med husstanden"
        help="Viser «Hvem ser på?» når Skjold åpnes, og lar alle i husstanden bytte til sin egen profil uten passord. Profiler med PIN-kode krever koden."
        disabledReason={device.canChange ? null : 'Bare en administrator kan dele en enhet med husstanden.'}
      >
        <Switch checked={device.householdDevice} onChange={(v) => void toggle(v)} label="Del enheten med husstanden" disabled={busy || !device.canChange} />
      </Row>
    </Section>
  );
}

/* ───────────────────────────── Skjold Web */
type ServerPrefs = Pick<Preferences, 'autoPlayNext' | 'autoSkipIntro' | 'audioLanguage' | 'subtitleLanguage' | 'subtitleMode'>;

const QUALITY_OPTIONS: { value: WebQuality; label: string }[] = [
  { value: 'auto', label: 'Auto' },
  { value: 'original', label: 'Original' },
  { value: '1080p-20', label: '20 Mbps (1080p)' },
  { value: '1080p-8', label: '8 Mbps (1080p)' },
  { value: '1080p-4', label: '4 Mbps (1080p)' },
  { value: '1080p-2', label: '2 Mbps (1080p)' },
  { value: '720p-2', label: '720p 2 Mbps' },
];

const SUB_MODES: { value: SubtitleMode; label: string }[] = [
  { value: 'auto', label: 'Automatisk (når lyden er på et annet språk)' },
  { value: 'always', label: 'Alltid' },
  { value: 'forcedOnly', label: 'Bare tvungne' },
  { value: 'off', label: 'Av' },
];

function WebPrefsPage({ page }: { page: 'generelt' | 'kvalitet' | 'spiller' | 'feilsoking' }) {
  const { user, system, updatePreferences } = useAuth();
  const notify = useToast();
  const navigate = useNavigate();
  const initialWeb = getWebPrefs();
  const initialServer: ServerPrefs = useMemo(() => {
    const p = user!.preferences;
    return { autoPlayNext: p.autoPlayNext, autoSkipIntro: p.autoSkipIntro, audioLanguage: p.audioLanguage, subtitleLanguage: p.subtitleLanguage, subtitleMode: p.subtitleMode };
  }, [user]);
  const [web, setWeb] = useState<WebPrefs>(initialWeb);
  const [srv, setSrv] = useState<ServerPrefs>(initialServer);
  const [saving, setSaving] = useState(false);
  const [base, setBase] = useState({ web: initialWeb, srv: initialServer });
  useEffect(() => setBase((b) => ({ ...b, srv: initialServer })), [initialServer]);
  const dirty = JSON.stringify(web) !== JSON.stringify(base.web) || JSON.stringify(srv) !== JSON.stringify(base.srv);
  const w = <K extends keyof WebPrefs>(k: K, v: WebPrefs[K]) => setWeb((x) => ({ ...x, [k]: v }));
  const s = <K extends keyof ServerPrefs>(k: K, v: ServerPrefs[K]) => setSrv((x) => ({ ...x, [k]: v }));

  const save = async () => {
    setSaving(true);
    try {
      // Quality: an explicit choice is also stored as the account preference (used by the apps); «Auto» stays per browser.
      const patch: Partial<Preferences> = {};
      for (const k of Object.keys(srv) as (keyof ServerPrefs)[]) if (JSON.stringify(srv[k]) !== JSON.stringify(base.srv[k])) (patch as Record<string, unknown>)[k] = srv[k];
      if (web.qualityHome !== base.web.qualityHome && web.qualityHome !== 'auto') patch.qualityWifi = web.qualityHome as QualityId;
      if (web.qualityAway !== base.web.qualityAway && web.qualityAway !== 'auto') patch.qualityCellular = web.qualityAway as QualityId;
      if (Object.keys(patch).length) await updatePreferences(patch);
      setWebPrefs(web);
      setBase({ web, srv });
      notify('Endringene er lagret', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setSaving(false);
    }
  };
  const langs = [{ value: '', label: 'Originalspråk' }, ...LANGUAGE_CHOICES.map((l) => ({ value: l.code, label: l.name }))];

  return (
    <>
      {page === 'generelt' && (
        <>
          <PageHeader title="Generelt" crumb="Skjold Web" description="Gjelder bare denne nettleseren." />
          <Section>
            <Row label="Tidsformat" help="Klokkeslett i spilleren, aktivitet og logger.">
              <Select label="Tidsformat" value={web.timeFormat} onChange={(v) => w('timeFormat', v)} options={[{ value: '24h', label: '24 t (21:30)' }, { value: '12h', label: '12 t (9:30 PM)' }]} />
            </Row>
            <Row label="Husk valgt fane" help="Åpne Anbefalt, Bibliotek eller Kategorier slik du sist forlot hvert bibliotek.">
              <Switch checked={web.rememberTab} onChange={(v) => w('rememberTab', v)} label="Husk valgt fane" />
            </Row>
          </Section>
        </>
      )}
      {page === 'kvalitet' && (
        <>
          <PageHeader title="Kvalitet" crumb="Skjold Web" description="Standardkvalitet for avspilling i nettleseren. Du kan alltid endre den i spilleren." />
          <Section>
            <Row label="Standardkvalitet hjemme" help="På samme nettverk som serveren. Auto = kvaliteten lagret på kontoen for Wi‑Fi (standard Original). Et fast valg lagres også på kontoen.">
              <Select label="Standardkvalitet hjemme" value={web.qualityHome} onChange={(v) => w('qualityHome', v)} options={QUALITY_OPTIONS} />
            </Row>
            <Row label="Standardkvalitet utenfra" help={`Via internett eller mobildata. Auto = kontoens kvalitet for mobildata (standard 720p 3 Mbps). ${system?.isRemote ? 'Du er utenfra nå.' : 'Du er hjemme nå.'}`}>
              <Select label="Standardkvalitet utenfra" value={web.qualityAway} onChange={(v) => w('qualityAway', v)} options={QUALITY_OPTIONS} />
            </Row>
            <Row label="Juster automatisk på tregt nett" help="Går ned én kvalitet når avspillingen stopper for å laste flere ganger.">
              <Switch checked={web.autoAdjustSlow} onChange={(v) => w('autoAdjustSlow', v)} label="Juster automatisk på tregt nett" />
            </Row>
          </Section>
        </>
      )}
      {page === 'spiller' && (
        <>
          <PageHeader title="Spiller" crumb="Skjold Web" description="Neste episode, intro, undertekster og språk. Språk og autospill gjelder kontoen din på alle enheter." />
          <Section title="Serier">
            <Row label="Spill av neste episode automatisk" help="Lagres på kontoen.">
              <Switch checked={srv.autoPlayNext} onChange={(v) => s('autoPlayNext', v)} label="Spill av neste episode automatisk" />
            </Row>
            {srv.autoPlayNext && (
              <Row label="Nedtelling" help="Sekunder før neste episode starter.">
                <Select label="Nedtelling" value={web.nextCountdown} onChange={(v) => w('nextCountdown', v)} options={[5, 10, 15, 20, 30].map((n) => ({ value: n, label: `${n} sekunder` }))} />
              </Row>
            )}
            <Row label="Hopp over intro automatisk" help="Ellers vises knappen «Hopp over intro». Lagres på kontoen.">
              <Switch checked={srv.autoSkipIntro} onChange={(v) => s('autoSkipIntro', v)} label="Hopp over intro automatisk" />
            </Row>
          </Section>
          <Section title="Undertekster">
            <Row label="Størrelse">
              <Select label="Undertekststørrelse" value={web.subtitleSize} onChange={(v) => w('subtitleSize', v)} options={[{ value: 'small', label: 'Liten' }, { value: 'normal', label: 'Normal' }, { value: 'large', label: 'Stor' }, { value: 'xlarge', label: 'Ekstra stor' }]} />
            </Row>
            <Row label="Bakgrunn">
              <Select label="Undertekstbakgrunn" value={web.subtitleBackground} onChange={(v) => w('subtitleBackground', v)} options={[{ value: 'none', label: 'Ingen' }, { value: 'shadow', label: 'Skygge' }, { value: 'translucent', label: 'Halvgjennomsiktig' }, { value: 'solid', label: 'Svart' }]} />
            </Row>
            <Row label="Posisjon">
              <Select label="Underteksposisjon" value={web.subtitlePosition} onChange={(v) => w('subtitlePosition', v)} options={[{ value: 'bottom', label: 'Nederst' }, { value: 'raised', label: 'Litt høyere' }, { value: 'top', label: 'Øverst' }]} />
            </Row>
            <Row label="Forhåndsvisning">
              <SubtitlePreview prefs={web} />
            </Row>
          </Section>
          <Section title="Språk">
            <Row label="Standard lydspråk">
              <Select label="Standard lydspråk" value={srv.audioLanguage ?? ''} onChange={(v) => s('audioLanguage', v || null)} options={langs} />
            </Row>
            <Row label="Standard undertekstspråk">
              <Select label="Standard undertekstspråk" value={srv.subtitleLanguage ?? ''} onChange={(v) => s('subtitleLanguage', v || null)} options={[{ value: '', label: 'Ingen' }, ...LANGUAGE_CHOICES.map((l) => ({ value: l.code, label: l.name }))]} />
            </Row>
            <Row label="Vis undertekster">
              <Select label="Vis undertekster" value={srv.subtitleMode} onChange={(v) => s('subtitleMode', v)} options={SUB_MODES} />
            </Row>
          </Section>
        </>
      )}
      {page === 'feilsoking' && (
        <>
          <PageHeader title="Feilsøking" crumb="Skjold Web" description="Informasjon og verktøy når noe ikke virker." />
          <Section title="Versjon">
            <Row label="Skjold Web">
              <span className="num">{import.meta.env.MODE === 'production' ? 'produksjon' : import.meta.env.MODE}</span>
            </Row>
            <Row label="Server" help={system?.name}>
              <span className="num">{system?.version ?? '–'}</span>
            </Row>
            <Row label="Nettleser" help={navigator.userAgent}>
              <span className="a-muted">{system?.isRemote ? 'Utenfra' : 'Hjemme'}</span>
            </Row>
          </Section>
          <Section title="Diagnostikk">
            <Row label="Loggnivå" help="Hva Skjold Web skriver til nettleserens konsoll.">
              <Select label="Loggnivå" value={web.logLevel} onChange={(v) => w('logLevel', v)} options={[{ value: 'error', label: 'Bare feil' }, { value: 'warn', label: 'Advarsler' }, { value: 'info', label: 'Info' }, { value: 'debug', label: 'Alt (feilsøking)' }]} />
            </Row>
            <Row label="Vis avspillingsstatistikk" help="Viser metode, oppløsning, bitrate, buffer og tapte bilder oppå videoen.">
              <Switch checked={web.showStats} onChange={(v) => w('showStats', v)} label="Vis avspillingsstatistikk" />
            </Row>
          </Section>
          {user?.isAdmin && (
            <button className="abtn" onClick={() => navigate('/admin/logger/serverlogg')}>
              Åpne serverloggen
            </button>
          )}
        </>
      )}
      <SaveBar dirty={dirty} saving={saving} onSave={() => void save()} onDiscard={() => (setWeb(base.web), setSrv(base.srv))} />
    </>
  );
}

function SubtitlePreview({ prefs }: { prefs: WebPrefs }) {
  const bg = SUB_BG[prefs.subtitleBackground];
  const pos = prefs.subtitlePosition === 'top' ? { top: 12 } : { bottom: prefs.subtitlePosition === 'raised' ? 34 : 10 };
  return (
    <div style={{ position: 'relative', width: 260, height: 110, borderRadius: 10, overflow: 'hidden', background: 'linear-gradient(135deg,#2b3a4a,#5a4630)' }} aria-hidden>
      <span style={{ position: 'absolute', left: 0, right: 0, textAlign: 'center', ...pos }}>
        <span style={{ background: bg.bg, textShadow: bg.shadow, color: '#fff', padding: '1px 5px', fontWeight: 600, fontSize: 13 * Number(SUB_SIZE[prefs.subtitleSize]) }}>Hei, er det noen her?</span>
      </span>
    </div>
  );
}
