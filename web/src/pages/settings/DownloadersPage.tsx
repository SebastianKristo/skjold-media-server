// Server › Nedlastere: Sonarr and Radarr (docs/ARR.md) and who may request films and series.
import { useEffect, useState } from 'react';
import { arrApi, type ArrKind, type ArrTestResult, type ArrWebhookStatus } from '../../api/arr';
import type { AdminSettings } from '../../api/admin';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { AIcon, Button, Dot, fmtBytes, FormBody, Page, Row, Section, Seg, Select, TextField, Toggle, useSettingsForm } from './ui';

type Form = AdminSettings;

const INFO: Record<ArrKind, { name: string; port: number; what: string; color: string }> = {
  sonarr: { name: 'Sonarr', port: 8989, what: 'Serier: kommende episoder i kalenderen og nedlasting av serier, sesonger og episoder.', color: '#35c5f4' },
  radarr: { name: 'Radarr', port: 7878, what: 'Filmer: kino-, digitale og fysiske utgivelser i kalenderen og nedlasting av filmer.', color: '#ffc230' },
};

export function DownloadersPage() {
  const f = useSettingsForm();
  const { system } = useAuth();
  const form = f.form;
  const save = async () => {
    if (await f.save()) window.dispatchEvent(new Event('skjold:system-refresh'));
  };
  return (
    <Page title="Nedlastere" description="Koble til Sonarr og Radarr for kalenderen og for å søke etter og laste ned filmer og serier.">
      <FormBody f={{ ...f, save }}>
        {form && (
          <>
            <ArrCard kind="sonarr" form={form} set={f.set} configured={!!system?.arr?.sonarr} />
            <ArrCard kind="radarr" form={form} set={f.set} configured={!!system?.arr?.radarr} />
            <Section title="Forespørsler" description="Brukerne ber om innhold fra «Søk og last ned». Ventende forespørsler finner du under Status.">
              <Row label="Brukere kan be om innhold" help="Av: bare administratorer kan laste ned.">
                <Toggle checked={form.requestsEnabled} onChange={(v) => f.set('requestsEnabled', v)} label="Brukere kan be om innhold" />
              </Row>
              <Row label="Godkjenn automatisk" help="Hvem som får forespørslene sendt videre med en gang. De andre venter på godkjenning.">
                <Seg
                  label="Godkjenn automatisk"
                  value={form.requestsAutoApprove}
                  onChange={(v) => f.set('requestsAutoApprove', v)}
                  options={[
                    { value: 'admins', label: 'Bare administratorer' },
                    { value: 'everyone', label: 'Alle' },
                  ]}
                />
              </Row>
            </Section>
          </>
        )}
      </FormBody>
    </Page>
  );
}

