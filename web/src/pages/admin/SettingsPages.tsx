// Plex-style option pages inside the admin shell: Biblioteker › Innstillinger, Avspilling › Innstillinger (transkoder),
// Nedlastinger › Innstillinger, Server › Generelt / Nettverk / Planlagte oppgaver, Biblioteker › Hjem-seksjoner.
import { useEffect, useState } from 'react';
import { admin, type AdminSettings, type HomeSectionId, type MarkerMode, type SystemInfoAdmin } from '../../api/admin';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { formatDateTime, useWebPrefs } from '../../utils/webPrefs';
import {
  AdvancedToggleButton, AIcon, APill, Dot, Empty, ErrorBox, fmtAgo, fmtBytes, fmtDuration, Loading, NumberInput, PageHeader, Row, SaveBar, Section, Select, Switch,
  TextInput, usePoll, useSettingsForm, useShowAdvanced,
} from './ui';

let sysCache: Promise<SystemInfoAdmin> | null = null;
export function useAdminSystem() {
  const [sys, setSys] = useState<SystemInfoAdmin | null>(null);
  useEffect(() => {
    sysCache ??= admin.system();
    sysCache.then(setSys, () => (sysCache = null));
  }, []);
  return sys;
}

const JF = 'Med Jellyfin som motor';
const MARKER_OPTIONS: { value: MarkerMode; label: string }[] = [
  { value: 'never', label: 'Aldri' },
  { value: 'scheduled', label: 'Som planlagt oppgave' },
  { value: 'scheduledAndAdded', label: 'Planlagt oppgave og når media legges til' },
];

function useForm() {
  const f = useSettingsForm();
  const sys = useAdminSystem();
  const jf = (f.form?.engineMode ?? sys?.engine.mode) === 'jellyfin';
  return { ...f, sys, jf };
}

function Page({ title, crumb, description, f, children, advanced = true, extra }: { title: string; crumb: string; description: string; f: ReturnType<typeof useForm>; children: React.ReactNode; advanced?: boolean; extra?: React.ReactNode }) {
  return (
    <>
      <PageHeader title={title} crumb={crumb} description={description} actions={<>{extra}{advanced && <AdvancedToggleButton />}</>} />
      {f.error && !f.form ? <ErrorBox error={f.error} onRetry={f.reload} /> : !f.form ? <Loading /> : children}
      {f.form && <SaveBar dirty={f.dirty} saving={f.saving} onSave={() => void f.save()} onDiscard={f.discard} note={f.jf ? 'Lagres i Skjold og overføres til Jellyfin' : undefined} />}
    </>
  );
}

