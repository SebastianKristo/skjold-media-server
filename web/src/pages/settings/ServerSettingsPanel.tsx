import { useEffect, useState, type FormEvent } from 'react';
import { api } from '../../api/endpoints';
import type { HwAccel, ServerSettings } from '../../api/types';
import { ErrorState, PageLoader, Spinner } from '../../components/Feedback';
import { useToast } from '../../components/Toast';
import { errorMessage, useAsync } from '../../utils/hooks';
import { SkjoldIdServerSettings } from './PasswordlessSettings';
import { CloudSettings } from './CloudSettings';
import { Toggle } from './PlaybackSettings';

const HW: { id: HwAccel; label: string }[] = [
  { id: 'none', label: 'Ingen (programvare)' },
  { id: 'vaapi', label: 'VA-API (Intel/AMD, Linux)' },
  { id: 'qsv', label: 'Intel Quick Sync' },
  { id: 'nvenc', label: 'NVIDIA NVENC' },
  { id: 'videotoolbox', label: 'VideoToolbox (macOS)' },
];

const SECRET_FIELDS: (keyof ServerSettings)[] = ['tmdbApiKey', 'openSubtitlesApiKey', 'openSubtitlesPassword'];

export function ServerSettingsPanel() {
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => api.settings(), []);
  const [form, setForm] = useState<ServerSettings | null>(null);
  const [dirty, setDirty] = useState<Set<keyof ServerSettings>>(new Set());
  const [busy, setBusy] = useState(false);
  const [cloudRev, setCloudRev] = useState(0);

  useEffect(() => {
    if (data) {
      setForm(data);
      setDirty(new Set());
    }
  }, [data]);

  if (loading && !data) return <PageLoader />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  if (!form) return null;

  const set = <K extends keyof ServerSettings>(k: K, v: ServerSettings[K]) => {
    setForm({ ...form, [k]: v });
    setDirty((d) => new Set(d).add(k));
  };

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    // Only send changed fields so masked secrets are never echoed back.
    const patch: Partial<ServerSettings> = {};
    dirty.forEach((k) => {
      (patch as Record<string, unknown>)[k] = form[k];
    });
    if (!Object.keys(patch).length) return;
    setBusy(true);
    try {
      setData(await api.patchSettings(patch));
      notify('Innstillinger lagret', 'success');
    } catch (err) {
      notify(errorMessage(err), 'error');
    } finally {
      setBusy(false);
    }
  };

  const text = (k: keyof ServerSettings, label: string, opts: { hint?: string; placeholder?: string; type?: string } = {}) => (
    <label className="field">
      <span className="field__label">{label}</span>
      <input
        className={`input ${SECRET_FIELDS.includes(k) ? 'mono' : ''}`}
        type={opts.type ?? 'text'}
        value={String(form[k] ?? '')}
        placeholder={opts.placeholder}
        onFocus={(e) => SECRET_FIELDS.includes(k) && !dirty.has(k) && e.currentTarget.select()}
        onChange={(e) => set(k, e.target.value as never)}
        autoComplete="off"
        spellCheck={false}
      />
      {opts.hint && <span className="field__hint">{opts.hint}</span>}
    </label>
  );

  return (
    <form className="settings-section" onSubmit={submit}>
      <div className="settings-section__head">
        <h2 className="title">Server</h2>
        <button className="btn btn--primary btn--sm" disabled={busy || dirty.size === 0}>
          {busy ? <Spinner size={16} /> : 'Lagre endringer'}
        </button>
      </div>

      <div className="group glass-card form">
        <h3 className="group__title">Generelt</h3>
        {text('serverName', 'Servernavn')}
        {text('metadataLanguage', 'Metadataspråk', { hint: 'F.eks. nb-NO, en-US', placeholder: 'nb-NO' })}
        {text('remoteUrl', 'Ekstern adresse', { hint: 'Offentlig URL (f.eks. Cloudflare Tunnel) som apper bruker utenfor hjemmenettet.', placeholder: 'https://skjold.eksempel.no' })}
      </div>

      <div className="group glass-card form">
        <h3 className="group__title">Metadata og undertekster</h3>
        {text('tmdbApiKey', 'TMDB API-nøkkel', { hint: 'Hentes på themoviedb.org → Innstillinger → API.' })}
        {text('openSubtitlesApiKey', 'OpenSubtitles API-nøkkel')}
        <div className="form__row">
          {text('openSubtitlesUsername', 'OpenSubtitles brukernavn')}
          {text('openSubtitlesPassword', 'OpenSubtitles passord', { type: 'password' })}
        </div>
        <p className="field__hint">Hemmelige verdier vises maskert. Skriv inn en ny verdi for å endre.</p>
      </div>

      <div className="group glass-card form">
        <h3 className="group__title">Omkoding</h3>
        <label className="field">
          <span className="field__label">Maskinvareakselerasjon</span>
          <select className="input" value={form.hwAccel} onChange={(e) => set('hwAccel', e.target.value as HwAccel)}>
            {HW.map((h) => (
              <option key={h.id} value={h.id}>
                {h.label}
              </option>
            ))}
          </select>
        </label>
        <label className="field">
          <span className="field__label">Tråder for omkoding (0 = automatisk)</span>
          <input className="input" type="number" min={0} max={64} value={form.transcodeThreads} onChange={(e) => set('transcodeThreads', Number(e.target.value) || 0)} />
        </label>
        <div className="setting-row">
          <div className="setting-row__text">
            <div className="setting-row__label">Gjenkjenn intro og rulletekst</div>
            <div className="setting-row__hint">Analyserer lyd i nye episoder etter skanning</div>
          </div>
          <Toggle checked={form.segmentDetection} onChange={(v) => set('segmentDetection', v)} label="Gjenkjenn intro og rulletekst" />
        </div>
      </div>

      {/* Skjold Cloud fills in Skjold-ID, remoteUrl and users – reload those when it changes */}
      <CloudSettings
        onChanged={() => {
          setCloudRev((r) => r + 1);
          if (dirty.size === 0) reload();
        }}
      />
      <details className="group glass-card cloud-advanced">
        <summary>Avansert (manuelt oppsett)</summary>
        <SkjoldIdServerSettings key={cloudRev} embedded />
      </details>
    </form>
  );
}