function ArrCard({ kind, form, set, configured }: { kind: ArrKind; form: Form; set: <K extends keyof Form>(k: K, v: Form[K]) => void; configured: boolean }) {
  const info = INFO[kind];
  const notify = useToast();
  const url = kind === 'sonarr' ? form.sonarrUrl : form.radarrUrl;
  const hasKey = kind === 'sonarr' ? form.sonarrHasKey : form.radarrHasKey;
  const typedKey = (kind === 'sonarr' ? form.sonarrApiKey : form.radarrApiKey) ?? '';
  const [test, setTest] = useState<ArrTestResult | null>(null);
  const [testing, setTesting] = useState(false);

  const runTest = async (quiet = false) => {
    if (!url) return;
    setTesting(true);
    try {
      const r = await arrApi.test(kind, url, typedKey);
      setTest(r);
      if (!quiet) notify(r.ok ? `${info.name} ${r.version ?? ''} svarer` : r.error ?? 'Tilkoblingen feilet', r.ok ? 'success' : 'error');
    } catch (e) {
      setTest({ ok: false, error: errorMessage(e) });
    } finally {
      setTesting(false);
    }
  };
  // a configured server fills its selects right away
  useEffect(() => {
    if (configured && url && hasKey) void runTest(true);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [configured]);

  const qp = kind === 'sonarr' ? form.sonarrQualityProfileId : form.radarrQualityProfileId;
  const root = kind === 'sonarr' ? form.sonarrRootFolder : form.radarrRootFolder;
  const k = <A extends keyof Form, B extends keyof Form>(s: A, r: B) => (kind === 'sonarr' ? s : r);
  const state = test?.ok ? (
    <>
      <Dot tone="green" /> Tilkoblet · v{test.version}
    </>
  ) : configured ? (
    <>
      <Dot tone={test && !test.ok ? 'red' : 'amber'} /> {test && !test.ok ? 'Feil' : 'Satt opp'}
    </>
  ) : (
    <span className="a-faint">Ikke satt opp</span>
  );

  return (
    <Section title={info.name} aside={<span className="sstate">{state}</span>}>
      <div className="arow arow--media">
        <span className="slib__icon" style={{ background: `${info.color}1f`, color: info.color }} aria-hidden>
          <AIcon name={kind === 'sonarr' ? 'tv' : 'film'} size={18} />
        </span>
        <div className="arow__text">
          <div className="arow__help" style={{ marginTop: 0 }}>
            {info.what}
          </div>
        </div>
      </div>
      <Row label="Adresse" help={`F.eks. http://nas.local:${info.port}, med URL-base hvis du bruker en.`}>
        <TextField wide mono label={`${info.name}-adresse`} placeholder={`http://nas.local:${info.port}`} value={url} onChange={(v) => set(k('sonarrUrl', 'radarrUrl'), v as never)} />
      </Row>
      <Row label="API-nøkkel" help={hasKey ? 'En nøkkel er lagret. Skriv en ny for å bytte den.' : `Finnes i ${info.name} under Settings › General.`}>
        <TextField wide secret saved={!!hasKey} label={`${info.name} API-nøkkel`} placeholder="32 tegn" value={typedKey} onChange={(v) => set(k('sonarrApiKey', 'radarrApiKey'), v as never)} />
      </Row>
      <Row
        label="Test tilkobling"
        help={
          test && !test.ok ? (
            <span className="a-error">{test.error}</span>
          ) : test?.ok ? (
            `${test.appName ?? info.name} ${test.version} · ${test.qualityProfiles?.length ?? 0} kvalitetsprofiler · ${test.rootFolders?.length ?? 0} rotmapper`
          ) : (
            'Henter versjon, kvalitetsprofiler og rotmapper.'
          )
        }
      >
        <Button icon="refresh" disabled={!url || testing} onClick={() => void runTest()}>
          {testing ? 'Tester …' : 'Test tilkobling'}
        </Button>
      </Row>
      {test?.ok && <WebhookRow kind={kind} name={info.name} />}
      {test?.ok && (
        <>
          <Row label="Kvalitetsprofil" help="Brukes når Skjold legger til nye titler.">
            <Select
              label="Kvalitetsprofil"
              value={qp || test.qualityProfiles?.[0]?.id || 0}
              onChange={(v) => set(k('sonarrQualityProfileId', 'radarrQualityProfileId'), Number(v) as never)}
              options={(test.qualityProfiles ?? []).map((p) => ({ value: p.id, label: p.name }))}
            />
          </Row>
          <Row label="Rotmappe" help="Hvor nye titler lagres. Bør være et av bibliotekene i Skjold.">
            <Select
              label="Rotmappe"
              wide
              value={root || test.rootFolders?.[0]?.path || ''}
              onChange={(v) => set(k('sonarrRootFolder', 'radarrRootFolder'), String(v) as never)}
              options={(test.rootFolders ?? []).map((r) => ({ value: r.path, label: r.path, hint: r.freeSpace != null ? `${fmtBytes(r.freeSpace)} ledig` : undefined }))}
            />
          </Row>
          {kind === 'sonarr' && test.languageProfiles && test.languageProfiles.length > 0 && (
            <Row label="Språkprofil" help="Bare Sonarr v3.">
              <Select label="Språkprofil" value={form.sonarrLanguageProfileId || test.languageProfiles[0]!.id} onChange={(v) => set('sonarrLanguageProfileId', Number(v))} options={test.languageProfiles.map((p) => ({ value: p.id, label: p.name }))} />
            </Row>
          )}
          {kind === 'radarr' && (
            <Row label="Minimum tilgjengelighet" help="Når Radarr begynner å lete etter en film.">
              <Select
                label="Minimum tilgjengelighet"
                value={form.radarrMinimumAvailability}
                onChange={(v) => set('radarrMinimumAvailability', v)}
                options={[
                  { value: 'announced', label: 'Annonsert' },
                  { value: 'inCinemas', label: 'På kino' },
                  { value: 'released', label: 'Utgitt' },
                ]}
              />
            </Row>
          )}
        </>
      )}
    </Section>
  );
}

const EVENT: Record<string, string> = { Download: 'ny fil', Rename: 'nytt navn', MovieFileDelete: 'fil slettet', EpisodeFileDelete: 'fil slettet', MovieDelete: 'film slettet', SeriesDelete: 'serie slettet', ImportComplete: 'import', Test: 'test' };

/** Sonarr/Radarr → Skjold: set up automatically, shown here with a manual reconnect. */
function WebhookRow({ kind, name }: { kind: ArrKind; name: string }) {
  const [st, setSt] = useState<ArrWebhookStatus | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    let alive = true;
    arrApi.webhooks().then((r) => alive && setSt(r[kind])).catch(() => undefined);
    return () => {
      alive = false;
    };
  }, [kind]);
  const connect = async () => {
    setBusy(true);
    try {
      setSt(await arrApi.connectWebhook(kind));
    } catch (e) {
      setSt({ ok: false, url: null, error: errorMessage(e), checkedAt: null, lastEvent: st?.lastEvent ?? null });
    } finally {
      setBusy(false);
    }
  };
  const last = st?.lastEvent ? ` Sist: ${EVENT[st.lastEvent.type] ?? st.lastEvent.type}${st.lastEvent.title ? ` (${st.lastEvent.title})` : ''}, ${new Date(st.lastEvent.at).toLocaleString('nb-NO')}.` : '';
  return (
    <Row
      label="Varsle Skjold"
      help={
        st?.error ? (
          <span className="a-error">{st.error}</span>
        ) : st?.ok ? (
          <>
            <Dot tone="green" /> {name} sier fra om nye filer, nye navn og slettinger – biblioteket oppdateres med en gang.{last}
          </>
        ) : (
          `Skjold kobler seg til ${name} automatisk, så nye filer og filer som får nytt navn alltid kan spilles av.`
        )
      }
    >
      <Button icon="refresh" disabled={busy} onClick={() => void connect()}>
        {busy ? 'Kobler til …' : st?.ok ? 'Koble til på nytt' : 'Koble til'}
      </Button>
    </Row>
  );
}