/* ───────────────────────────── Biblioteker › Innstillinger */
export function LibrarySettingsPage() {
  const f = useForm();
  const s = f.form;
  const adv = useShowAdvanced();
  return (
    <Page title="Bibliotekinnstillinger" crumb="Biblioteker" description="Skanning, «Fortsett å se», når noe regnes som sett, og forhåndsvisninger og markører." f={f}>
      {s && (
        <>
          <Section title="Skanning">
            <Row label="Skann automatisk ved endringer" help={f.jf ? 'Jellyfin overvåker mappene i sanntid (EnableRealtimeMonitor per bibliotek).' : 'Overvåker mappene og skanner når filer legges til, flyttes eller slettes. Nettverksdisker (NFS/SMB) varsler ikke om endringer – bruk periodisk skanning for dem.'}>
              <Switch checked={s.libraryAutoScan} onChange={(v) => f.set('libraryAutoScan', v)} label="Skann automatisk ved endringer" />
            </Row>
            <Row label="Forsinkelse før skanning" help="Hvor lenge serveren venter etter siste endring før den skanner, så kopier kan bli ferdige." advanced>
              <NumberInput value={s.libraryMonitorDelaySec} min={5} max={3600} unit="sekunder" label="Forsinkelse" onChange={(v) => f.set('libraryMonitorDelaySec', v)} />
            </Row>
            <Row label="Skann bibliotekene jevnlig" help="Finner endringer som overvåkingen ikke ser.">
              <Switch checked={s.libraryScanIntervalHours > 0} onChange={(v) => f.set('libraryScanIntervalHours', v ? 6 : 0)} label="Skann jevnlig" />
            </Row>
            {s.libraryScanIntervalHours > 0 && (
              <Row label="Skanneintervall" help="Hvor ofte alle bibliotekene skannes.">
                <Select
                  label="Skanneintervall"
                  value={s.libraryScanIntervalHours}
                  onChange={(v) => f.set('libraryScanIntervalHours', v)}
                  options={[1, 2, 3, 6, 12, 24, 48].map((h) => ({ value: h, label: h === 1 ? 'Hver time' : h < 24 ? `Hver ${h}. time` : h === 24 ? 'Hver dag' : 'Annenhver dag' }))}
                />
              </Row>
            )}
            <Row
              label="Tøm papirkurven automatisk etter hver skanning"
              help="Av: filer som mangler beholdes i papirkurven til du tømmer den (Katalogvedlikehold). Filer på frakoblede disker fjernes aldri automatisk."
              disabledReason={f.jf ? `${JF} fjerner Jellyfin manglende filer selv ved skanning.` : null}
            >
              <Switch checked={s.libraryEmptyTrash} onChange={(v) => f.set('libraryEmptyTrash', v)} label="Tøm papirkurven automatisk" disabled={f.jf} />
            </Row>
            <Row label="Tillat sletting av media" help="Administratorer kan slette filer fra disken via «…»-menyen på en film eller episode. Kan ikke angres.">
              <Switch checked={s.allowMediaDeletion} onChange={(v) => f.set('allowMediaDeletion', v)} label="Tillat sletting av media" />
            </Row>
          </Section>

          <Section title="Fortsett å se">
            <Row label="Uker i «Fortsett å se»" help="Påbegynte filmer og episoder som er sett innenfor denne perioden.">
              <Select label="Uker" value={s.cwWeeks} onChange={(v) => f.set('cwWeeks', v)} options={[1, 2, 4, 8, 12, 16, 26, 52].map((w) => ({ value: w, label: w === 1 ? '1 uke' : `${w} uker` }))} />
            </Row>
            <Row label="Maks antall i «Fortsett å se»" help="Gjelder påbegynte og neste episoder til sammen.">
              <Select label="Maks antall" value={s.cwMaxItems} onChange={(v) => f.set('cwMaxItems', v)} options={[10, 15, 20, 30, 40, 60, 100].map((n) => ({ value: n, label: String(n) }))} />
            </Row>
            <Row label="Ta med sesongpremierer" help="Vis første episode i en ny sesong når du har sett forrige sesong.">
              <Switch checked={s.cwSeasonPremieres} onChange={(v) => f.set('cwSeasonPremieres', v)} label="Ta med sesongpremierer" />
            </Row>
          </Section>

          <Section title="Sett og fullført">
            <Row label="Sett-terskel" help={f.jf ? 'Andel av spilletiden før en video regnes som sett. Overføres til Jellyfin som MaxResumePct.' : 'Andel av spilletiden før en video regnes som sett.'}>
              <Select label="Sett-terskel" value={s.playedThresholdPct} onChange={(v) => f.set('playedThresholdPct', v)} options={[70, 75, 80, 85, 90, 92, 95, 98, 100].map((n) => ({ value: n, label: `${n} %` }))} />
            </Row>
            <Row
              label="Fullføring"
              help="Når en video merkes som sett mens den spilles."
              disabledReason={f.jf ? `${JF} merker Jellyfin som sett ved terskelen eller ved rulletekst-markøren (det som kommer først).` : null}
            >
              <Select
                label="Fullføring"
                disabled={f.jf}
                value={s.playCompletion}
                onChange={(v) => f.set('playCompletion', v)}
                options={[
                  { value: 'threshold', label: 'Ved sett-terskelen' },
                  { value: 'credits', label: 'Ved første rulletekst-markør' },
                  { value: 'earliest', label: 'Det som kommer først' },
                ]}
              />
            </Row>
          </Section>

          <Section title="Forhåndsvisninger og markører">
            <Row label="Forhåndsvisninger i tidslinjen" help={f.jf ? 'Trickplay-bilder fra Jellyfin (bibliotekvalg + planlagt oppgave i vedlikeholdsvinduet).' : 'Små bilder når du drar i tidslinjen. «Planlagt oppgave» lager dem i vedlikeholdsvinduet.'}>
              <Select label="Forhåndsvisninger" value={s.trickplayMode} onChange={(v) => f.set('trickplayMode', v)} options={MARKER_OPTIONS} />
            </Row>
            <Row label="Intromarkører" help="Finner introen så «Hopp over intro» kan vises." disabledReason={f.jf ? `${JF} kommer markørene fra Jellyfin (f.eks. Intro Skipper-pluginen under Plugins).` : null}>
              <Select label="Intromarkører" disabled={f.jf} value={s.introMarkersMode} onChange={(v) => f.set('introMarkersMode', v)} options={MARKER_OPTIONS} />
            </Row>
            <Row label="Rulletekstmarkører" help="Finner rulleteksten for «Neste episode» og fullføring." disabledReason={f.jf ? `${JF} kommer markørene fra Jellyfin.` : null}>
              <Select label="Rulletekstmarkører" disabled={f.jf} value={s.creditsMarkersMode} onChange={(v) => f.set('creditsMarkersMode', v)} options={MARKER_OPTIONS} />
            </Row>
            <Row label="Markørkilde" help={f.jf ? 'Jellyfin mediesegmenter, med manuelle markører fra Skjold på toppen.' : 'Lokal analyse: lydfingeravtrykk som sammenlignes mellom episoder i en sesong, pluss kapittelnavn i filene.'}>
              <APill tone="gold">{f.jf ? 'Jellyfin' : 'Lokal analyse'}</APill>
            </Row>
          </Section>

          <Section title="Database">
            <Row label="Databasebuffer" help="Minne Skjold-databasen kan bruke som hurtigbuffer. Mer hjelper på store biblioteker." advanced>
              <Select label="Databasebuffer" value={s.dbCacheSizeMB} onChange={(v) => f.set('dbCacheSizeMB', v)} options={[8, 16, 32, 64, 128, 256, 512].map((n) => ({ value: n, label: `${n} MB` }))} />
            </Row>
            {!adv && <Row label="Flere valg" help="Trykk «Vis avansert» for databasebuffer og forsinkelse for overvåking." />}
          </Section>
        </>
      )}
    </Page>
  );
}

