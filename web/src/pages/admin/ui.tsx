// Shared building blocks for /admin and /settings (Silo-style rows, toggles, selects, save bar, drawer, chart).
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { admin, type AdminSettings } from '../../api/admin';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';

/* ───────────────────────────── icons (24×24 stroke, original artwork) */
const P = {
  gauge: 'M12 14l4-4M4.5 18a9 9 0 1 1 15 0M12 14h.01',
  inbox: 'M4 13l2.5-8h11L20 13v6H4zM4 13h5l1 2h4l1-2h5',
  calendar: 'M4 6a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v14H4zM4 10h16M8 3v4M16 3v4',
  downloadCloud: 'M7 18a5 5 0 0 1-.9-9.9A6 6 0 0 1 17.7 9 4.5 4.5 0 0 1 18 18M12 11v9M8.5 16.5 12 20l3.5-3.5',
  pulse: 'M3 12h4l3-7 4 14 3-7h4',
  log: 'M5 4h14v16H5zM8 8h8M8 12h8M8 16h5',
  library: 'M4 4h4v16H4zM10 4h4v16h-4zM16 5l3.5-1 3 15.5-3.5 1z',
  users: 'M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM2 21a7 7 0 0 1 14 0M16 4a4 4 0 0 1 0 7M18 14a6 6 0 0 1 4 7',
  play: 'M7 4.5v15a.8.8 0 0 0 1.2.7l12-7.5a.8.8 0 0 0 0-1.4l-12-7.5A.8.8 0 0 0 7 4.5z',
  download: 'M12 3v12M7 10l5 5 5-5M4 19h16',
  server: 'M4 4h16v6H4zM4 14h16v6H4zM8 7h.01M8 17h.01',
  shield: 'M12 3 4.5 6v5.5c0 4.6 3.2 8.2 7.5 9.5 4.3-1.3 7.5-4.9 7.5-9.5V6z',
  puzzle: 'M10 4a2 2 0 1 1 4 0v2h4v4h2a2 2 0 1 1 0 4h-2v4h-4v-2a2 2 0 1 0-4 0v2H6v-4h2a2 2 0 1 0 0-4H6V6h4z',
  chevron: 'M9 5l7 7-7 7',
  chevronLeft: 'M15 5l-7 7 7 7',
  search: 'M11 4a7 7 0 1 0 0 14 7 7 0 0 0 0-14zM21 21l-4.5-4.5',
  refresh: 'M20 11a8 8 0 0 0-14.3-4.9L4 8M4 4v4h4M4 13a8 8 0 0 0 14.3 4.9L20 16M20 20v-4h-4',
  scan: 'M4 8V4h4M16 4h4v4M20 16v4h-4M8 20H4v-4M4 12h16',
  wand: 'M4 20 16 8M14 4v2M18 6h2M18 10v2M10 4h-2M15 7l2 2',
  edit: 'M4 20h4L19 9l-4-4L4 16zM13.5 6.5l4 4',
  trash: 'M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13',
  drag: 'M9 6h.01M15 6h.01M9 12h.01M15 12h.01M9 18h.01M15 18h.01',
  plus: 'M12 5v14M5 12h14',
  close: 'M6 6l12 12M18 6 6 18',
  stop: 'M6 6h12v12H6z',
  info: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 16v-5M12 8h.01',
  alert: 'M12 3 2 20h20zM12 10v4M12 17h.01',
  check: 'M4 12.5 9 17.5 20 6.5',
  arrowLeft: 'M19 12H5M11 6l-6 6 6 6',
  cpu: 'M7 7h10v10H7zM10 2v3M14 2v3M10 19v3M14 19v3M2 10h3M2 14h3M19 10h3M19 14h3',
  film: 'M4 4h16v16H4zM8 4v16M16 4v16M4 8h4M4 12h4M4 16h4M16 8h4M16 12h4M16 16h4',
  subtitles: 'M3 5h18v14H3zM7 11h4M13 11h4M7 15h6M15 15h2',
  sliders: 'M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0M14 4v4M8 10v4M16 16v4',
  globe: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM2 12h20M12 2c3 3.2 3 16.8 0 20M12 2c-3 3.2-3 16.8 0 20',
  cloud: 'M7 18a5 5 0 0 1-.9-9.9A6 6 0 0 1 17.7 9 4.5 4.5 0 0 1 17.5 18z',
  clock: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20zM12 6v6l4 2',
  key: 'M14 10a4 4 0 1 1-8 0 4 4 0 0 1 8 0zM13 12l8 8M18 17l2-2M16 15l2-2',
  monitor: 'M3 5h18v12H3zM8 21h8M12 17v4',
  bolt: 'M13 2 4 14h7l-1 8 9-12h-7z',
  external: 'M14 4h6v6M20 4l-9 9M18 14v6H4V6h6',
  user: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0',
  tv: 'M3 6h18v12H3zM8 21h8M12 18v3',
  phone: 'M7 2h10v20H7zM11 18h2',
  home: 'M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z',
  layers: 'M12 3 2 8l10 5 10-5zM2 13l10 5 10-5M2 18l10 5 10-5',
  grid: 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z',
  link: 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
  settings: 'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z',
} as const;
export type AIconName = keyof typeof P;

