import { useEffect, useState } from 'react';
import { NavLink, Outlet, useLocation } from 'react-router-dom';
import { useAuth } from '../auth/AuthContext';
import { Icon, Logo, type IconName } from './Icon';

const NAV: { to: string; label: string; short?: string; icon: IconName; end?: boolean }[] = [
  { to: '/', label: 'Hjem', icon: 'home', end: true },
  { to: '/movies', label: 'Filmer', icon: 'film' },
  { to: '/shows', label: 'Serier', icon: 'tv' },
  { to: '/search', label: 'Søk', icon: 'search' },
  { to: '/downloads', label: 'Nedlastinger', short: 'Offline', icon: 'download' },
  { to: '/settings', label: 'Innstillinger', short: 'Mer', icon: 'settings' },
];

export function AppShell() {
  const { user, system } = useAuth();
  const [scrolled, setScrolled] = useState(false);
  const loc = useLocation();

  useEffect(() => {
    const on = () => setScrolled(window.scrollY > 8);
    on();
    window.addEventListener('scroll', on, { passive: true });
    return () => window.removeEventListener('scroll', on);
  }, []);

  useEffect(() => {
    window.scrollTo(0, 0);
  }, [loc.pathname]);

  return (
    <div className="shell">
      <a href="#main" className="skip-link">
        Hopp til innhold
      </a>
      <header className={`topbar ${scrolled ? 'is-scrolled' : ''}`}>
        <NavLink to="/" className="topbar__brand" aria-label={system?.name ?? 'Skjold'}>
          <Logo size={28} />
          <span className="topbar__name">{system?.name || 'Skjold'}</span>
        </NavLink>
        <nav className="topbar__nav" aria-label="Hovedmeny">
          {NAV.map((n) => (
            <NavLink key={n.to} to={n.to} end={n.end} className="topbar__link" data-nav>
              {n.label}
            </NavLink>
          ))}
        </nav>
        <NavLink to="/settings" className="topbar__avatar" aria-label={`Konto: ${user?.username ?? ''}`} title={user?.username}>
          {(user?.username ?? '?').slice(0, 1).toUpperCase()}
        </NavLink>
      </header>
      <main id="main" className="main">
        <Outlet />
      </main>
      <nav className="tabbar glass" aria-label="Hovedmeny">
        {NAV.map((n) => (
          <NavLink key={n.to} to={n.to} end={n.end} className="tabbar__link">
            <Icon name={n.icon} size={22} />
            <span>{n.short ?? n.label}</span>
          </NavLink>
        ))}
      </nav>
    </div>
  );
}