/* ───────────────────────────── Avspilling › Innstillinger (transkoder) */
export function PlaybackSettingsPage() {
  const f = useForm();
  const s = f.form;
  const caps = f.sys?.capabilities;
  const hwMissing = (id: string) => caps?.ready && caps.encoders && id !== 'none' && !(caps.encoders as Record<string, boolean>)[id];
  const notify = useToast();
  return (
    <Page
      title="Transkoder"
      crumb="Avspilling › Innstillinger"
      description="Hvordan serveren gjør om video som enheten ikke kan spille direkte."
      f={f}
      extra={
        f.jf ? (
          <button
            className="abtn"
            onClick={() =>
              admin.jellyfinSync().then((r) => notify(r.ok ? 'Innstillingene er overført til Jellyfin' : r.error ?? 'Feil', r.ok ? 'success' : 'error'), (e) => notify(errorMessage(e), 'error'))
            }
          >
            <AIcon name="refresh" size={15} /> Overfør til Jellyfin
          </button>
        ) : null
      }
    >
      {s && (
        <>
          {f.jf && f.sys?.jellyfinSync.at && (
            <div className="a-card" style={{ marginBottom: 20, display: 'flex', gap: 10, alignItems: 'center' }}>
              <Dot tone={f.sys.jellyfinSync.ok ? 'green' : 'red'} />
              <span>
                {f.sys.jellyfinSync.ok ? 'Overført til Jellyfin' : `Overføring feilet: ${f.sys.jellyfinSync.error}`} <span className="a-muted">· {fmtAgo(f.sys.jellyfinSync.at)}</span>
              </span>
            </div>
          )}
          <Section title="Kvalitet">
            <Row label="Transkoderkvalitet" help="Høyere kvalitet gir bedre bilde for samme bitrate, men krever mer CPU.">
              <Select
                label="Transkoderkvalitet"
                value={s.transcodeQuality}
                onChange={(v) => f.set('transcodeQuality', v)}
                options={[
                  { value: 'auto', label: 'Automatisk (veryfast, CRF 21)' },
                  { value: 'speed', label: 'Foretrekk høyere hastighet (superfast, CRF 23)' },
                  { value: 'quality', label: 'Foretrekk høyere kvalitet (medium, CRF 19)' },
                ]}
              />
            </Row>
            <Row label="Strupebuffer" help="Transkoderen settes på pause når den er så langt foran avspillingen, og fortsetter når seeren nærmer seg. 0 = aldri pause.">
              <NumberInput value={s.throttleBufferSec} min={0} max={3600} unit="sekunder" label="Strupebuffer" onChange={(v) => f.set('throttleBufferSec', v)} />
            </Row>
            <Row label="Slå av videotranskoding" help="Bare direkte avspilling og remuksing. Lyd kan fortsatt gjøres om. Videoer som må transkodes for en enhet, kan da ikke spilles der.">
              <Switch checked={s.disableVideoTranscoding} onChange={(v) => f.set('disableVideoTranscoding', v)} label="Slå av videotranskoding" />
            </Row>
          </Section>

          <Section title="HDR">
            <Row label="HDR-tonemapping" help="Gjør HDR om til SDR med riktige farger for skjermer uten HDR. Av: fargene blir flate.">
              <Switch checked={s.hdrToneMapping} onChange={(v) => f.set('hdrToneMapping', v)} label="HDR-tonemapping" />
            </Row>
            {s.hdrToneMapping && (
              <Row
                label="Tonemapping-algoritme"
                help="hable gir god kontrast, reinhard er mykere, mobius bevarer detaljer i lyse partier, bt2390 følger ITU-standarden."
                disabledReason={!f.jf && s.toneMapAlgorithm === 'bt2390' && caps && !caps.toneMap.bt2390 ? 'ffmpeg på serveren mangler tonemapx – hable brukes i stedet.' : null}
              >
                <Select
                  label="Tonemapping-algoritme"
                  value={s.toneMapAlgorithm}
                  onChange={(v) => f.set('toneMapAlgorithm', v)}
                  options={[
                    { value: 'hable', label: 'Hable' },
                    { value: 'reinhard', label: 'Reinhard' },
                    { value: 'mobius', label: 'Möbius' },
                    { value: 'bt2390', label: f.jf || caps?.toneMap.bt2390 ? 'BT.2390' : 'BT.2390 (krever jellyfin-ffmpeg)', disabled: !f.jf && !!caps && !caps.toneMap.bt2390 },
                  ]}
                />
              </Row>
            )}
          </Section>

          <Section title="Maskinvare">
            <Row
              label="Maskinvareakselerasjon"
              help="Bruk grafikkbrikken til å dekode og kode video."
              disabledReason={hwMissing(s.hwAccel) ? `ffmpeg på serveren har ikke h264_${s.hwAccel} – transkoding vil feile.` : null}
            >
              <Select
                label="Maskinvareakselerasjon"
                value={s.hwAccel}
                onChange={(v) => f.set('hwAccel', v)}
                options={[
                  { value: 'none', label: 'Ingen (programvare)' },
                  { value: 'vaapi', label: 'VA-API (Intel/AMD, Linux)' },
                  { value: 'qsv', label: 'Intel Quick Sync' },
                  { value: 'nvenc', label: 'NVIDIA NVENC' },
                  { value: 'videotoolbox', label: 'VideoToolbox (macOS)' },
                ]}
              />
            </Row>
            {s.hwAccel !== 'none' && (
              <>
                <Row label="Maskinvarekoding" help="Av: grafikkbrikken dekoder, men koding gjøres av CPU (libx264) – nyttig når koderen gir dårlig bilde.">
                  <Switch checked={s.hwEncoding} onChange={(v) => f.set('hwEncoding', v)} label="Maskinvarekoding" />
                </Row>
                {(s.hwAccel === 'vaapi' || s.hwAccel === 'qsv') && (
                  <Row label="Maskinvareenhet" help={caps?.renderDevices.length ? `Funnet: ${caps.renderDevices.join(', ')}` : 'Render-noden til grafikkbrikken, vanligvis /dev/dri/renderD128.'}>
                    <TextInput mono label="Maskinvareenhet" value={s.vaapiDevice} onChange={(v) => f.set('vaapiDevice', v)} placeholder="/dev/dri/renderD128" />
                  </Row>
                )}
              </>
            )}
            <Row label="Tråder for transkoding" help="0 = automatisk. Gjelder programvarekoding." advanced>
              <NumberInput value={s.transcodeThreads} min={0} max={64} label="Tråder" onChange={(v) => f.set('transcodeThreads', v)} />
            </Row>
          </Section>

          <Section title="Grenser">
            <Row label="Maks samtidige transkodinger" help="Nye strømmer som må transkodes avvises med en melding når grensen er nådd." disabledReason={f.jf ? `${JF} har Jellyfin ingen slik grense – valget gjelder bare innebygd motor.` : null}>
              <Select
                label="Maks samtidige transkodinger"
                disabled={f.jf}
                value={s.maxTranscodes}
                onChange={(v) => f.set('maxTranscodes', v)}
                options={[{ value: 0, label: 'Ubegrenset' }, ...[1, 2, 3, 4, 5, 6, 7, 8].map((n) => ({ value: n, label: String(n) }))]}
              />
            </Row>
          </Section>

          <Section title="Mapper">
            <Row label="Midlertidig mappe for transkoder" help={f.jf ? 'HLS-segmenter. Den innebygde Jellyfin bruker undermappen jellyfin/ her; ekstern Jellyfin beholder sin egen.' : 'Der HLS-segmenter skrives mens noe spilles. Rask disk anbefales.'} advanced stack>
              <TextInput wide mono label="Midlertidig mappe" value={s.transcodeTempDir} onChange={(v) => f.set('transcodeTempDir', v)} />
            </Row>
          </Section>
        </>
      )}
    </Page>
  );
}