export function AIcon({ name, size = 16, className }: { name: AIconName; size?: number; className?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round" className={className} aria-hidden>
      <path d={P[name]} />
    </svg>
  );
}

/** Skjold mark (shield) – same geometry as brand/. */
export function SkjoldMark({ size = 22 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 32 32" aria-hidden>
      <path d="M16 2.5 4.5 6.8v8.4c0 7 4.8 12.4 11.5 14.3 6.7-1.9 11.5-7.3 11.5-14.3V6.8z" fill="#D9A441" />
      <path d="M16 7.5 9 10.1v5.2c0 4.3 2.9 7.6 7 8.8z" fill="#F0C46A" />
    </svg>
  );
}

/* ───────────────────────────── layout */
export function PageHeader({ title, description, crumb, actions }: { title: string; description?: ReactNode; crumb?: string; actions?: ReactNode }) {
  useEffect(() => {
    document.title = `${title} · Skjold`;
  }, [title]);
  return (
    <header className="a-head">
      <div>
        {crumb && <div className="a-head__crumb">{crumb}</div>}
        <h1>{title}</h1>
        {description && <p>{description}</p>}
      </div>
      {actions && <div className="a-head__actions">{actions}</div>}
    </header>
  );
}

export function Section({ title, aside, children }: { title?: string; aside?: ReactNode; children: ReactNode }) {
  return (
    <section className="a-section">
      {(title || aside) && (
        <div className="a-section__title">
          {title && <h2>{title}</h2>}
          {aside && <span>{aside}</span>}
        </div>
      )}
      <div className="agroup">{children}</div>
    </section>
  );
}

/** «Vis avansert / Skjul avansert» per page (off by default). */
const AdvancedCtx = createContext<{ open: boolean; toggle: () => void }>({ open: false, toggle: () => undefined });
export const useShowAdvanced = () => useContext(AdvancedCtx).open;
export const useAdvancedToggle = () => useContext(AdvancedCtx);
export function AdvancedProvider({ open, toggle, children }: { open: boolean; toggle: () => void; children: ReactNode }) {
  return <AdvancedCtx.Provider value={{ open, toggle }}>{children}</AdvancedCtx.Provider>;
}
/** Header button wired to the page's advanced state. */
export function AdvancedToggleButton() {
  const { open, toggle } = useAdvancedToggle();
  return <AdvancedButton open={open} onToggle={toggle} />;
}

