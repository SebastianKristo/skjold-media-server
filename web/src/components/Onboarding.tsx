// Web version of the shared setup / sign-in template (apps/apple/Shared/Screens/OnboardingComponents.swift).
import { useId, useState, type ButtonHTMLAttributes, type InputHTMLAttributes, type ReactNode } from 'react';
import '../styles/onboarding.css';

// ───────────── Icons (outline, 24×24) used only on these screens

const P = {
  person: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4.5 20.5a7.5 7.5 0 0 1 15 0',
  lock: 'M6 10.5h12a1 1 0 0 1 1 1V20a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1v-8.5a1 1 0 0 1 1-1zM8 10.5V7.5a4 4 0 0 1 8 0v3',
  eye: 'M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z',
  eyeOff: 'M3 3l18 18M10.6 5.6A9.6 9.6 0 0 1 12 5.5c6 0 9.5 6.5 9.5 6.5a17 17 0 0 1-3 3.8M6.6 6.6C4 8.3 2.5 12 2.5 12S6 18.5 12 18.5c1.8 0 3.3-.6 4.6-1.4M9.9 9.9a3 3 0 0 0 4.2 4.2',
  server: 'M4 4h16v6H4zM4 14h16v6H4zM7.5 7h.01M7.5 17h.01',
  key: 'M14.5 4a5.5 5.5 0 1 1-4.9 8L3 18.5V21h3v-2h2v-2h2l1.6-1.6A5.5 5.5 0 0 1 14.5 4zM16 8h.01',
  qr: 'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 14h2v2h-2zM14 18h2v2h-2zM18 18h2v2h-2zM16 16h2v2h-2z',
  back: 'M15 5l-7 7 7 7',
  info: 'M12 21.5a9.5 9.5 0 1 0 0-19 9.5 9.5 0 0 0 0 19zM12 7.5v6M12 16.5h.01',
  chevronDown: 'M6 9l6 6 6-6',
  gear: 'M12 15.2a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4zM19.4 13.5l1.6 1.2-2 3.4-1.9-.7a7.5 7.5 0 0 1-2 1.2l-.3 2h-4l-.3-2a7.5 7.5 0 0 1-2-1.2l-1.9.7-2-3.4 1.6-1.2a7.6 7.6 0 0 1 0-3l-1.6-1.2 2-3.4 1.9.7a7.5 7.5 0 0 1 2-1.2l.3-2h4l.3 2a7.5 7.5 0 0 1 2 1.2l1.9-.7 2 3.4-1.6 1.2a7.6 7.6 0 0 1 0 3z',
  film: 'M4 4h16v16H4zM8 4v16M16 4v16M4 9h4M4 15h4M16 9h4M16 15h4',
  check: 'M4.5 12.5 9.5 17.5 19.5 7',
  tv: 'M3 5.5h18v12H3zM8 21h8',
  phone: 'M7.5 2.5h9a1 1 0 0 1 1 1v17a1 1 0 0 1-1 1h-9a1 1 0 0 1-1-1v-17a1 1 0 0 1 1-1zM11 18.5h2',
  laptop: 'M5 5h14v10H5zM2.5 19h19',
  globe: 'M12 21.5a9.5 9.5 0 1 0 0-19 9.5 9.5 0 0 0 0 19zM2.5 12h19M12 2.5c2.5 2.6 3.8 5.8 3.8 9.5s-1.3 6.9-3.8 9.5c-2.5-2.6-3.8-5.8-3.8-9.5S9.5 5.1 12 2.5z',
} as const;
export type OnbIconName = keyof typeof P;

export function OnbIcon({ name, size = 20 }: { name: OnbIconName; size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.7} strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={P[name]} />
    </svg>
  );
}

// ───────────── Brand (brand/logo/skjold-merke-*.svg: five bars, the middle one gold)

const BARS: [number, number, boolean][] = [
  [0, 58.82, false],
  [36.76, 88.24, false],
  [73.53, 117.65, true],
  [110.29, 88.24, false],
  [147.06, 58.82, false],
];

export function BrandMark({ height = 28 }: { height?: number }) {
  return (
    <svg width={(height * 169.12) / 117.65} height={height} viewBox="0 0 169.12 117.65" aria-hidden="true" focusable="false">
      {BARS.map(([x, h, gold]) => (
        <rect key={x} x={x} y={0} width={22.06} height={h} rx={11.03} fill={gold ? '#D9A441' : '#F2F2EE'} />
      ))}
    </svg>
  );
}

/** Mark + SKJOLD MEDIA, top-left on setup / sign-in. */
export function BrandWordmark({ height = 26 }: { height?: number }) {
  return (
    <span className="onb-wordmark" aria-label="Skjold Media" role="img">
      <BrandMark height={height} />
      <span className="onb-wordmark__text" aria-hidden="true" style={{ fontSize: height * 0.78 }}>
        SKJOLD<span className="onb-wordmark__product">MEDIA</span>
      </span>
    </span>
  );
}

export function AppIcon({ size = 30 }: { size?: number }) {
  return (
    <span className="onb-appicon" style={{ width: size, height: size }} aria-hidden="true">
      <BrandMark height={size * 0.42} />
    </span>
  );
}