/* ───────────────────────────── Nedlastinger › Innstillinger */
export function DownloadSettingsPage() {
  const f = useForm();
  const s = f.form;
  return (
    <Page title="Nedlastinger" crumb="Nedlastinger › Innstillinger" description="Konvertering av filer for nedlasting til enhetene, i bakgrunnen." f={f}>
      {s && (
        <>
          <Section title="Bakgrunnskonvertering">
            <Row label="Forhåndsinnstilling for bakgrunnskonvertering" help="Tregere gir mindre filer med samme kvalitet. Gjelder bare konvertering for nedlasting.">
              <Select
                label="Forhåndsinnstilling"
                value={s.backgroundPreset}
                onChange={(v) => f.set('backgroundPreset', v)}
                options={['ultrafast', 'superfast', 'veryfast', 'faster', 'fast', 'medium', 'slow'].map((p) => ({ value: p, label: p === 'veryfast' ? 'veryfast (standard)' : p }))}
              />
            </Row>
            <Row label="Maks samtidige bakgrunnstranskodinger" help="Hvor mange nedlastinger som konverteres samtidig.">
              <Select label="Maks samtidige" value={s.maxBackgroundTranscodes} onChange={(v) => f.set('maxBackgroundTranscodes', v)} options={[1, 2, 3, 4, 5, 6, 7, 8].map((n) => ({ value: n, label: String(n) }))} />
            </Row>
          </Section>
          <Section title="Lagring">
            <Row label="Mappe for nedlastinger" help="Ferdige filer lagres her til de slettes. Eksisterende filer flyttes når du endrer mappen." stack>
              <TextInput wide mono label="Mappe for nedlastinger" value={s.downloadsDir} onChange={(v) => f.set('downloadsDir', v)} />
            </Row>
          </Section>
        </>
      )}
    </Page>
  );
}

