// «Skjold Web» – this browser: Generelt, Avspilling, Undertekster. Most choices are stored in the browser; languages,
// autoplay and intro skip are account preferences (they follow you to the apps), and a fixed quality is saved on the account too.
import { useEffect, useMemo, useState } from 'react';
import type { Preferences, QualityId, SubtitleMode } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { LANGUAGE_CHOICES } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';
import { getWebPrefs, setWebPrefs, type WebPrefs, type WebQuality } from '../../utils/webPrefs';
import { APill, Page, Row, SaveBar, Section, Select, Toggle, useShowAdvanced } from './ui';
import { SUB_BG, SUB_SIZE } from './subtitleStyle';

type AccountPrefs = Pick<Preferences, 'autoPlayNext' | 'autoSkipIntro' | 'audioLanguage' | 'subtitleLanguage' | 'subtitleMode'>;

/** One draft for the browser prefs and the account prefs shown on a page. */
function useWebForm() {
  const { user, updatePreferences } = useAuth();
  const notify = useToast();
  const initialAccount: AccountPrefs = useMemo(() => {
    const p = user!.preferences;
    return { autoPlayNext: p.autoPlayNext, autoSkipIntro: p.autoSkipIntro, audioLanguage: p.audioLanguage, subtitleLanguage: p.subtitleLanguage, subtitleMode: p.subtitleMode };
  }, [user]);
  const [base, setBase] = useState({ web: getWebPrefs(), acc: initialAccount });
  const [web, setWeb] = useState<WebPrefs>(base.web);
  const [acc, setAcc] = useState<AccountPrefs>(initialAccount);
  const [saving, setSaving] = useState(false);
  useEffect(() => setBase((b) => ({ ...b, acc: initialAccount })), [initialAccount]);
  const dirty = JSON.stringify(web) !== JSON.stringify(base.web) || JSON.stringify(acc) !== JSON.stringify(base.acc);

  const save = async () => {
    setSaving(true);
    try {
      const patch: Partial<Preferences> = {};
      for (const k of Object.keys(acc) as (keyof AccountPrefs)[]) if (JSON.stringify(acc[k]) !== JSON.stringify(base.acc[k])) (patch as Record<string, unknown>)[k] = acc[k];
      // An explicit quality is also stored on the account (used by the apps); «Auto» stays per browser.
      if (web.qualityHome !== base.web.qualityHome && web.qualityHome !== 'auto') patch.qualityWifi = web.qualityHome as QualityId;
      if (web.qualityAway !== base.web.qualityAway && web.qualityAway !== 'auto') patch.qualityCellular = web.qualityAway as QualityId;
      if (Object.keys(patch).length) await updatePreferences(patch);
      setWebPrefs(web);
      setBase({ web, acc });
      notify('Endringene er lagret', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setSaving(false);
    }
  };
  const discard = () => {
    setWeb(base.web);
    setAcc(base.acc);
    notify('Endringene er forkastet', 'info');
  };
  return {
    web,
    acc,
    w: <K extends keyof WebPrefs>(k: K, v: WebPrefs[K]) => setWeb((x) => ({ ...x, [k]: v })),
    a: <K extends keyof AccountPrefs>(k: K, v: AccountPrefs[K]) => setAcc((x) => ({ ...x, [k]: v })),
    bar: <SaveBar dirty={dirty} saving={saving} onSave={() => void save()} onDiscard={discard} />,
  };
}

const ACCOUNT = <APill>Kontoen</APill>;

/* ───────────────────────────── Generelt */
export function WebGeneralPage() {
  const { system } = useAuth();
  const f = useWebForm();
  return (
    <Page title="Generelt" description="Gjelder bare denne nettleseren." advanced>
      <Section title="Visning">
        <Row label="Tidsformat" help="Klokkeslett i spilleren, aktivitet og logger.">
          <Select label="Tidsformat" value={f.web.timeFormat} onChange={(v) => f.w('timeFormat', v)} options={[{ value: '24h', label: '24 timer (21:30)' }, { value: '12h', label: '12 timer (9:30 PM)' }]} />
        </Row>
        <Row label="Husk valgt fane" help="Åpner Anbefalt, Bibliotek eller Kategorier slik du sist forlot hvert bibliotek.">
          <Toggle checked={f.web.rememberTab} onChange={(v) => f.w('rememberTab', v)} label="Husk valgt fane" />
        </Row>
      </Section>
      <Section title="Om">
        <Row label="Skjold Web" help={navigator.userAgent}>
          <span className="num a-muted">{import.meta.env.MODE === 'production' ? 'produksjon' : import.meta.env.MODE}</span>
        </Row>
        <Row label={system?.name ?? 'Server'} help={system?.isRemote ? 'Du er koblet til utenfra (via internett).' : 'Du er på samme nettverk som serveren.'}>
          <span className="num a-muted">{system?.version ?? '–'}</span>
        </Row>
        <Row label="Loggnivå" help="Hva Skjold Web skriver til nettleserens konsoll ved feilsøking." advanced>
          <Select
            label="Loggnivå"
            value={f.web.logLevel}
            onChange={(v) => f.w('logLevel', v)}
            options={[{ value: 'error', label: 'Bare feil' }, { value: 'warn', label: 'Advarsler' }, { value: 'info', label: 'Info' }, { value: 'debug', label: 'Alt' }]}
          />
        </Row>
      </Section>
      {f.bar}
    </Page>
  );
}

/* ───────────────────────────── Avspilling */
const QUALITY_OPTIONS: { value: WebQuality; label: string }[] = [
  { value: 'auto', label: 'Auto' },
  { value: 'original', label: 'Original' },
  { value: '1080p-20', label: '1080p · 20 Mbps' },
  { value: '1080p-8', label: '1080p · 8 Mbps' },
  { value: '1080p-4', label: '1080p · 4 Mbps' },
  { value: '1080p-2', label: '1080p · 2 Mbps' },
  { value: '720p-2', label: '720p · 2 Mbps' },
];

export function WebPlaybackPage() {
  const { system } = useAuth();
  const f = useWebForm();
  const adv = useShowAdvanced();
  const langs = [{ value: '', label: 'Originalspråk' }, ...LANGUAGE_CHOICES.map((l) => ({ value: l.code, label: l.name }))];
  return (
    <Page title="Avspilling" description="Kvalitet, neste episode og lyd. Du kan alltid endre kvaliteten i spilleren." advanced>
      <Section title="Kvalitet">
        <Row label="Kvalitet hjemme" help="På samme nettverk som serveren. Auto bruker kontoens valg (standard Original).">
          <Select label="Kvalitet hjemme" value={f.web.qualityHome} onChange={(v) => f.w('qualityHome', v)} options={QUALITY_OPTIONS} />
        </Row>
        <Row label="Kvalitet utenfra" help={`Via internett eller mobildata. Auto bruker kontoens valg (standard 720p). ${system?.isRemote ? 'Du er utenfra nå.' : 'Du er hjemme nå.'}`}>
          <Select label="Kvalitet utenfra" value={f.web.qualityAway} onChange={(v) => f.w('qualityAway', v)} options={QUALITY_OPTIONS} />
        </Row>
        <Row label="Juster automatisk på tregt nett" help="Går ned én kvalitet når videoen stopper for å laste flere ganger.">
          <Toggle checked={f.web.autoAdjustSlow} onChange={(v) => f.w('autoAdjustSlow', v)} label="Juster automatisk på tregt nett" />
        </Row>
      </Section>
      <Section title="Serier">
        <Row label={<>Spill av neste episode automatisk {ACCOUNT}</>} help="Starter neste episode etter en nedtelling.">
          <Toggle checked={f.acc.autoPlayNext} onChange={(v) => f.a('autoPlayNext', v)} label="Spill av neste episode automatisk" />
        </Row>
        {f.acc.autoPlayNext && (
          <Row label="Nedtelling" help="Sekunder før neste episode starter.">
            <Select label="Nedtelling" value={f.web.nextCountdown} onChange={(v) => f.w('nextCountdown', v)} options={[5, 10, 15, 20, 30].map((n) => ({ value: n, label: `${n} sekunder` }))} />
          </Row>
        )}
        <Row label={<>Hopp over intro automatisk {ACCOUNT}</>} help="Ellers vises knappen «Hopp over intro».">
          <Toggle checked={f.acc.autoSkipIntro} onChange={(v) => f.a('autoSkipIntro', v)} label="Hopp over intro automatisk" />
        </Row>
      </Section>
      <Section title="Lyd">
        <Row label={<>Lydspråk {ACCOUNT}</>} help="Lydsporet som velges når filmen eller episoden har flere.">
          <Select label="Lydspråk" value={f.acc.audioLanguage ?? ''} onChange={(v) => f.a('audioLanguage', v || null)} options={langs} />
        </Row>
      </Section>
      {adv && (
        <Section title="Feilsøking">
          <Row label="Vis avspillingsstatistikk" help="Viser metode, oppløsning, bitrate, buffer og tapte bilder oppå videoen." advanced>
            <Toggle checked={f.web.showStats} onChange={(v) => f.w('showStats', v)} label="Vis avspillingsstatistikk" />
          </Row>
        </Section>
      )}
      {f.bar}
    </Page>
  );
}

/* ───────────────────────────── Undertekster */
const SUB_MODES: { value: SubtitleMode; label: string }[] = [
  { value: 'auto', label: 'Når lyden er på et annet språk' },
  { value: 'always', label: 'Alltid' },
  { value: 'forcedOnly', label: 'Bare tvungne' },
  { value: 'off', label: 'Av' },
];

export function WebSubtitlesPage() {
  const f = useWebForm();
  return (
    <Page title="Undertekster" description="Språk og utseende. Språket gjelder kontoen din; utseendet bare denne nettleseren.">
      <Section title="Språk">
        <Row label={<>Vis undertekster {ACCOUNT}</>} help="Når undertekster slås på av seg selv.">
          <Select label="Vis undertekster" value={f.acc.subtitleMode} onChange={(v) => f.a('subtitleMode', v)} options={SUB_MODES} />
        </Row>
        <Row label={<>Undertekstspråk {ACCOUNT}</>} help="Språket som velges først.">
          <Select label="Undertekstspråk" value={f.acc.subtitleLanguage ?? ''} onChange={(v) => f.a('subtitleLanguage', v || null)} options={[{ value: '', label: 'Ingen' }, ...LANGUAGE_CHOICES.map((l) => ({ value: l.code, label: l.name }))]} />
        </Row>
      </Section>
      <Section title="Utseende">
        <div className="arow arow--preview">
          <SubtitlePreview prefs={f.web} />
        </div>
        <Row label="Størrelse">
          <Select label="Størrelse" value={f.web.subtitleSize} onChange={(v) => f.w('subtitleSize', v)} options={[{ value: 'small', label: 'Liten' }, { value: 'normal', label: 'Normal' }, { value: 'large', label: 'Stor' }, { value: 'xlarge', label: 'Ekstra stor' }]} />
        </Row>
        <Row label="Bakgrunn">
          <Select label="Bakgrunn" value={f.web.subtitleBackground} onChange={(v) => f.w('subtitleBackground', v)} options={[{ value: 'none', label: 'Ingen' }, { value: 'shadow', label: 'Skygge' }, { value: 'translucent', label: 'Halvgjennomsiktig' }, { value: 'solid', label: 'Svart' }]} />
        </Row>
        <Row label="Posisjon">
          <Select label="Posisjon" value={f.web.subtitlePosition} onChange={(v) => f.w('subtitlePosition', v)} options={[{ value: 'bottom', label: 'Nederst' }, { value: 'raised', label: 'Litt høyere' }, { value: 'top', label: 'Øverst' }]} />
        </Row>
      </Section>
      {f.bar}
    </Page>
  );
}

function SubtitlePreview({ prefs }: { prefs: WebPrefs }) {
  const bg = SUB_BG[prefs.subtitleBackground];
  const pos = prefs.subtitlePosition === 'top' ? { top: 16 } : { bottom: prefs.subtitlePosition === 'raised' ? 44 : 16 };
  return (
    <div className="subprev" aria-hidden>
      <span style={{ position: 'absolute', left: 0, right: 0, textAlign: 'center', ...pos }}>
        <span style={{ background: bg.bg, textShadow: bg.shadow, color: '#fff', padding: '2px 8px', fontWeight: 600, fontSize: 16 * Number(SUB_SIZE[prefs.subtitleSize]) }}>Hei, er det noen her?</span>
      </span>
    </div>
  );
}