/** Label + help on the left, control on the right (stacked on narrow screens). */
export function Row({
  label,
  help,
  children,
  advanced,
  disabledReason,
  stack,
  id,
}: {
  label: ReactNode;
  help?: ReactNode;
  children?: ReactNode;
  advanced?: boolean;
  disabledReason?: string | null;
  stack?: boolean;
  id?: string;
}) {
  const show = useShowAdvanced();
  const ref = useRef<HTMLDivElement>(null);
  const [hl, setHl] = useState(false);
  useEffect(() => {
    // ?finn=<label> from the sidebar search highlights the row
    const q = new URLSearchParams(window.location.search).get('finn');
    if (q && typeof label === 'string' && label.toLowerCase() === q.toLowerCase()) {
      setHl(true);
      ref.current?.scrollIntoView({ block: 'center' });
    }
  }, [label]);
  if (advanced && !show) return null;
  return (
    <div ref={ref} id={id} className={`arow ${disabledReason ? 'is-disabled' : ''} ${stack ? 'arow--stack' : ''} ${hl ? 'is-hl' : ''}`}>
      <div>
        <div className="arow__label">
          {label}
          {advanced && <span className="a-adv-tag">Avansert</span>}
        </div>
        {help && <div className="arow__help">{help}</div>}
        {disabledReason && (
          <div className="arow__note">
            <AIcon name="info" size={14} /> {disabledReason}
          </div>
        )}
      </div>
      {children !== undefined && <div className="arow__control">{children}</div>}
    </div>
  );
}

export function Switch({ checked, onChange, label, disabled }: { checked: boolean; onChange: (v: boolean) => void; label: string; disabled?: boolean }) {
  return <button type="button" role="switch" aria-checked={checked} aria-label={label} disabled={disabled} className={`aswitch ${checked ? 'is-on' : ''}`} onClick={() => onChange(!checked)} />;
}

export function Select<T extends string | number>({
  value,
  onChange,
  options,
  label,
  disabled,
}: {
  value: T;
  onChange: (v: T) => void;
  options: { value: T; label: string; disabled?: boolean }[];
  label: string;
  disabled?: boolean;
}) {
  return (
    <select
      className="aselect"
      aria-label={label}
      disabled={disabled}
      value={String(value)}
      onChange={(e) => {
        const o = options.find((x) => String(x.value) === e.target.value);
        if (o) onChange(o.value);
      }}
    >
      {options.map((o) => (
        <option key={String(o.value)} value={String(o.value)} disabled={o.disabled}>
          {o.label}
        </option>
      ))}
    </select>
  );
}

export function NumberInput({ value, onChange, min, max, unit, label, disabled }: { value: number; onChange: (v: number) => void; min?: number; max?: number; unit?: string; label: string; disabled?: boolean }) {
  const [text, setText] = useState(String(value));
  useEffect(() => setText(String(value)), [value]);
  return (
    <>
      <input
        className="ainput ainput--num"
        inputMode="numeric"
        aria-label={label}
        disabled={disabled}
        value={text}
        onChange={(e) => {
          setText(e.target.value);
          const n = Number(e.target.value);
          if (e.target.value.trim() !== '' && Number.isFinite(n)) onChange(n);
        }}
        onBlur={() => {
          let n = Number(text);
          if (!Number.isFinite(n)) n = value;
          if (min !== undefined) n = Math.max(min, n);
          if (max !== undefined) n = Math.min(max, n);
          setText(String(n));
          onChange(n);
        }}
      />
      {unit && <span className="a-unit">{unit}</span>}
    </>
  );
}

export function TextInput({ value, onChange, label, placeholder, mono, wide, type = 'text', disabled }: { value: string; onChange: (v: string) => void; label: string; placeholder?: string; mono?: boolean; wide?: boolean; type?: string; disabled?: boolean }) {
  return (
    <input
      className={`ainput ${wide ? 'ainput--wide' : ''} ${mono ? 'mono' : ''}`}
      type={type}
      aria-label={label}
      placeholder={placeholder}
      disabled={disabled}
      value={value}
      autoComplete="off"
      spellCheck={false}
      onChange={(e) => onChange(e.target.value)}
    />
  );
}