/* ───────────────────────────── Server › Generelt */
const LANGS = [
  ['nb-NO', 'Norsk bokmål'], ['nn-NO', 'Norsk nynorsk'], ['sv-SE', 'Svensk'], ['da-DK', 'Dansk'], ['fi-FI', 'Finsk'], ['en-US', 'Engelsk (USA)'], ['en-GB', 'Engelsk (Storbritannia)'],
  ['de-DE', 'Tysk'], ['fr-FR', 'Fransk'], ['es-ES', 'Spansk'], ['it-IT', 'Italiensk'], ['nl-NL', 'Nederlandsk'], ['pl-PL', 'Polsk'], ['ja-JP', 'Japansk'],
] as const;

export function ServerGeneralPage() {
  const f = useForm();
  const s = f.form;
  const notify = useToast();
  const [upd, setUpd] = useState<{ text: string; tone: 'green' | 'amber' | undefined } | null>(null);
  const sys = f.sys;
  return (
    <Page title="Generelt" crumb="Server" description="Navn, språk og versjon." f={f} advanced={false}>
      {s && (
        <>
          <Section title="Server">
            <Row label="Servernavn" help="Vises i appene og ved innlogging.">
              <TextInput label="Servernavn" value={s.serverName} onChange={(v) => f.set('serverName', v)} />
            </Row>
            <Row label="Metadataspråk" help={f.jf ? 'Språk for titler og beskrivelser. Overføres til Jellyfin.' : 'Språk for titler og beskrivelser fra TMDB.'}>
              <Select label="Metadataspråk" value={s.metadataLanguage} onChange={(v) => f.set('metadataLanguage', v)} options={[...LANGS.map(([v, l]) => ({ value: v as string, label: l as string })), ...(LANGS.some(([v]) => v === s.metadataLanguage) ? [] : [{ value: s.metadataLanguage, label: s.metadataLanguage }])]} />
            </Row>
          </Section>
          <Section title="Versjon">
            <Row label="Skjold Media" help={sys ? `Node ${sys.node} · ${sys.platform}` : undefined}>
              <span className="num">
                {sys?.version ?? '…'}
                {sys?.sha ? ` · ${sys.sha}` : ''}
              </span>
            </Row>
            <Row label="Oppdateringer" help={upd?.text ?? 'Skjold oppdateres ved å hente nyeste Docker-image (ghcr.io).'}>
              {upd?.tone && <APill tone={upd.tone}>{upd.tone === 'green' ? 'Oppdatert' : 'Ny versjon'}</APill>}
              <button
                className="abtn abtn--sm"
                onClick={() =>
                  admin.checkUpdate().then(
                    (r) => setUpd(r.checked ? (r.updateAvailable ? { text: `Versjon ${r.latest} er tilgjengelig.`, tone: 'amber' } : { text: r.message ?? `Du har nyeste versjon (${r.current}).`, tone: r.latest ? 'green' : undefined }) : { text: r.message ?? 'Kunne ikke sjekke', tone: undefined }),
                    (e) => notify(errorMessage(e), 'error'),
                  )
                }
              >
                Se etter oppdateringer
              </button>
            </Row>
            <Row label="Medie-motor" help={sys?.engine.mode === 'jellyfin' ? `Jellyfin ${sys.engine.version ?? ''} ${sys.engine.managed ? '(innebygd)' : '(ekstern)'}` : 'Skjolds egen skanner og transkoder'}>
              <APill tone={sys?.engine.mode === 'jellyfin' ? (sys.engine.ready ? 'green' : 'red') : 'gold'}>{sys?.engine.mode === 'jellyfin' ? 'Jellyfin' : 'Innebygd'}</APill>
            </Row>
            <Row label="ffmpeg" help={sys?.capabilities.hwaccels.length ? `Maskinvare: ${sys.capabilities.hwaccels.join(', ')}` : undefined}>
              <span className="num a-muted">{sys?.capabilities.ffmpegVersion ?? '–'}</span>
            </Row>
            <Row label="Database" help={sys ? sys.dataDir : undefined}>
              <span className="num a-muted">{sys ? fmtBytes(sys.db.sizeBytes) : '–'}</span>
            </Row>
          </Section>
        </>
      )}
    </Page>
  );
}

