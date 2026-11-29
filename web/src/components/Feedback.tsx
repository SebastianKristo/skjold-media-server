import type { ReactNode } from 'react';
import { Icon, type IconName } from './Icon';

export function Spinner({ size = 28, label = 'Laster…' }: { size?: number; label?: string }) {
  return (
    <span className="spinner" style={{ width: size, height: size }} role="progressbar" aria-label={label} />
  );
}

export function PageLoader() {
  return (
    <div className="page-loader">
      <Spinner size={36} />
    </div>
  );
}

export function EmptyState({
  icon = 'info',
  title,
  children,
  action,
}: {
  icon?: IconName;
  title: string;
  children?: ReactNode;
  action?: ReactNode;
}) {
  return (
    <div className="empty-state">
      <div className="empty-state__icon">
        <Icon name={icon} size={32} />
      </div>
      <h2 className="empty-state__title">{title}</h2>
      {children && <p className="empty-state__text">{children}</p>}
      {action}
    </div>
  );
}

export function ErrorState({ error, onRetry }: { error: unknown; onRetry?: () => void }) {
  const msg = error instanceof Error ? error.message : String(error ?? 'Ukjent feil');
  return (
    <EmptyState
      icon="info"
      title="Noe gikk galt"
      action={
        onRetry && (
          <button className="btn btn--secondary" onClick={onRetry} data-nav>
            Prøv igjen
          </button>
        )
      }
    >
      {msg}
    </EmptyState>
  );
}

export function ProgressBar({ value, className = '' }: { value: number; className?: string }) {
  const pct = Math.max(0, Math.min(1, value)) * 100;
  return (
    <div className={`progress ${className}`} role="progressbar" aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(pct)}>
      <div className="progress__fill" style={{ width: `${pct}%` }} />
    </div>
  );
}

export function Pill({ children, accent }: { children: ReactNode; accent?: boolean }) {
  return <span className={`pill ${accent ? 'pill--accent' : ''}`}>{children}</span>;
}