export function Seg<T extends string>({ value, onChange, options }: { value: T; onChange: (v: T) => void; options: { value: T; label: ReactNode }[] }) {
  return (
    <div className="a-seg" role="tablist">
      {options.map((o) => (
        <button key={o.value} type="button" role="tab" aria-selected={o.value === value} className={o.value === value ? 'is-on' : ''} onClick={() => onChange(o.value)}>
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function APill({ tone, children, mono }: { tone?: 'gold' | 'green' | 'amber' | 'red' | 'blue'; children: ReactNode; mono?: boolean }) {
  return <span className={`apill ${tone ? `apill--${tone}` : ''} ${mono ? 'apill--mono' : ''}`}>{children}</span>;
}

export function Dot({ tone }: { tone?: 'green' | 'amber' | 'red' }) {
  return <span className={`adot ${tone ? `adot--${tone}` : ''}`} aria-hidden />;
}

export function Empty({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="a-empty">
      <b>{title}</b>
      {children}
    </div>
  );
}

export function Loading() {
  return <Empty title="Laster …" />;
}

export function ErrorBox({ error, onRetry }: { error: unknown; onRetry?: () => void }) {
  return (
    <div className="agroup">
      <Empty title="Kunne ikke laste">
        <div className="a-muted">{errorMessage(error)}</div>
        {onRetry && (
          <button className="abtn abtn--sm" style={{ marginTop: 12 }} onClick={onRetry}>
            Prøv igjen
          </button>
        )}
      </Empty>
    </div>
  );
}

export function AdvancedButton({ open, onToggle }: { open: boolean; onToggle: () => void }) {
  return (
    <button className="abtn" onClick={onToggle} aria-pressed={open}>
      <AIcon name="sliders" size={15} /> {open ? 'Skjul avansert' : 'Vis avansert'}
    </button>
  );
}

/* ───────────────────────────── drawer / sheet */
function Overlay({ onClose, children }: { onClose: () => void; children: ReactNode }) {
  useEffect(() => {
    const k = (e: KeyboardEvent) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', k);
    document.body.style.overflow = 'hidden';
    return () => {
      window.removeEventListener('keydown', k);
      document.body.style.overflow = '';
    };
  }, [onClose]);
  return createPortal(
    <div className="a-scrim adm-portal" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      {children}
    </div>,
    document.body,
  );
}

export function Drawer({ title, onClose, children, footer }: { title: string; onClose: () => void; children: ReactNode; footer?: ReactNode }) {
  return (
    <Overlay onClose={onClose}>
      <div className="a-drawer adm-vars" role="dialog" aria-modal="true" aria-label={title}>
        <div className="a-panel__head">
          <h2>{title}</h2>
          <button className="abtn abtn--icon abtn--ghost" onClick={onClose} aria-label="Lukk">
            <AIcon name="close" />
          </button>
        </div>
        <div className="a-panel__body">{children}</div>
        {footer && <div className="a-panel__foot">{footer}</div>}
      </div>
    </Overlay>
  );
}

export function Sheet({ title, onClose, children, footer }: { title: string; onClose: () => void; children: ReactNode; footer?: ReactNode }) {
  return (
    <Overlay onClose={onClose}>
      <div className="a-sheet adm-vars" role="dialog" aria-modal="true" aria-label={title}>
        <div className="a-panel__head">
          <h2>{title}</h2>
          <button className="abtn abtn--icon abtn--ghost" onClick={onClose} aria-label="Lukk">
            <AIcon name="close" />
          </button>
        </div>
        <div className="a-panel__body">{children}</div>
        {footer && <div className="a-panel__foot">{footer}</div>}
      </div>
    </Overlay>
  );
}

/* ───────────────────────────── settings form (shared /api/settings cache) */
let settingsCache: Promise<AdminSettings> | null = null;
let settingsValue: AdminSettings | null = null;
const settingsListeners = new Set<(s: AdminSettings) => void>();

export function loadSettings(fresh = false): Promise<AdminSettings> {
  if (!settingsCache || fresh) {
    settingsCache = admin.settings().then((s) => {
      settingsValue = s;
      settingsListeners.forEach((l) => l(s));
      return s;
    });
    settingsCache.catch(() => (settingsCache = null));
  }
  return settingsCache;
}

export function useServerSettings() {
  const [data, setData] = useState<AdminSettings | null>(settingsValue);
  const [error, setError] = useState<unknown>(null);
  useEffect(() => {
    settingsListeners.add(setData);
    loadSettings().then(setData, setError);
    return () => {
      settingsListeners.delete(setData);
    };
  }, []);
  return { data, error, reload: () => loadSettings(true).then(setData, setError) };
}

/**
 * Local draft of a set of server settings: `dirty` drives «Lagre endringer»; secrets ('••••') are only sent when changed.
 */
export function useSettingsForm() {
  const { data, error, reload } = useServerSettings();
  const [draft, setDraft] = useState<Partial<AdminSettings>>({});
  const [saving, setSaving] = useState(false);
  const notify = useToast();
  const form = useMemo(() => (data ? ({ ...data, ...draft } as AdminSettings) : null), [data, draft]);
  const dirtyKeys = useMemo(
    () => (data ? (Object.keys(draft) as (keyof AdminSettings)[]).filter((k) => JSON.stringify(draft[k]) !== JSON.stringify(data[k])) : []),
    [data, draft],
  );
  const set = useCallback(<K extends keyof AdminSettings>(k: K, v: AdminSettings[K]) => setDraft((d) => ({ ...d, [k]: v })), []);
  const discard = useCallback(() => setDraft({}), []);
  const save = useCallback(async () => {
    if (!dirtyKeys.length) return;
    const patch: Partial<AdminSettings> = {};
    for (const k of dirtyKeys) (patch as Record<string, unknown>)[k] = draft[k];
    setSaving(true);
    try {
      const next = await admin.patchSettings(patch);
      settingsValue = next;
      settingsCache = Promise.resolve(next);
      settingsListeners.forEach((l) => l(next));
      setDraft({});
      notify('Endringene er lagret', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setSaving(false);
    }
  }, [dirtyKeys, draft, notify]);
  return { form, data, error, reload, set, dirty: dirtyKeys.length > 0, dirtyKeys, save, discard, saving };
}

export function SaveBar({ dirty, saving, onSave, onDiscard, note }: { dirty: boolean; saving: boolean; onSave: () => void; onDiscard: () => void; note?: ReactNode }) {
  useEffect(() => {
    if (!dirty) return;
    const warn = (e: BeforeUnloadEvent) => {
      e.preventDefault();
    };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [dirty]);
  return (
    <div className={`asave ${dirty ? 'is-dirty' : ''}`}>
      <div className="asave__text">
        {dirty ? <Dot tone="amber" /> : <AIcon name="check" size={14} />}
        {dirty ? 'Du har ulagrede endringer' : note ?? 'Alle endringer er lagret'}
      </div>
      <div className="asave__actions">
        {dirty && (
          <button className="abtn abtn--sm abtn--ghost" onClick={onDiscard} disabled={saving}>
            Forkast
          </button>
        )}
        <button className="abtn abtn--primary abtn--sm" disabled={!dirty || saving} onClick={onSave}>
          {saving ? 'Lagrer …' : 'Lagre endringer'}
        </button>
      </div>
    </div>
  );
}

/* ───────────────────────────── polling */
export function usePoll<T>(load: () => Promise<T>, ms: number, deps: unknown[] = []) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<unknown>(null);
  const [at, setAt] = useState<number>(0);
  const ref = useRef(load);
  ref.current = load;
  const reload = useCallback(() => ref.current().then((d) => {
    setData(d);
    setError(null);
    setAt(Date.now());
  }, setError), []);
  useEffect(() => {
    void reload();
    if (!ms) return;
    const t = window.setInterval(() => document.visibilityState === 'visible' && void reload(), ms);
    return () => window.clearInterval(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  return { data, error, reload, at, setData };
}

/* ───────────────────────────── formatting */
export function fmtBytes(n: number | null | undefined, digits = 1): string {
  if (n == null) return '–';
  const u = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  let i = 0;
  let v = n;
  while (v >= 1000 && i < u.length - 1) {
    v /= 1000;
    i++;
  }
  return `${v.toLocaleString('nb-NO', { maximumFractionDigits: i ? digits : 0 })} ${u[i]}`;
}
export function fmtDuration(sec: number | null | undefined): string {
  if (sec == null || !isFinite(sec)) return '–';
  const s = Math.max(0, Math.round(sec));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (h >= 24) return `${Math.floor(h / 24)} d ${h % 24} t`;
  if (h) return `${h} t ${m} min`;
  if (m) return `${m} min`;
  return `${s} s`;
}
export function fmtClock(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  return h ? `${h}:${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}` : `${m}:${String(r).padStart(2, '0')}`;
}
export function fmtAgo(iso: string | null | undefined): string {
  if (!iso) return 'aldri';
  const d = (Date.now() - Date.parse(iso)) / 1000;
  if (d < 60) return 'nå nettopp';
  if (d < 3600) return `for ${Math.floor(d / 60)} min siden`;
  if (d < 86400) return `for ${Math.floor(d / 3600)} t siden`;
  return `for ${Math.floor(d / 86400)} d siden`;
}
export const METHOD_LABEL: Record<string, string> = { direct: 'Direkte', remux: 'Remuks', transcode: 'Transkoding' };
export const METHOD_TONE: Record<string, 'green' | 'blue' | 'gold'> = { direct: 'green', remux: 'blue', transcode: 'gold' };

export function hue(text: string) {
  let h = 0;
  for (const c of text) h = (h * 31 + c.charCodeAt(0)) % 360;
  return h;
}
export function Initials({ name, src, round, size = 40 }: { name: string; src?: string | null; round?: boolean; size?: number }) {
  const [failed, setFailed] = useState(false);
  const initials = name.split(/[\s._-]+/).filter(Boolean).slice(0, 2).map((x) => x[0]!.toUpperCase()).join('') || '?';
  return (
    <span className={`a-avatar ${round ? 'a-avatar--round' : ''}`} style={{ width: size, height: size, background: `hsl(${hue(name)} 32% 28%)`, fontSize: size * 0.36 }}>
      {src && !failed ? <img src={src} alt="" onError={() => setFailed(true)} /> : initials}
    </span>
  );
}

/* ───────────────────────────── line chart (single series, crosshair tooltip, table view) */
export function LineChart({ points, format, label, timeFormat }: { points: { t: string; v: number }[]; format: (v: number) => string; label: string; timeFormat: (iso: string) => string }) {
  const wrap = useRef<HTMLDivElement>(null);
  const [hover, setHover] = useState<number | null>(null);
  const [table, setTable] = useState(false);
  // Draw at the real pixel width so axis text is never stretched
  const [W, setW] = useState(600);
  useEffect(() => {
    const el = wrap.current;
    if (!el) return;
    const ro = new ResizeObserver(([e]) => setW(Math.max(240, Math.round(e!.contentRect.width))));
    ro.observe(el);
    return () => ro.disconnect();
  }, [table]);
  const H = 180;
  const padL = 44;
  const padB = 22;
  const max = Math.max(1, ...points.map((p) => p.v));
  const niceMax = (() => {
    const p = Math.pow(10, Math.floor(Math.log10(max)));
    const n = Math.ceil(max / p);
    return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10) * p;
  })();
  const x = (i: number) => padL + (i / Math.max(1, points.length - 1)) * (W - padL - 4);
  const y = (v: number) => 6 + (1 - v / niceMax) * (H - padB - 6);
  const d = points.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(p.v).toFixed(1)}`).join(' ');
  const area = points.length ? `${d} L${x(points.length - 1)},${y(0)} L${x(0)},${y(0)} Z` : '';
  // Keep the highest tick of labels that round to the same text (e.g. 0,5 and 1 streams both read «1»)
  const ticks = [0, niceMax / 2, niceMax].filter((t, i, a) => !a.slice(i + 1).some((u) => format(u) === format(t)));
  const xt = points.length > 1 ? [0, Math.floor((points.length - 1) / 2), points.length - 1] : [0];
  const onMove = (e: React.PointerEvent) => {
    const r = wrap.current!.getBoundingClientRect();
    const rel = ((e.clientX - r.left) / r.width) * W;
    const i = Math.round(((rel - padL) / (W - padL - 4)) * (points.length - 1));
    setHover(Math.max(0, Math.min(points.length - 1, i)));
  };
  const hp = hover !== null ? points[hover] : null;
  return (
    <div className="a-chart">
      {table ? (
        <div className="atable-wrap" style={{ maxHeight: 200, overflow: 'auto' }}>
          <table className="atable">
            <thead>
              <tr>
                <th>Tid</th>
                <th>{label}</th>
              </tr>
            </thead>
            <tbody>
              {points.filter((p) => p.v > 0).map((p) => (
                <tr key={p.t}>
                  <td className="num">{timeFormat(p.t)}</td>
                  <td className="num">{format(p.v)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : (
        <div ref={wrap} onPointerMove={onMove} onPointerLeave={() => setHover(null)} style={{ position: 'relative' }}>
          <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-label={`${label}, høyeste verdi ${format(max)}`}>
            <defs>
              <linearGradient id={`g-${label}`} x1="0" x2="0" y1="0" y2="1">
                <stop offset="0" stopColor="#D9A441" stopOpacity="0.28" />
                <stop offset="1" stopColor="#D9A441" stopOpacity="0" />
              </linearGradient>
            </defs>
            {ticks.map((t) => (
              <g key={t}>
                <line className="a-chart__grid" x1={padL} x2={W} y1={y(t)} y2={y(t)} vectorEffect="non-scaling-stroke" />
                <text className="a-chart__axis" x={padL - 8} y={y(t) + 3} textAnchor="end">
                  {format(t)}
                </text>
              </g>
            ))}
            {xt.map((i) => (
              <text key={i} className="a-chart__axis" x={x(i)} y={H - 4} textAnchor={i === 0 ? 'start' : i === points.length - 1 ? 'end' : 'middle'}>
                {points[i] ? timeFormat(points[i]!.t) : ''}
              </text>
            ))}
            <path d={area} fill={`url(#g-${label})`} />
            <path d={d} fill="none" stroke="#D9A441" strokeWidth={2} vectorEffect="non-scaling-stroke" strokeLinejoin="round" />
            {hp && hover !== null && <line x1={x(hover)} x2={x(hover)} y1={6} y2={y(0)} stroke="rgba(255,255,255,.25)" vectorEffect="non-scaling-stroke" />}
          </svg>
          {hp && hover !== null && (
            <>
              <span
                style={{ position: 'absolute', left: `${(x(hover) / W) * 100}%`, top: `${(y(hp.v) / H) * 100}%`, width: 9, height: 9, borderRadius: 9, background: '#D9A441', border: '2px solid #141416', transform: 'translate(-50%,-50%)', pointerEvents: 'none' }}
              />
              <div className="a-chart__tip" style={{ left: `${(x(hover) / W) * 100}%`, top: `${(y(hp.v) / H) * 100}%` }}>
                <span className="a-muted">{timeFormat(hp.t)}</span> · <b>{format(hp.v)}</b>
              </div>
            </>
          )}
        </div>
      )}
      <button className="a-link" style={{ fontSize: 12, marginTop: 8 }} onClick={() => setTable((t) => !t)}>
        {table ? 'Vis som graf' : 'Vis som tabell'}
      </button>
    </div>
  );
}