/* ───────────────────────────── Server › Nettverk */
export function NetworkPage() {
  const f = useForm();
  const s = f.form;
  return (
    <Page title="Nettverk" crumb="Server" description="Ekstern adresse, hva som regnes som hjemme, og grenser for strømming utenfra." f={f} advanced={false}>
      {s && (
        <>
          <Section title="Tilgang">
            <Row label="Ekstern adresse" help="Offentlig adresse (f.eks. Skjold Cloud eller Cloudflare Tunnel) som apper bruker utenfor hjemmenettet." stack>
              <TextInput wide mono label="Ekstern adresse" value={s.remoteUrl} onChange={(v) => f.set('remoteUrl', v)} placeholder="https://media.eksempel.no" />
            </Row>
            <Row
              label="Lokale nettverk"
              help="Adresser (CIDR) som alltid regnes som hjemme, i tillegg til private adresser – f.eks. hjemmets offentlige IP når du kommer inn via tunnelen, eller et VPN. Brukes for kvalitetsvalg hjemme/utenfra og grensen under."
              stack
            >
              <TextInput wide mono label="Lokale nettverk" value={s.localNetworks} onChange={(v) => f.set('localNetworks', v)} placeholder="192.168.1.0/24, 10.8.0.0/16" />
            </Row>
          </Section>
          <Section title="Strømming utenfra">
            <Row label="Begrens ekstern strømming" help="Maks bitrate per strøm for enheter utenfor hjemmenettet. Høyere kvalitet senkes til nærmeste kvalitet under grensen. Gjelder begge motorer.">
              <Select
                label="Begrens ekstern strømming"
                value={s.remoteStreamLimitMbps}
                onChange={(v) => f.set('remoteStreamLimitMbps', v)}
                options={[{ value: 0, label: 'Ubegrenset' }, ...[1, 2, 4, 8, 10, 12, 20, 40].map((n) => ({ value: n, label: `${n} Mbps` }))]}
              />
            </Row>
          </Section>
        </>
      )}
    </Page>
  );
}

