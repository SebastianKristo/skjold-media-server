import type { Preferences, QualityId, SubtitleMode } from '../../api/types';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { LANGUAGE_CHOICES } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';

const SUB_MODES: { id: SubtitleMode; label: string; hint: string }[] = [
  { id: 'auto', label: 'Automatisk', hint: 'Når lyden ikke er på foretrukket språk' },
  { id: 'always', label: 'Alltid', hint: 'Vis alltid undertekster når de finnes' },
  { id: 'forcedOnly', label: 'Kun tvungne', hint: 'Bare for fremmedspråklige partier' },
  { id: 'off', label: 'Av', hint: 'Aldri vis undertekster automatisk' },
];

export function PlaybackSettings() {
  const { user, qualities, updatePreferences } = useAuth();
  const notify = useToast();
  if (!user) return null;
  const p = user.preferences;

  const save = async (patch: Partial<Preferences>) => {
    try {
      await updatePreferences(patch);
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  return (
    <div className="settings-section">
      <h2 className="title">Avspilling</h2>

      <div className="group glass-card">
        <h3 className="group__title">Strømmekvalitet</h3>
        <Row label="Wi‑Fi / kablet" hint="Brukes når enheten ikke er på mobildata">
          <select className="input input--sm" value={p.qualityWifi} onChange={(e) => save({ qualityWifi: e.target.value as QualityId })}>
            {qualities.map((q) => (
              <option key={q.id} value={q.id}>
                {q.label}
              </option>
            ))}
          </select>
        </Row>
        <Row label="Mobildata" hint="Når nettleseren melder mobilnett eller datasparing">
          <select className="input input--sm" value={p.qualityCellular} onChange={(e) => save({ qualityCellular: e.target.value as QualityId })}>
            {qualities.map((q) => (
              <option key={q.id} value={q.id}>
                {q.label}
              </option>
            ))}
          </select>
        </Row>
      </div>

      <div className="group glass-card">
        <h3 className="group__title">Språk</h3>
        <Row label="Lydspråk">
          <select className="input input--sm" value={p.audioLanguage ?? ''} onChange={(e) => save({ audioLanguage: e.target.value || null })}>
            <option value="">Originalspråk</option>
            {LANGUAGE_CHOICES.map((l) => (
              <option key={l.code} value={l.code}>
                {l.name}
              </option>
            ))}
          </select>
        </Row>
        <Row label="Undertekstspråk">
          <select className="input input--sm" value={p.subtitleLanguage ?? ''} onChange={(e) => save({ subtitleLanguage: e.target.value || null })}>
            <option value="">Ingen</option>
            {LANGUAGE_CHOICES.map((l) => (
              <option key={l.code} value={l.code}>
                {l.name}
              </option>
            ))}
          </select>
        </Row>
        <Row label="Vis undertekster" hint={SUB_MODES.find((m) => m.id === p.subtitleMode)?.hint}>
          <select className="input input--sm" value={p.subtitleMode} onChange={(e) => save({ subtitleMode: e.target.value as SubtitleMode })}>
            {SUB_MODES.map((m) => (
              <option key={m.id} value={m.id}>
                {m.label}
              </option>
            ))}
          </select>
        </Row>
      </div>

      <div className="group glass-card">
        <h3 className="group__title">Serier</h3>
        <Row label="Hopp over intro automatisk" hint="Ellers vises knappen «Hopp over intro»">
          <Toggle checked={p.autoSkipIntro} onChange={(v) => save({ autoSkipIntro: v })} label="Hopp over intro automatisk" />
        </Row>
        <Row label="Spill neste episode automatisk" hint="Starter neste episode etter nedtelling">
          <Toggle checked={p.autoPlayNext} onChange={(v) => save({ autoPlayNext: v })} label="Spill neste episode automatisk" />
        </Row>
      </div>
    </div>
  );
}

export function Row({ label, hint, children }: { label: string; hint?: string; children: React.ReactNode }) {
  return (
    <div className="setting-row">
      <div className="setting-row__text">
        <div className="setting-row__label">{label}</div>
        {hint && <div className="setting-row__hint">{hint}</div>}
      </div>
      <div className="setting-row__control">{children}</div>
    </div>
  );
}

export function Toggle({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <button role="switch" aria-checked={checked} aria-label={label} className={`switch ${checked ? 'is-on' : ''}`} onClick={() => onChange(!checked)} data-nav>
      <span className="switch__knob" />
    </button>
  );
}
