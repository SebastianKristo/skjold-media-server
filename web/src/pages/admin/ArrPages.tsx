// Administrer › Forespørsler and Integrasjoner › Nedlastere (Sonarr / Radarr, docs/ARR.md).
import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { imageUrl } from '../../api/client';
import { arrApi, type ArrKind, type ArrRequest, type ArrTestResult, type RequestStatus } from '../../api/arr';
import type { AdminSettings } from '../../api/admin';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';
import { AIcon, APill, Dot, Empty, ErrorBox, fmtAgo, fmtBytes, Loading, PageHeader, Row, SaveBar, Section, Seg, Select, Switch, TextInput, usePoll, useSettingsForm } from './ui';

const STATUS: Record<RequestStatus, { label: string; tone?: 'gold' | 'green' | 'amber' | 'red' | 'blue' }> = {
  pending: { label: 'Venter', tone: 'amber' },
  approved: { label: 'Godkjent', tone: 'blue' },
  declined: { label: 'Avslått', tone: 'red' },
  done: { label: 'Ferdig', tone: 'green' },
  failed: { label: 'Feilet', tone: 'red' },
};

function NotSetUp() {
  return (
    <div className="agroup">
      <Empty title="Sonarr/Radarr er ikke satt opp">
        <div className="a-muted">Koble til Sonarr og Radarr for at brukerne skal kunne søke etter og be om filmer og serier.</div>
        <Link className="abtn abtn--primary abtn--sm" style={{ marginTop: 12 }} to="/admin/integrasjoner/nedlastere">
          Sett opp Sonarr/Radarr
        </Link>
      </Empty>
    </div>
  );
}