// ───────────── Scaffold

export function OnboardingScaffold({ warm, top, children }: { warm?: boolean; top: ReactNode; children: ReactNode }) {
  return (
    <div className={`onb ${warm ? 'onb--warm' : ''}`}>
      <div className="onb__bg" aria-hidden="true">
        <div className="onb__glow onb__glow--indigo" />
        <div className="onb__glow onb__glow--gold" />
        {warm && <div className="onb__glow onb__glow--ember" />}
        <div className="onb__fade" />
      </div>
      <main className="onb__inner">
        <div className="onb__top">{top}</div>
        <div className="onb__bottom">{children}</div>
      </main>
    </div>
  );
}

export function OnboardingTitle({ title, subtitle }: { title: string; subtitle?: ReactNode }) {
  return (
    <div>
      <h1 className="onb__title">{title}</h1>
      {subtitle && <p className="onb__subtitle">{subtitle}</p>}
    </div>
  );
}

// ───────────── Fields

export function FieldBox({ error, children }: { error?: boolean; children: ReactNode }) {
  return <div className={`onb-fieldbox ${error ? 'is-error' : ''}`}>{children}</div>;
}

type FieldProps = InputHTMLAttributes<HTMLInputElement> & { icon: OnbIconName; label: string; trailing?: ReactNode };

/** One row inside a FieldBox: leading icon, input (label is the accessible name + placeholder). */
export function FieldRow({ icon, label, trailing, placeholder, ...input }: FieldProps) {
  const id = useId();
  return (
    <label className="onb-field" htmlFor={id}>
      <span className="onb-field__icon">
        <OnbIcon name={icon} size={20} />
      </span>
      <input id={id} className="onb-field__input" aria-label={label} placeholder={placeholder ?? label} {...input} />
      {trailing}
    </label>
  );
}

/** Password row with show / hide toggle. */
export function PasswordRow(props: Omit<FieldProps, 'icon' | 'type' | 'trailing'>) {
  const [show, setShow] = useState(false);
  return (
    <FieldRow
      {...props}
      icon="lock"
      type={show ? 'text' : 'password'}
      autoCapitalize="off"
      autoCorrect="off"
      spellCheck={false}
      trailing={
        <button type="button" className="onb-field__trailing" onClick={() => setShow((s) => !s)} aria-label={show ? 'Skjul passord' : 'Vis passord'}>
          <OnbIcon name={show ? 'eyeOff' : 'eye'} size={21} />
        </button>
      }
    />
  );
}

export function ErrorRow({ message }: { message: string }) {
  return (
    <p className="onb-error" role="alert">
      <OnbIcon name="info" size={19} />
      <span>{message}</span>
    </p>
  );
}

export function StatusRow({ text, busy = true }: { text: string; busy?: boolean }) {
  return (
    <p className="onb-status" role="status">
      {busy && <span className="onb-spinner" aria-hidden="true" />}
      {text}
    </p>
  );
}

// ───────────── Buttons

type BtnProps = ButtonHTMLAttributes<HTMLButtonElement> & { loading?: boolean; icon?: ReactNode };

function Inner({ loading, icon, children }: { loading?: boolean; icon?: ReactNode; children: ReactNode }) {
  if (loading) return <span className="onb-spinner" aria-label="Laster" />;
  return (
    <>
      {icon}
      <span>{children}</span>
    </>
  );
}

export function PrimaryButton({ loading, icon, children, disabled, ...rest }: BtnProps) {
  return (
    <button className="onb-primary" disabled={disabled || loading} aria-busy={loading || undefined} {...rest}>
      <Inner loading={loading} icon={icon}>
        {children}
      </Inner>
    </button>
  );
}

export function SecondaryButton({ loading, icon, children, disabled, type = 'button', ...rest }: BtnProps) {
  return (
    <button type={type} className="onb-secondary onb-glass" disabled={disabled || loading} aria-busy={loading || undefined} {...rest}>
      <Inner loading={loading} icon={icon}>
        {children}
      </Inner>
    </button>
  );
}

export function BackButton({ onClick, label = 'Tilbake' }: { onClick: () => void; label?: string }) {
  return (
    <button type="button" className="onb-back onb-glass" onClick={onClick} aria-label={label} title={label}>
      <OnbIcon name="back" size={22} />
    </button>
  );
}

export function ServerChip({ name, address }: { name: string; address?: string }) {
  return (
    <span className="onb-chip onb-glass" title={address} aria-label={`Server: ${name}`}>
      <AppIcon size={30} />
      <span className="onb-chip__name">{name}</span>
    </span>
  );
}

export function OrDivider({ label = 'eller' }: { label?: string }) {
  return (
    <div className="onb-or" aria-hidden="true">
      {label}
    </div>
  );
}

/** «Avanserte valg» disclosure. */
export function AdvancedToggle({ open, onToggle, label = 'Avanserte valg' }: { open: boolean; onToggle: () => void; label?: string }) {
  return (
    <button type="button" className="onb-link" aria-expanded={open} onClick={onToggle}>
      <OnbIcon name="gear" size={20} />
      {label}
      <span className="onb-link__chev">
        <OnbIcon name="chevronDown" size={16} />
      </span>
    </button>
  );
}
