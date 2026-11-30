// «<servernavn>»: Generelt, Fjerntilgang (Skjold Cloud, egen adresse, nettverk), Transkoding (inkl. nedlasting til enheter),
// Planlagte oppgaver og Avansert. Server settings share one cached form (/api/settings) and the save bar.
import { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { admin, type AdminSettings } from '../../api/admin';
import { cloud, type CloudStatus } from '../../api/cloud';
import { pwless } from '../../api/passwordless';
import { CloudPairPanel } from '../../components/CloudPairPanel';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';
import { formatDateTime, useWebPrefs } from '../../utils/webPrefs';
import { Face } from './AccountPages';
import {
  APill, Button, ButtonLink, Disclosure, Dot, Drawer, Empty, ErrorBox, fmtAgo, fmtBytes, fmtDuration, FormBody, Loading, Note, NumberField, Page, Row, SaveBar, Section, Select,
  TextField, Toggle, loadSettings, refreshAdminSystem, useAdminSystem, usePoll, useSettingsForm,
} from './ui';

const JF = 'Med Jellyfin som motor';

function useForm() {
  const f = useSettingsForm();
  const sys = useAdminSystem();
  const jf = (f.form?.engineMode ?? sys?.engine.mode) === 'jellyfin';
  return { ...f, sys, jf };
}
const jfNote = (jf: boolean) => (jf ? 'Lagres i Skjold og overføres til Jellyfin.' : undefined);

/* ───────────────────────────── Generelt */
const LANGS = [
  ['nb-NO', 'Norsk bokmål'], ['nn-NO', 'Norsk nynorsk'], ['sv-SE', 'Svensk'], ['da-DK', 'Dansk'], ['fi-FI', 'Finsk'], ['en-US', 'Engelsk (USA)'], ['en-GB', 'Engelsk (Storbritannia)'],
  ['de-DE', 'Tysk'], ['fr-FR', 'Fransk'], ['es-ES', 'Spansk'], ['it-IT', 'Italiensk'], ['nl-NL', 'Nederlandsk'], ['pl-PL', 'Polsk'], ['ja-JP', 'Japansk'],
] as const;

export function ServerGeneralPage() {
  const f = useForm();
  const s = f.form;
  const notify = useToast();
  const [upd, setUpd] = useState<{ text: string; tone: 'green' | 'amber' | undefined } | null>(null);
  const [checking, setChecking] = useState(false);
  const sys = f.sys;
  const check = async () => {
    setChecking(true);
    try {
      const r = await admin.checkUpdate();
      setUpd(r.checked ? (r.updateAvailable ? { text: `Versjon ${r.latest} er tilgjengelig. Hent nyeste Docker-image for å oppdatere.`, tone: 'amber' } : { text: r.message ?? `Du har nyeste versjon (${r.current}).`, tone: r.latest ? 'green' : undefined }) : { text: r.message ?? 'Kunne ikke sjekke', tone: undefined });
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setChecking(false);
    }
  };
  return (
    <Page title="Generelt" description="Navnet på serveren, språket for metadata og versjonen du kjører.">
      <FormBody f={f} note={jfNote(f.jf)}>
        {s && (
          <>
            <Section title="Server">
              <Row label="Servernavn" help="Vises i appene og ved innlogging.">
                <TextField label="Servernavn" value={s.serverName} onChange={(v) => f.set('serverName', v)} />
              </Row>
              <Row label="Metadataspråk" help="Språket for titler og beskrivelser.">
                <Select
                  label="Metadataspråk"
                  value={s.metadataLanguage}
                  onChange={(v) => f.set('metadataLanguage', v)}
                  options={[...LANGS.map(([v, l]) => ({ value: v as string, label: l as string })), ...(LANGS.some(([v]) => v === s.metadataLanguage) ? [] : [{ value: s.metadataLanguage, label: s.metadataLanguage }])]}
                />
              </Row>
            </Section>
            <Section title="Versjon og oppdateringer">
              <Row label="Skjold Media" help={sys ? `Oppe i ${fmtDuration(sys.uptimeSec)}` : undefined}>
                <span className="num">
                  {sys?.version ?? '…'}
                  {sys?.sha ? ` · ${sys.sha}` : ''}
                </span>
              </Row>
              <Row label="Oppdateringer" help={upd?.text ?? 'Skjold oppdateres ved å hente nyeste Docker-image.'}>
                {upd?.tone && <APill tone={upd.tone}>{upd.tone === 'green' ? 'Oppdatert' : 'Ny versjon'}</APill>}
                <Button onClick={() => void check()} disabled={checking}>
                  {checking ? 'Sjekker …' : 'Se etter oppdateringer'}
                </Button>
              </Row>
              <Row label="Medie-motor" help={sys?.engine.mode === 'jellyfin' ? `Jellyfin ${sys.engine.version ?? ''} ${sys.engine.managed ? '(innebygd)' : '(ekstern)'}` : 'Skjolds egen skanner og transkoder'}>
                <APill tone={sys?.engine.mode === 'jellyfin' ? (sys.engine.ready ? 'green' : 'red') : 'gold'}>{sys?.engine.mode === 'jellyfin' ? 'Jellyfin' : 'Innebygd'}</APill>
                <ButtonLink size="sm" to="/settings/server/metadata">
                  Endre
                </ButtonLink>
              </Row>
            </Section>
          </>
        )}
      </FormBody>
    </Page>
  );
}

/* ───────────────────────────── Fjerntilgang */
export function RemoteAccessPage() {
  const f = useForm();
  const s = f.form;
  return (
    <Page title="Fjerntilgang" description="Nå serveren utenfor hjemmenettet – med Skjold Cloud eller din egen adresse.">
      <CloudSection onChanged={() => void loadSettings(true)} />
      <FormBody f={f}>
        {s && (
          <>
            <Section title="Egen adresse" description="Bruk dette hvis du har ditt eget domene, f.eks. via Cloudflare Tunnel eller en omvendt proxy.">
              <Row label="Ekstern adresse" help="Offentlig adresse appene bruker utenfor hjemmenettet. Fylles ut av Skjold Cloud når fjerntilgang er på." stack>
                <TextField wide mono label="Ekstern adresse" value={s.remoteUrl} onChange={(v) => f.set('remoteUrl', v)} placeholder="https://media.eksempel.no" />
              </Row>
            </Section>
            <Section title="Nettverk" id="nettverk">
              <Row label="Lokale nettverk" help="Adresser (CIDR) som alltid regnes som hjemme, i tillegg til private adresser – f.eks. et VPN." stack>
                <TextField wide mono label="Lokale nettverk" value={s.localNetworks} onChange={(v) => f.set('localNetworks', v)} placeholder="192.168.1.0/24, 10.8.0.0/16" />
              </Row>
              <Row label="Begrens strømming utenfra" help="Høyeste bitrate per strøm for enheter utenfor hjemmenettet. Høyere kvalitet senkes til grensen.">
                <Select
                  label="Begrens strømming utenfra"
                  value={s.remoteStreamLimitMbps}
                  onChange={(v) => f.set('remoteStreamLimitMbps', v)}
                  options={[{ value: 0, label: 'Ubegrenset' }, ...[1, 2, 4, 8, 10, 12, 20, 40].map((n) => ({ value: n, label: `${n} Mbps` }))]}
                />
              </Row>
            </Section>
          </>
        )}
      </FormBody>
    </Page>
  );
}

const TUNNEL: Record<CloudStatus['remote']['status'], [string, 'green' | 'amber' | 'red' | undefined]> = {
  connected: ['Tilkoblet', 'green'],
  connecting: ['Kobler til', 'amber'],
  error: ['Feil', 'red'],
  disabled: ['Av', undefined],
};
/** Same rules as Skjold-hjem: 3–30 of a–z 0–9 -, no hyphen first/last, no "--". */
const validRemoteName = (n: string) => /^[a-z0-9][a-z0-9-]{1,28}[a-z0-9]$/.test(n) && !n.includes('--');

function CloudSection({ onChanged }: { onChanged: () => void }) {
  const notify = useToast();
  const status = usePoll(() => cloud.status(), 0);
  const [pairing, setPairing] = useState(false);
  const [busy, setBusy] = useState<null | 'sync' | 'unpair'>(null);
  const st = status.data;

  const changed = (next?: CloudStatus) => {
    if (next) status.setData(next);
    else void status.reload();
    refreshAdminSystem();
    window.dispatchEvent(new Event('skjold:system-refresh'));
    onChanged();
  };
  const sync = async () => {
    setBusy('sync');
    try {
      const next = await cloud.sync();
      status.setData(next);
      notify(next.lastError ?? 'Synkronisert med Skjold Cloud', next.lastError ? 'error' : 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };
  const unpair = async () => {
    if (!window.confirm('Koble serveren fra Skjold Cloud? «Logg inn med Skjold» og fjerntilgang via Skjold-adressen slås av. Brukerne beholdes.')) return;
    setBusy('unpair');
    try {
      const r = await cloud.unpair();
      notify(r.warning ? `Koblet fra lokalt. ${r.warning}` : 'Serveren er koblet fra Skjold Cloud', r.warning ? 'error' : 'success');
      changed();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  return (
    <>
      <Section
        title="Skjold Cloud"
        description="Koble serveren til Skjold-kontoen din. «Logg inn med Skjold», fjerntilgang og brukere settes da opp automatisk."
        aside={st ? <APill tone={st.paired ? (st.lastError ? 'amber' : 'green') : undefined}>{st.paired ? (st.lastError ? 'Må kobles til på nytt' : 'Tilkoblet') : 'Ikke tilkoblet'}</APill> : undefined}
      >
        {status.error && !st ? (
          <Empty title="Kunne ikke hente status">{errorMessage(status.error)}</Empty>
        ) : !st ? (
          <Loading />
        ) : pairing ? (
          <div className="arow arow--stack">
            <CloudPairPanel
              variant="settings"
              start={cloud.pairStart}
              poll={cloud.pairStatus}
              cancel={cloud.pairCancel}
              onApproved={(p) => {
                setPairing(false);
                notify(p.message ?? `Koblet til Skjold Cloud${p.account?.email ? ` som ${p.account.email}` : ''}`, p.message ? 'error' : 'success');
                changed();
              }}
            />
            <div>
              <Button onClick={() => setPairing(false)}>Avbryt</Button>
            </div>
          </div>
        ) : !st.paired ? (
          <Row label="Ikke koblet til" help="Du trenger ikke kopiere klient-ID, hemmeligheter eller adresser.">
            <Button variant="primary" onClick={() => setPairing(true)}>
              Koble til Skjold Cloud
            </Button>
          </Row>
        ) : (
          <>
            <div className="arow arow--media">
              <Face name={st.account?.name || st.account?.email || 'S'} src={st.account?.picture} size={40} />
              <div className="arow__text">
                <div className="arow__label">{st.account?.name || st.account?.email || 'Skjold-konto'}</div>
                <div className="arow__help">
                  {st.account?.email ? `${st.account.email} · ` : ''}sist synkronisert {formatRelative(st.lastSyncAt) ?? 'aldri'}
                </div>
              </div>
              <div className="arow__control">
                <Button size="sm" icon="refresh" onClick={() => void sync()} disabled={!!busy}>
                  {busy === 'sync' ? 'Synkroniserer …' : 'Synkroniser'}
                </Button>
                <Button size="sm" variant="ghost" onClick={() => void unpair()} disabled={!!busy}>
                  Koble fra
                </Button>
              </div>
            </div>
            {st.lastError && (
              <div className="arow">
                <Note tone="red" action={<Button size="sm" variant="primary" onClick={() => setPairing(true)}>Koble til på nytt</Button>}>
                  {st.lastError}
                </Note>
              </div>
            )}
          </>
        )}
      </Section>
      {st?.paired && !pairing && <TunnelSection st={st} onChanged={changed} />}
    </>
  );
}

function TunnelSection({ st, onChanged }: { st: CloudStatus; onChanged: (next?: CloudStatus) => void }) {
  const notify = useToast();
  const r = st.remote;
  const [busy, setBusy] = useState(false);
  const [renaming, setRenaming] = useState(false);
  const [name, setName] = useState('');
  const [nameError, setNameError] = useState<string | null>(null);
  const zone = r.hostname?.replace(/^media-[^.]+\./, '') ?? 'skjold-lab.com';
  const currentName = r.hostname?.match(/^media-([^.]+)\./)?.[1] ?? '';

  const put = async (enabled: boolean, newName?: string) => {
    setBusy(true);
    try {
      const next = await cloud.setRemote(enabled, newName);
      onChanged(next);
      setRenaming(false);
      notify(enabled ? (newName ? `Ny adresse: ${next.remote.url}` : 'Fjerntilgang er slått på') : 'Fjerntilgang er slått av', 'success');
    } catch (e) {
      if (newName) setNameError(errorMessage(e));
      else notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  const rename = async () => {
    const n = name.trim().toLowerCase();
    if (!validRemoteName(n)) return setNameError('3–30 tegn: a–z, 0–9 og bindestrek (ikke først, sist eller to på rad).');
    setNameError(null);
    await put(true, n);
  };
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(r.url ?? '');
      notify('Adressen er kopiert', 'success');
    } catch {
      notify('Kunne ikke kopiere – merk og kopier manuelt', 'error');
    }
  };

  return (
    <Section title="Fjerntilgang med Skjold" description="En sikker Skjold-adresse (Cloudflare-tunnel). Ingen portåpning eller ruteroppsett.">
      <Row label="Fjerntilgang" help={r.available ? 'Nå serveren fra hvor som helst.' : 'Ikke tilgjengelig ennå i Skjold Cloud.'} disabledReason={!r.enabled && r.lastError ? r.lastError : null}>
        <Toggle checked={r.enabled} onChange={(v) => void put(v)} label="Fjerntilgang" disabled={busy || (!r.available && !r.enabled)} />
      </Row>
      {r.enabled && (
        <Row
          label={
            <>
              <Dot tone={TUNNEL[r.status][1]} /> {TUNNEL[r.status][0]}
            </>
          }
          help={r.status === 'error' || r.status === 'connecting' ? r.lastError ?? undefined : 'Adressen appene bruker utenfra.'}
          stack
        >
          <span className="mono scopy">{r.url}</span>
          <Button size="sm" icon="copy" onClick={() => void copy()}>
            Kopier
          </Button>
          {!renaming && (
            <Button
              size="sm"
              onClick={() => {
                setName(currentName);
                setNameError(null);
                setRenaming(true);
              }}
            >
              Bytt adresse
            </Button>
          )}
        </Row>
      )}
      {r.enabled && renaming && (
        <Row label="Ny adresse" help={nameError ? <span className="a-error">{nameError}</span> : '3–30 tegn: a–z, 0–9 og bindestrek. Den gamle adressen slutter å virke.'} stack>
          <TextField mono label="Navn i adressen" prefix="https://media-" suffix={`.${zone}`} value={name} onChange={(v) => (setName(v.toLowerCase()), setNameError(null))} maxLength={30} autoFocus onEnter={() => void rename()} invalid={!!nameError} />
          <Button onClick={() => setRenaming(false)} disabled={busy}>
            Avbryt
          </Button>
          <Button variant="primary" onClick={() => void rename()} disabled={busy}>
            Lagre
          </Button>
        </Row>
      )}
    </Section>
  );
}

/* ───────────────────────────── Transkoding */
export function TranscodingPage() {
  const f = useForm();
  const s = f.form;
  const caps = f.sys?.capabilities;
  const hwMissing = (id: string) => caps?.ready && caps.encoders && id !== 'none' && !(caps.encoders as Record<string, boolean>)[id];
  const notify = useToast();
  const [params, setParams] = useSearchParams();
  const [prepared, setPrepared] = useState(params.get('vis') === 'nedlastinger');
  const [syncing, setSyncing] = useState(false);
  const sync = async () => {
    setSyncing(true);
    try {
      const r = await admin.jellyfinSync();
      refreshAdminSystem();
      notify(r.ok ? 'Innstillingene er overført til Jellyfin' : r.error ?? 'Feil', r.ok ? 'success' : 'error');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setSyncing(false);
    }
  };
  return (
    <Page title="Transkoding" description="Hvordan serveren gjør om video som enheten ikke kan spille direkte." advanced>
      <FormBody f={f} note={jfNote(f.jf)}>
        {s && (
          <>
            {f.jf && (
              <Section title="Jellyfin">
                <Row
                  label={f.sys?.jellyfinSync.at ? (f.sys.jellyfinSync.ok ? 'Overført til Jellyfin' : 'Overføringen feilet') : 'Overfør til Jellyfin'}
                  help={f.sys?.jellyfinSync.at ? (f.sys.jellyfinSync.ok ? fmtAgo(f.sys.jellyfinSync.at) : f.sys.jellyfinSync.error) : 'Innstillingene her overføres til Jellyfin når du lagrer.'}
                >
                  {f.sys?.jellyfinSync.at && <Dot tone={f.sys.jellyfinSync.ok ? 'green' : 'red'} />}
                  <Button icon="refresh" onClick={() => void sync()} disabled={syncing}>
                    {syncing ? 'Overfører …' : 'Overfør nå'}
                  </Button>
                </Row>
              </Section>
            )}
            <Section title="Kvalitet">
              <Row label="Transkoderkvalitet" help="Høyere kvalitet gir bedre bilde for samme bitrate, men krever mer av prosessoren.">
                <Select
                  label="Transkoderkvalitet"
                  value={s.transcodeQuality}
                  onChange={(v) => f.set('transcodeQuality', v)}
                  options={[
                    { value: 'auto', label: 'Automatisk', hint: 'veryfast, CRF 21' },
                    { value: 'speed', label: 'Foretrekk hastighet', hint: 'superfast, CRF 23' },
                    { value: 'quality', label: 'Foretrekk kvalitet', hint: 'medium, CRF 19' },
                  ]}
                />
              </Row>
              <Row label="Slå av videotranskoding" help="Bare direkte avspilling og remuksing. Videoer som må gjøres om, kan da ikke spilles på den enheten.">
                <Toggle checked={s.disableVideoTranscoding} onChange={(v) => f.set('disableVideoTranscoding', v)} label="Slå av videotranskoding" />
              </Row>
              <Row label="HDR-tonemapping" help="Gjør HDR om til SDR med riktige farger for skjermer uten HDR.">
                <Toggle checked={s.hdrToneMapping} onChange={(v) => f.set('hdrToneMapping', v)} label="HDR-tonemapping" />
              </Row>
              {s.hdrToneMapping && (
                <Row
                  label="Tonemapping-metode"
                  help="Hable gir god kontrast, Reinhard er mykere, Möbius bevarer lyse partier."
                  advanced
                  disabledReason={!f.jf && s.toneMapAlgorithm === 'bt2390' && caps && !caps.toneMap.bt2390 ? 'ffmpeg på serveren mangler tonemapx – Hable brukes i stedet.' : null}
                >
                  <Select
                    label="Tonemapping-metode"
                    value={s.toneMapAlgorithm}
                    onChange={(v) => f.set('toneMapAlgorithm', v)}
                    options={[
                      { value: 'hable', label: 'Hable' },
                      { value: 'reinhard', label: 'Reinhard' },
                      { value: 'mobius', label: 'Möbius' },
                      { value: 'bt2390', label: 'BT.2390', hint: f.jf || caps?.toneMap.bt2390 ? undefined : 'krever jellyfin-ffmpeg', disabled: !f.jf && !!caps && !caps.toneMap.bt2390 },
                    ]}
                  />
                </Row>
              )}
            </Section>

            <Section title="Maskinvare">
              <Row label="Maskinvareakselerasjon" help="Bruk grafikkbrikken til å dekode og kode video." disabledReason={hwMissing(s.hwAccel) ? `ffmpeg på serveren har ikke h264_${s.hwAccel} – transkoding vil feile.` : null}>
                <Select
                  label="Maskinvareakselerasjon"
                  value={s.hwAccel}
                  onChange={(v) => f.set('hwAccel', v)}
                  options={[
                    { value: 'none', label: 'Av (bare prosessor)' },
                    { value: 'vaapi', label: 'VA-API', hint: 'Intel/AMD på Linux' },
                    { value: 'qsv', label: 'Intel Quick Sync' },
                    { value: 'nvenc', label: 'NVIDIA NVENC' },
                    { value: 'videotoolbox', label: 'VideoToolbox', hint: 'macOS' },
                  ]}
                />
              </Row>
              {s.hwAccel !== 'none' && (
                <Row label="Maskinvarekoding" help="Av: grafikkbrikken dekoder, men prosessoren koder – nyttig når bildet blir dårlig.">
                  <Toggle checked={s.hwEncoding} onChange={(v) => f.set('hwEncoding', v)} label="Maskinvarekoding" />
                </Row>
              )}
              {(s.hwAccel === 'vaapi' || s.hwAccel === 'qsv') && (
                <Row label="Grafikkenhet" help={caps?.renderDevices.length ? `Funnet: ${caps.renderDevices.join(', ')}` : 'Vanligvis /dev/dri/renderD128.'} advanced>
                  <TextField mono label="Grafikkenhet" value={s.vaapiDevice} onChange={(v) => f.set('vaapiDevice', v)} placeholder="/dev/dri/renderD128" />
                </Row>
              )}
              <Row label="Tråder" help="0 = automatisk. Gjelder koding med prosessoren." advanced>
                <NumberField value={s.transcodeThreads} min={0} max={64} label="Tråder" onChange={(v) => f.set('transcodeThreads', v)} />
              </Row>
            </Section>

            <Section title="Grenser">
              <Row
                label="Maks samtidige transkodinger"
                help="Nye strømmer som må gjøres om, avvises med en melding når grensen er nådd."
                disabledReason={f.jf ? `${JF} har Jellyfin ingen slik grense.` : null}
              >
                <Select
                  label="Maks samtidige transkodinger"
                  disabled={f.jf}
                  value={s.maxTranscodes}
                  onChange={(v) => f.set('maxTranscodes', v)}
                  options={[{ value: 0, label: 'Ubegrenset' }, ...[1, 2, 3, 4, 5, 6, 7, 8].map((n) => ({ value: n, label: String(n) }))]}
                />
              </Row>
              <Row label="Strupebuffer" help="Transkoderen tar pause når den er så langt foran avspillingen. 0 = aldri pause." disabledReason={f.jf ? `${JF} strupes aldri transkoderen – det gjør spoling raskere.` : null} advanced>
                <NumberField value={s.throttleBufferSec} min={0} max={3600} unit="sekunder" label="Strupebuffer" disabled={f.jf} onChange={(v) => f.set('throttleBufferSec', v)} />
              </Row>
              <Row label="Midlertidig mappe" help={f.jf ? 'Den innebygde Jellyfin bruker undermappen jellyfin/ her.' : 'Der videobiter skrives mens noe spilles. Rask disk anbefales.'} advanced stack>
                <TextField wide mono label="Midlertidig mappe" value={s.transcodeTempDir} onChange={(v) => f.set('transcodeTempDir', v)} />
              </Row>
            </Section>

            <Section title="Nedlasting til enheter" id="nedlasting" description="Filer som konverteres i bakgrunnen når noen laster ned til en app.">
              <Row label="Hastighet" help="Tregere gir mindre filer med samme kvalitet.">
                <Select
                  label="Hastighet for bakgrunnskonvertering"
                  value={s.backgroundPreset}
                  onChange={(v) => f.set('backgroundPreset', v)}
                  options={['ultrafast', 'superfast', 'veryfast', 'faster', 'fast', 'medium', 'slow'].map((p) => ({ value: p, label: p, hint: p === 'veryfast' ? 'standard' : undefined }))}
                />
              </Row>
              <Row label="Maks samtidige konverteringer" help="Hvor mange nedlastinger som gjøres klare samtidig.">
                <Select label="Maks samtidige konverteringer" value={s.maxBackgroundTranscodes} onChange={(v) => f.set('maxBackgroundTranscodes', v)} options={[1, 2, 3, 4, 5, 6, 7, 8].map((n) => ({ value: n, label: String(n) }))} />
              </Row>
              <Row label="Mappe for nedlastinger" help="Ferdige filer lagres her. Eksisterende filer flyttes når du bytter mappe." advanced stack>
                <TextField wide mono label="Mappe for nedlastinger" value={s.downloadsDir} onChange={(v) => f.set('downloadsDir', v)} />
              </Row>
              <Row label="Forberedte filer" help="Alle filer som er konvertert for nedlasting.">
                <Button onClick={() => setPrepared(true)}>Vis filer</Button>
              </Row>
            </Section>
          </>
        )}
      </FormBody>
      {prepared && (
        <PreparedDownloadsDrawer
          onClose={() => {
            setPrepared(false);
            if (params.get('vis')) setParams({}, { replace: true });
          }}
        />
      )}
    </Page>
  );
}

function PreparedDownloadsDrawer({ onClose }: { onClose: () => void }) {
  const d = usePoll(() => admin.downloads(), 5000);
  const notify = useToast();
  const STATUS: Record<string, [string, 'green' | 'amber' | 'red' | 'gold' | undefined]> = { ready: ['Klar', 'green'], processing: ['Konverterer', 'gold'], queued: ['I kø', undefined], failed: ['Feilet', 'red'] };
  return (
    <Drawer title="Forberedte filer" onClose={onClose} wide>
      {d.error && !d.data ? (
        <ErrorBox error={d.error} onRetry={d.reload} />
      ) : !d.data ? (
        <Loading />
      ) : (
        <>
          <div className="a-filters">
            <APill mono>{d.data.dir}</APill>
            <APill>{fmtBytes(d.data.diskBytes)} på disk</APill>
            <APill>{d.data.jobs.length} filer</APill>
          </div>
          <div className="agroup">
            {d.data.jobs.length === 0 ? (
              <Empty title="Ingen nedlastinger" />
            ) : (
              d.data.jobs.map((j) => (
                <Row
                  key={j.id}
                  label={
                    <>
                      {j.title ?? j.itemId} <APill tone={STATUS[j.status]?.[1]}>{STATUS[j.status]?.[0] ?? j.status}{j.status === 'processing' ? ` ${Math.round(j.progress * 100)} %` : ''}</APill>
                    </>
                  }
                  help={[j.user, j.original ? 'original' : j.quality, fmtBytes(j.size), formatDateTime(j.createdAt), j.error?.slice(0, 120)].filter(Boolean).join(' · ')}
                >
                  <Button
                    size="sm"
                    variant="danger"
                    onClick={() => window.confirm('Slette filen? Brukeren må laste ned på nytt.') && admin.deleteDownload(j.id).then(() => (notify('Filen er slettet', 'success'), d.reload()), (e) => notify(errorMessage(e), 'error'))}
                  >
                    Slett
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

/* ───────────────────────────── Planlagte oppgaver */
export function ScheduledTasksPage() {
  const f = useForm();
  const s = f.form;
  const prefs = useWebPrefs();
  const m = usePoll(() => admin.maintenance(), 4000);
  const notify = useToast();
  const hour = (h: number) => {
    const d = new Date();
    d.setHours(h, 0, 0, 0);
    return d.toLocaleTimeString('nb-NO', { hour: '2-digit', minute: '2-digit', hour12: prefs.timeFormat === '12h' });
  };
  const hours = Array.from({ length: 24 }, (_, h) => ({ value: h, label: hour(h) }));
  const task = (id: string) => m.data?.tasks.find((t) => t.id === id);
  const runNow = (id: string) =>
    admin.runMaintenance(id).then(
      () => {
        notify('Oppgaven er startet', 'success');
        void m.reload();
      },
      (e) => notify(errorMessage(e), 'error'),
    );
  const taskRow = (id: string, k: keyof AdminSettings, label: string, help: string, every: string) => {
    const t = task(id);
    return (
      <Row
        key={id}
        label={label}
        help={
          <>
            {help} <span className="a-faint">· {every}</span>
            <span className="stask">
              {t?.running ? (
                <APill tone="gold">Kjører</APill>
              ) : t?.lastRunAt ? (
                <>
                  <Dot tone={t.lastStatus === 'failed' ? 'red' : 'green'} /> {t.lastStatus === 'failed' ? 'Feilet' : 'Sist kjørt'} {formatDateTime(t.lastRunAt)}
                  {t.durationMs != null && ` · ${fmtDuration(t.durationMs / 1000)}`}
                  {t.lastError && <span className="a-error"> · {t.lastError}</span>}
                </>
              ) : t ? (
                'Ikke kjørt ennå'
              ) : null}
            </span>
          </>
        }
      >
        <Button size="sm" variant="ghost" onClick={() => void runNow(id)} disabled={t?.running}>
          Kjør nå
        </Button>
        <Toggle checked={!!s![k]} onChange={(v) => f.set(k, v as never)} label={label} />
      </Row>
    );
  };
  return (
    <Page title="Planlagte oppgaver" description="Vedlikehold kjører én oppgave om gangen innenfor vinduet, og stopper når vinduet slutter." advanced>
      <FormBody f={f} note={jfNote(f.jf)}>
        {s && (
          <>
            <Section title="Vedlikeholdsvindu" aside={m.data ? (m.data.windowOpen ? 'Åpent nå' : m.data.tasks[0] ? `Neste: ${formatDateTime(m.data.tasks[0].nextWindow)}` : undefined) : undefined}>
              <Row label="Fra" help={f.jf ? 'Jellyfins egne oppgaver legges også i dette vinduet.' : 'Når oppgavene kan begynne.'}>
                <Select label="Fra" value={s.maintenanceStartHour} onChange={(v) => f.set('maintenanceStartHour', v)} options={hours} />
              </Row>
              <Row label="Til" help="Pågående oppgaver stopper her og fortsetter neste natt.">
                <Select label="Til" value={s.maintenanceEndHour} onChange={(v) => f.set('maintenanceEndHour', v)} options={hours} />
              </Row>
            </Section>
            <Section title="Sikkerhetskopi">
              {taskRow('backup', 'backupEnabled', 'Sikkerhetskopier databasen', 'Kopi av Skjold-databasen.', 'hver 3. dag')}
              <Row label="Mappe for sikkerhetskopier" help={m.data?.backups.length ? `${m.data.backups.length} kopier · nyeste ${formatDateTime(m.data.backups[0]!.createdAt)} (${fmtBytes(m.data.backups[0]!.size)})` : 'Ingen kopier ennå.'} stack advanced>
                <TextField wide mono label="Mappe for sikkerhetskopier" value={s.backupDir} onChange={(v) => f.set('backupDir', v)} />
              </Row>
              <Row label="Antall kopier som beholdes" help="Eldre kopier slettes." advanced>
                <Select label="Antall kopier som beholdes" value={s.backupKeep} onChange={(v) => f.set('backupKeep', v)} options={[1, 2, 3, 5, 7, 10, 14, 30].map((n) => ({ value: n, label: String(n) }))} />
              </Row>
            </Section>
            <Section title="Opprydding">
              {taskRow('optimize', 'optimizeDbWeekly', 'Optimaliser databasen', 'Raskere søk og mindre fil.', 'hver uke')}
              {taskRow('cleanCache', 'cleanCacheWeekly', 'Fjern gammel buffer', 'Midlertidige filer, gamle bilder og gamle logger.', 'hver uke')}
              <Row label="Slett bilder eldre enn" help="Bilder i bufferen som ikke er brukt på så lenge (lastes ned igjen ved behov)." advanced>
                <Select label="Slett bilder eldre enn" value={s.imageCacheMaxAgeDays} onChange={(v) => f.set('imageCacheMaxAgeDays', v)} options={[7, 14, 30, 60, 90, 180, 365].map((n) => ({ value: n, label: `${n} dager` }))} />
              </Row>
            </Section>
            <Section title="Metadata og analyse">
              {taskRow('refreshMetadata', 'refreshMetadataEnabled', 'Oppdater metadata', f.jf ? 'Starter «Oppdater bibliotek» i Jellyfin.' : 'Henter ny informasjon for elementer som ikke er oppdatert på tre dager.', 'hver 3. dag')}
              {taskRow('analyze', 'analyzeMediaEnabled', 'Analyser media', f.jf ? 'Forhåndsvisninger, markører og nøkkelbilder i Jellyfin.' : 'Finner markører og lager forhåndsvisninger etter valgene under Biblioteker.', 'hver natt')}
            </Section>
            {m.error ? <Empty title="Kunne ikke hente status for oppgavene" /> : null}
          </>
        )}
      </FormBody>
    </Page>
  );
}

/* ───────────────────────────── Avansert */
export function AdvancedPage() {
  const f = useForm();
  const s = f.form;
  const sys = f.sys;
  const notify = useToast();
  const config = usePoll(() => pwless.skjoldConfig(), 0);
  const [testing, setTesting] = useState(false);
  const redirectUri = config.data?.redirectUri ?? `${window.location.origin}/api/auth/skjold/callback`;
  const skDirty = f.dirtyKeys.some((k) => String(k).startsWith('skjoldId'));
  const test = async () => {
    setTesting(true);
    try {
      const r = await pwless.skjoldTest();
      notify(`Kontakt med ${r.issuer} – oppdagelse og nøkler OK`, 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setTesting(false);
    }
  };
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(redirectUri);
      notify('Adressen er kopiert', 'success');
    } catch {
      notify('Kunne ikke kopiere – merk og kopier manuelt', 'error');
    }
  };
  const save = async () => {
    const touchedSkjold = skDirty;
    if ((await f.save()) && touchedSkjold) {
      void config.reload();
      window.dispatchEvent(new Event('skjold:system-refresh'));
    }
  };
  return (
    <Page title="Avansert" description="Valg du sjelden trenger. Endre dem bare hvis du vet hva de gjør.">
      {f.error && !s ? (
        <ErrorBox error={f.error} onRetry={f.reload} />
      ) : !s ? (
        <Loading />
      ) : (
        <>
          <Disclosure title="Database" description="Hurtigbuffer for Skjold-databasen.">
            <div className="agroup">
              <Row label="Databasebuffer" help="Minne databasen kan bruke som hurtigbuffer. Mer hjelper på store biblioteker.">
                <Select label="Databasebuffer" value={s.dbCacheSizeMB} onChange={(v) => f.set('dbCacheSizeMB', v)} options={[8, 16, 32, 64, 128, 256, 512].map((n) => ({ value: n, label: `${n} MB` }))} />
              </Row>
            </div>
          </Disclosure>

          <Disclosure id="skjold-id" title="Logg inn med Skjold – manuelt oppsett" description="Fylles ut automatisk av Skjold Cloud. Bruk dette bare med en egen OIDC-klient.">
            <div className="agroup">
              <Row label="Status" help={config.data?.enabled ? 'Knappen vises på innloggingen.' : 'Knappen vises når klient-ID og hemmelighet er lagret.'}>
                <APill tone={config.data?.enabled ? 'green' : undefined}>{config.data?.enabled ? 'Aktiv' : 'Ikke satt opp'}</APill>
                <Button size="sm" onClick={() => void test()} disabled={testing || !config.data?.enabled || skDirty}>
                  {testing ? 'Tester …' : 'Test tilkobling'}
                </Button>
              </Row>
              <Row label="Utsteder" help="Standard er Skjold-hjem. Endre bare for en annen OIDC-utsteder." stack>
                <TextField wide mono label="Utsteder" value={s.skjoldIdIssuer ?? ''} onChange={(v) => f.set('skjoldIdIssuer', v)} placeholder={config.data?.defaultIssuer ?? 'https://hjem.skjold-lab.com'} />
              </Row>
              <Row label="Klient-ID">
                <TextField mono label="Klient-ID" value={s.skjoldIdClientId ?? ''} onChange={(v) => f.set('skjoldIdClientId', v)} placeholder="skjold_…" />
              </Row>
              <Row label="Klienthemmelighet" help={s.skjoldIdHasSecret ? 'En hemmelighet er lagret. Skriv en ny for å bytte.' : 'Vises bare én gang i Skjold-hjem.'}>
                <TextField secret saved={!!s.skjoldIdHasSecret} label="Klienthemmelighet" value={s.skjoldIdClientSecret ?? ''} onChange={(v) => f.set('skjoldIdClientSecret', v)} placeholder="skh_…" />
              </Row>
              <Row
                label="Omdirigeringsadresse"
                help={config.data && !config.data.redirectUriAllowed ? <span className="a-error">Skjold-hjem godtar bare https, eller http til en lokal adresse. Sett en https-adresse under Fjerntilgang.</span> : 'Registrer nøyaktig denne adressen hos klienten.'}
                stack
              >
                <span className="mono scopy">{redirectUri}</span>
                <Button size="sm" icon="copy" onClick={() => void copy()}>
                  Kopier
                </Button>
              </Row>
              <Row label="Knappetekst">
                <TextField label="Knappetekst" value={s.skjoldIdLabel ?? ''} onChange={(v) => f.set('skjoldIdLabel', v)} placeholder="Logg inn med Skjold" />
              </Row>
              <Row label="Omfang" help="OIDC-scopes som spørres om.">
                <TextField mono label="Omfang" value={s.skjoldIdScopes ?? ''} onChange={(v) => f.set('skjoldIdScopes', v)} placeholder="openid profile email" />
              </Row>
              <Row label="Opprett brukere automatisk" help="Ukjente Skjold-kontoer får en ny vanlig bruker. Av: kontoen må først kobles under Konto.">
                <Toggle checked={!!s.skjoldIdAutoCreateUsers} onChange={(v) => f.set('skjoldIdAutoCreateUsers', v)} label="Opprett brukere automatisk" />
              </Row>
            </div>
          </Disclosure>

          <Disclosure title="Systeminformasjon" description="Versjoner, maskinvare og lagring – nyttig ved feilsøking.">
            <div className="agroup">
              <Row label="Plattform">
                <span className="num a-muted">{sys ? `Node ${sys.node} · ${sys.platform}` : '–'}</span>
              </Row>
              <Row label="ffmpeg" help={sys?.capabilities.hwaccels.length ? `Maskinvare: ${sys.capabilities.hwaccels.join(', ')}` : undefined}>
                <span className="num a-muted">{sys?.capabilities.ffmpegVersion ?? '–'}</span>
              </Row>
              <Row label="Grafikkenheter">
                <span className="num a-muted">{sys?.capabilities.renderDevices.join(', ') || 'Ingen funnet'}</span>
              </Row>
              <Row label="Database" help={sys ? `${sys.db.ok ? 'OK' : 'Feil'}${sys.db.pingMs != null ? ` · ${sys.db.pingMs.toFixed(2)} ms` : ''}` : undefined}>
                <span className="num a-muted">{sys ? fmtBytes(sys.db.sizeBytes) : '–'}</span>
              </Row>
              <Row label="Datamappe" stack>
                <span className="mono a-muted">{sys?.dataDir ?? '–'}</span>
              </Row>
            </div>
          </Disclosure>
          <SaveBar dirty={f.dirty} saving={f.saving} onSave={() => void save()} onDiscard={f.discard} />
        </>
      )}
    </Page>
  );
}