/* ───────────────────────────── Server › Planlagte oppgaver */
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
    admin.runMaintenance(id).then(() => {
      notify('Oppgaven er startet', 'success');
      void m.reload();
    }, (e) => notify(errorMessage(e), 'error'));
  const last = (id: string) => {
    const t = task(id);
    if (!t) return null;
    return (
      <span className="a-muted" style={{ fontSize: 12.5 }}>
        {t.running ? (
          <APill tone="gold">Kjører</APill>
        ) : t.lastRunAt ? (
          <>
            {t.lastStatus === 'failed' ? <APill tone="red">Feilet</APill> : <APill tone="green">OK</APill>} {formatDateTime(t.lastRunAt)}
            {t.durationMs != null && ` · ${fmtDuration(t.durationMs / 1000)}`}
          </>
        ) : (
          'Ikke kjørt ennå'
        )}
      </span>
    );
  };
  const TaskRow = ({ id, k, label, help, every }: { id: string; k: keyof AdminSettings; label: string; help: string; every: string }) => (
    <Row label={label} help={<>{help} <span className="a-faint">({every})</span> {task(id)?.lastError && <span style={{ color: 'var(--a-red)' }}>· {task(id)!.lastError}</span>}</>}>
      {last(id)}
      <button className="abtn abtn--sm" onClick={() => runNow(id)} disabled={task(id)?.running}>
        Kjør nå
      </button>
      <Switch checked={!!s![k]} onChange={(v) => f.set(k, v as never)} label={label} />
    </Row>
  );
  return (
    <Page title="Planlagte oppgaver" crumb="Server" description="Vedlikehold kjører én oppgave om gangen innenfor vinduet, og stopper når vinduet slutter." f={f}>
      {s && (
        <>
          <Section title="Vedlikeholdsvindu" aside={m.data ? (m.data.windowOpen ? 'Vinduet er åpent nå' : `Neste: ${formatDateTime(m.data.tasks[0]!.nextWindow)}`) : undefined}>
            <Row label="Starttid" help={f.jf ? 'Jellyfins egne oppgaver (trickplay, kapittelbilder, mediesegmenter, opprydding) legges også i dette vinduet.' : 'Når oppgavene kan begynne.'}>
              <Select label="Starttid" value={s.maintenanceStartHour} onChange={(v) => f.set('maintenanceStartHour', v)} options={hours} />
            </Row>
            <Row label="Stopptid" help="Pågående analyse og metadata-oppdatering stopper her og fortsetter neste natt.">
              <Select label="Stopptid" value={s.maintenanceEndHour} onChange={(v) => f.set('maintenanceEndHour', v)} options={hours} />
            </Row>
          </Section>
          <Section title="Database">
            <TaskRow id="backup" k="backupEnabled" label="Sikkerhetskopier databasen" help="Kopi av Skjold-databasen (VACUUM INTO)." every="hver 3. dag" />
            <Row label="Mappe for sikkerhetskopier" help={m.data?.backups.length ? `${m.data.backups.length} kopier · nyeste ${formatDateTime(m.data.backups[0]!.createdAt)} (${fmtBytes(m.data.backups[0]!.size)})` : 'Ingen kopier ennå.'} stack>
              <TextInput wide mono label="Mappe for sikkerhetskopier" value={s.backupDir} onChange={(v) => f.set('backupDir', v)} />
            </Row>
            <Row label="Antall sikkerhetskopier" help="Eldre kopier slettes." advanced>
              <Select label="Antall" value={s.backupKeep} onChange={(v) => f.set('backupKeep', v)} options={[1, 2, 3, 5, 7, 10, 14, 30].map((n) => ({ value: n, label: String(n) }))} />
            </Row>
            <TaskRow id="optimize" k="optimizeDbWeekly" label="Optimaliser databasen" help="ANALYZE og VACUUM – raskere søk og mindre fil." every="hver uke" />
          </Section>
          <Section title="Opprydding og metadata">
            <TaskRow id="cleanCache" k="cleanCacheWeekly" label="Fjern gammel buffer" help="Midlertidige HLS-filer, gamle bilder i bildebufferen, forhåndsvisninger uten element og gamle ffmpeg-logger." every="hver uke" />
            <Row label="Bilder eldre enn" help="Bilder i bildebufferen som ikke er brukt på så lenge, slettes (lastes ned igjen ved behov)." advanced>
              <Select label="Bilder eldre enn" value={s.imageCacheMaxAgeDays} onChange={(v) => f.set('imageCacheMaxAgeDays', v)} options={[7, 14, 30, 60, 90, 180, 365].map((n) => ({ value: n, label: `${n} dager` }))} />
            </Row>
            <TaskRow id="refreshMetadata" k="refreshMetadataEnabled" label="Oppdater metadata" help={f.jf ? 'Starter «Oppdater bibliotek» i Jellyfin.' : 'Henter ny informasjon fra TMDB for elementer som ikke er oppdatert på tre dager.'} every="hver 3. dag" />
            <TaskRow
              id="analyze"
              k="analyzeMediaEnabled"
              label="Analyser media"
              help={f.jf ? 'Starter Jellyfins oppgaver for trickplay, mediesegmenter og nøkkelbilder.' : 'Leser manglende strøminformasjon, finner markører og lager forhåndsvisninger etter valgene under Biblioteker › Innstillinger.'}
              every="hver natt"
            />
          </Section>
          {m.error ? <Empty title="Kunne ikke hente status for oppgavene" /> : null}
        </>
      )}
    </Page>
  );
}