/* ───────────────────────────── Forespørsler */
export function RequestsPage() {
  const { system } = useAuth();
  const notify = useToast();
  const [filter, setFilter] = useState<'pending' | 'approved' | 'declined' | 'all'>('pending');
  const status = filter === 'all' ? undefined : filter === 'approved' ? 'approved,done,failed' : filter;
  const r = usePoll(() => arrApi.requests({ status }), 15_000, [status]);
  const counts = usePoll(() => arrApi.requests({ status: 'pending' }), 15_000);
  const [busy, setBusy] = useState<string | null>(null);
  const arrOn = !!(system?.arr?.sonarr || system?.arr?.radarr);

  const act = async (req: ArrRequest, what: 'approve' | 'decline' | 'delete') => {
    let message: string | undefined;
    if (what === 'decline') {
      const m = window.prompt(`Avslå «${req.title}»? Du kan legge ved en melding til ${req.username}:`, '');
      if (m === null) return;
      message = m.trim() || undefined;
    }
    if (what === 'delete' && !window.confirm(`Slette forespørselen om «${req.title}»?`)) return;
    setBusy(req.id);
    try {
      if (what === 'approve') {
        const out = await arrApi.approve(req.id);
        notify(out.status === 'failed' ? out.message ?? 'Kunne ikke starte nedlastingen' : `«${req.title}» er godkjent og lastes ned`, out.status === 'failed' ? 'error' : 'success');
      } else if (what === 'decline') {
        await arrApi.decline(req.id, message);
        notify('Forespørselen er avslått', 'success');
      } else {
        await arrApi.withdraw(req.id);
      }
      void r.reload();
      void counts.reload();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const pending = counts.data?.length ?? 0;
  return (
    <>
      <PageHeader
        title="Forespørsler"
        description="Filmer og serier brukerne har bedt om. Godkjente forespørsler sendes til Sonarr/Radarr med en gang."
        actions={
          <Link className="abtn" to="/admin/integrasjoner/nedlastere">
            <AIcon name="settings" size={15} /> Innstillinger
          </Link>
        }
      />
      {!arrOn && <NotSetUp />}
      <div style={{ marginBottom: 16 }}>
        <Seg
          value={filter}
          onChange={setFilter}
          options={[
            { value: 'pending', label: <>Ventende{pending ? <span style={{ marginLeft: 6, padding: '0 6px', borderRadius: 999, background: 'rgba(240,196,106,.2)', color: '#f0c46a', fontSize: 11.5 }}>{pending}</span> : null}</> },
            { value: 'approved', label: 'Godkjent' },
            { value: 'declined', label: 'Avslått' },
            { value: 'all', label: 'Alle' },
          ]}
        />
      </div>
      {r.error && !r.data ? (
        <ErrorBox error={r.error} onRetry={r.reload} />
      ) : !r.data ? (
        <Loading />
      ) : r.data.length === 0 ? (
        <div className="agroup">
          <Empty title={filter === 'pending' ? 'Ingen ventende forespørsler' : 'Ingen forespørsler'}>
            <div className="a-muted">Brukere ber om innhold fra «Søk og last ned» i Skjold.</div>
          </Empty>
        </div>
      ) : (
        <div className="atable-wrap">
          <table className="atable">
            <thead>
              <tr>
                <th>Tittel</th>
                <th>Hva</th>
                <th>Bedt om av</th>
                <th>Status</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {r.data.map((x) => {
                const st = STATUS[x.status];
                return (
                  <tr key={x.id}>
                    <td>
                      <div style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
                        <div style={{ width: 34, height: 51, borderRadius: 6, overflow: 'hidden', background: 'var(--a-fill, #222)', flex: 'none' }}>
                          {x.posterUrl && <img src={imageUrl(x.posterUrl) ?? undefined} alt="" style={{ width: '100%', height: '100%', objectFit: 'cover' }} loading="lazy" onError={(e) => (e.currentTarget.style.visibility = 'hidden')} />}
                        </div>
                        <div>
                          <div style={{ fontWeight: 500 }}>
                            {x.title}
                            {x.year ? <span className="a-faint"> ({x.year})</span> : null}
                          </div>
                          <div className="a-faint" style={{ fontSize: 12 }}>
                            {x.kind === 'movie' ? 'Film' : 'Serie'} · {fmtAgo(x.createdAt)}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="a-muted">{x.summary}</td>
                    <td>{x.username}</td>
                    <td>
                      <APill tone={st.tone}>{st.label}</APill>
                      {(x.message || x.decidedBy) && (
                        <div className="a-faint" style={{ fontSize: 12, marginTop: 4, maxWidth: 260 }}>
                          {x.message ?? `av ${x.decidedBy}`}
                        </div>
                      )}
                    </td>
                    <td>
                      <div className="a-actions">
                        {(x.status === 'pending' || x.status === 'failed' || x.status === 'declined') && (
                          <button className="abtn abtn--sm abtn--primary" disabled={busy === x.id || !arrOn} onClick={() => void act(x, 'approve')}>
                            <AIcon name="check" size={14} /> {x.status === 'failed' ? 'Prøv igjen' : 'Godkjenn'}
                          </button>
                        )}
                        {x.status === 'pending' && (
                          <button className="abtn abtn--sm" disabled={busy === x.id} onClick={() => void act(x, 'decline')}>
                            Avslå
                          </button>
                        )}
                        <button className="abtn abtn--icon abtn--sm abtn--ghost" aria-label={`Slett forespørselen om ${x.title}`} disabled={busy === x.id} onClick={() => void act(x, 'delete')}>
                          <AIcon name="trash" size={15} />
                        </button>
                      </div>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

/* ───────────────────────────── Nedlastere */
type Form = AdminSettings;

const INFO: Record<ArrKind, { name: string; port: number; what: string; color: string }> = {
  sonarr: { name: 'Sonarr', port: 8989, what: 'Serier: kommende episoder i kalenderen, hele serier, sesonger eller enkeltepisoder.', color: '#35c5f4' },
  radarr: { name: 'Radarr', port: 7878, what: 'Filmer: kino-, digitale og fysiske utgivelser i kalenderen og nedlasting av filmer.', color: '#ffc230' },
};

export function DownloadersPage() {
  const { form, set, dirty, save, discard, saving, error, reload } = useSettingsForm();
  const { system } = useAuth();
  if (error && !form) return <ErrorBox error={error} onRetry={reload} />;
  if (!form) return <Loading />;
  return (
    <>
      <PageHeader
        title="Nedlastere"
        crumb="Integrasjoner"
        description="Koble Skjold til Sonarr og Radarr. Da får kalenderen kommende utgivelser, og brukerne kan søke etter og laste ned filmer og serier fra «Søk og last ned»."
      />
      <ArrCard kind="sonarr" form={form} set={set} configured={!!system?.arr?.sonarr} />
      <ArrCard kind="radarr" form={form} set={set} configured={!!system?.arr?.radarr} />
      <Section title="Forespørsler">
        <Row label="Brukere kan be om innhold" help="Ikke-administratorer kan søke og trykke «Be om». Av: bare administratorer kan laste ned.">
          <Switch checked={form.requestsEnabled} onChange={(v) => set('requestsEnabled', v)} label="Brukere kan be om innhold" />
        </Row>
        <Row label="Godkjenn automatisk" help="Hvem som får forespørslene sine sendt til Sonarr/Radarr med en gang. De andre venter under Administrer › Forespørsler.">
          <Seg
            value={form.requestsAutoApprove}
            onChange={(v) => set('requestsAutoApprove', v)}
            options={[
              { value: 'admins', label: 'Bare administratorer' },
              { value: 'everyone', label: 'Alle' },
            ]}
          />
        </Row>
      </Section>
      <SaveBar dirty={dirty} saving={saving} onSave={() => void save().then(() => setTimeout(() => window.dispatchEvent(new Event('skjold:system-refresh')), 0))} onDiscard={discard} />
    </>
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

  return (
    <Section
      title={info.name}
      aside={
        test?.ok ? (
          <span style={{ display: 'inline-flex', gap: 8, alignItems: 'center' }}>
            <Dot tone="green" /> Tilkoblet · v{test.version}
          </span>
        ) : configured ? (
          <span style={{ display: 'inline-flex', gap: 8, alignItems: 'center' }}>
            <Dot tone={test && !test.ok ? 'red' : 'amber'} /> {test && !test.ok ? 'Feil' : 'Satt opp'}
          </span>
        ) : (
          <span className="a-faint">Ikke satt opp</span>
        )
      }
    >
      <div className="arow arow--stack">
        <div style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
          <span style={{ width: 36, height: 36, borderRadius: 10, display: 'grid', placeItems: 'center', background: `${info.color}22`, color: info.color, flex: 'none' }}>
            <AIcon name={kind === 'sonarr' ? 'tv' : 'film'} size={18} />
          </span>
          <div className="arow__help" style={{ margin: 0 }}>{info.what}</div>
        </div>
      </div>
      <Row label="Adresse" help={`F.eks. http://nas.local:${info.port} (med URL-base hvis du bruker en, f.eks. /${kind}).`}>
        <TextInput wide mono label={`${info.name}-adresse`} placeholder={`http://nas.local:${info.port}`} value={url} onChange={(v) => set(k('sonarrUrl', 'radarrUrl'), v as never)} />
      </Row>
      <Row label="API-nøkkel" help={hasKey ? 'En nøkkel er lagret. Skriv en ny for å bytte den.' : `Finnes i ${info.name} under Settings › General › Security.`}>
        <TextInput wide mono type="password" label={`${info.name} API-nøkkel`} placeholder={hasKey ? '•••••••• lagret' : '32 tegn'} value={typedKey} onChange={(v) => set(k('sonarrApiKey', 'radarrApiKey'), v as never)} />
      </Row>
      <Row label="Test tilkobling" help={test && !test.ok ? <span style={{ color: 'var(--a-red, #ff6b61)' }}>{test.error}</span> : test?.ok ? `${test.appName ?? info.name} ${test.version} · ${test.qualityProfiles?.length ?? 0} kvalitetsprofiler · ${test.rootFolders?.length ?? 0} rotmapper` : 'Henter versjon, kvalitetsprofiler og rotmapper.'}>
        <button className="abtn" disabled={!url || testing} onClick={() => void runTest()}>
          <AIcon name="refresh" size={15} /> {testing ? 'Tester …' : 'Test tilkobling'}
        </button>
      </Row>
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
          <Row label="Rotmappe" help="Hvor nye titler lagres. Mappen bør være et av bibliotekene i Skjold.">
            <Select
              label="Rotmappe"
              value={root || test.rootFolders?.[0]?.path || ''}
              onChange={(v) => set(k('sonarrRootFolder', 'radarrRootFolder'), String(v) as never)}
              options={(test.rootFolders ?? []).map((r) => ({ value: r.path, label: `${r.path}${r.freeSpace != null ? ` (${fmtBytes(r.freeSpace)} ledig)` : ''}` }))}
            />
          </Row>
          {kind === 'sonarr' && test.languageProfiles && test.languageProfiles.length > 0 && (
            <Row label="Språkprofil" help="Bare Sonarr v3.">
              <Select
                label="Språkprofil"
                value={form.sonarrLanguageProfileId || test.languageProfiles[0]!.id}
                onChange={(v) => set('sonarrLanguageProfileId', Number(v))}
                options={test.languageProfiles.map((p) => ({ value: p.id, label: p.name }))}
              />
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
                  { value: 'released', label: 'Utgitt (digitalt/fysisk)' },
                ]}
              />
            </Row>
          )}
        </>
      )}
    </Section>
  );
}