/* ───────────────────────────── Biblioteker › Hjem-seksjoner */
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

export function HomeSectionsPage() {
  const f = useForm();
  const s = f.form;
  const [drag, setDrag] = useState<number | null>(null);
  const list = s?.homeSections ?? [];
  const move = (from: number, to: number) => {
    if (to < 0 || to >= list.length || from === to) return;
    const next = [...list];
    const [x] = next.splice(from, 1);
    next.splice(to, 0, x!);
    f.set('homeSections', next);
  };
  return (
    <Page title="Hjem-seksjoner" crumb="Biblioteker" description="Hvilke rader som vises på forsiden for alle brukere, og i hvilken rekkefølge. Dra for å endre rekkefølgen." f={f} advanced={false}>
      {s && (
        <Section title="Rader på forsiden">
          {list.map((x, i) => (
            <div
              key={x.id}
              className="arow"
              draggable
              onDragStart={() => setDrag(i)}
              onDragOver={(e) => e.preventDefault()}
              onDrop={() => {
                if (drag !== null) move(drag, i);
                setDrag(null);
              }}
              style={{ gridTemplateColumns: 'auto minmax(0,1fr) auto', opacity: drag === i ? 0.5 : 1 }}
            >
              <span className="a-drag" aria-hidden>
                <AIcon name="drag" />
              </span>
              <div>
                <div className="arow__label">{SECTION_LABEL[x.id][0]}</div>
                <div className="arow__help">{SECTION_LABEL[x.id][1]}</div>
              </div>
              <div className="arow__control">
                <button className="abtn abtn--icon abtn--sm" aria-label="Flytt opp" disabled={i === 0} onClick={() => move(i, i - 1)}>
                  ↑
                </button>
                <button className="abtn abtn--icon abtn--sm" aria-label="Flytt ned" disabled={i === list.length - 1} onClick={() => move(i, i + 1)}>
                  ↓
                </button>
                <Switch checked={x.enabled} onChange={(v) => f.set('homeSections', list.map((y) => (y.id === x.id ? { ...y, enabled: v } : y)))} label={SECTION_LABEL[x.id][0]} />
              </div>
            </div>
          ))}
        </Section>
      )}
    </Page>
  );
}
