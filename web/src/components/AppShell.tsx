import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Link, NavLink, Outlet, useLocation, useNavigate, useNavigationType } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { Library, PlaybackSession, Task } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { useInterval } from '../utils/hooks';
import { readLocal, writeLocal } from '../utils/storage';
import { ProgressBar, Spinner } from './Feedback';
import { Icon, Logo, type IconName } from './Icon';
import { Menu } from './Menu';
import { libraryHref, ShellDataProvider, useShellData } from './ShellData';

/** Bottom tab bar (phones / small tablets). */
const TABS: { to: string; label: string; short?: string; icon: IconName; end?: boolean }[] = [
  { to: '/', label: 'Hjem', icon: 'home', end: true },
  { to: '/movies', label: 'Filmer', icon: 'film' },
  { to: '/shows', label: 'Serier', icon: 'tv' },
  { to: '/search', label: 'Søk', icon: 'search' },
  { to: '/downloads', label: 'Nedlastinger', short: 'Offline', icon: 'download' },
  { to: '/settings', label: 'Innstillinger', short: 'Mer', icon: 'settings' },
];

const ADMIN_TABS = ['libraries', 'users', 'server', 'tasks'];
const IS_MAC = typeof navigator !== 'undefined' && /mac|iphone|ipad/i.test(navigator.platform || navigator.userAgent);

export function AppShell() {
  return (
    <ShellDataProvider>
      <Shell />
    </ShellDataProvider>
  );
}

function Shell() {
  const loc = useLocation();
  const [collapsed, setCollapsed] = useState(() => readLocal('skjold.sidebarCollapsed', false));
  const [peek, setPeek] = useState(false);

  useEffect(() => {
    window.scrollTo(0, 0);
    setPeek(false);
  }, [loc.pathname]);

  const toggleSidebar = () => {
    if (window.matchMedia('(max-width: 1099px)').matches) {
      setPeek((p) => !p);
    } else {
      setCollapsed((c) => {
        writeLocal('skjold.sidebarCollapsed', !c);
        return !c;
      });
    }
  };

  return (
    <div className={`shell ${collapsed ? 'shell--collapsed' : ''} ${peek ? 'shell--peek' : ''}`}>
      <a href="#main" className="skip-link">
        Hopp til innhold
      </a>
      <TopBar onToggleSidebar={toggleSidebar} sidebarOpen={peek || !collapsed} />
      <Sidebar />
      {peek && <div className="sidebar-scrim" onClick={() => setPeek(false)} aria-hidden />}
      <main id="main" className="main">
        <Outlet />
      </main>
      <nav className="tabbar glass" aria-label="Hovedmeny">
        {TABS.map((n) => (
          <NavLink key={n.to} to={n.to} end={n.end} className="tabbar__link">
            <Icon name={n.icon} size={22} />
            <span>{n.short ?? n.label}</span>
          </NavLink>
        ))}
      </nav>
    </div>
  );
}

/* ───────────────────────────── Top bar */

function TopBar({ onToggleSidebar, sidebarOpen }: { onToggleSidebar: () => void; sidebarOpen: boolean }) {
  const { user, system, logout } = useAuth();
  const navigate = useNavigate();
  const loc = useLocation();
  const navType = useNavigationType();
  const maxIdx = useRef(0);
  const [hist, setHist] = useState({ back: false, forward: false });

  // Track browser history position so the arrows can be disabled at the ends.
  useEffect(() => {
    const idx = (window.history.state as { idx?: number } | null)?.idx ?? 0;
    if (navType === 'PUSH') maxIdx.current = idx;
    else maxIdx.current = Math.max(maxIdx.current, idx);
    setHist({ back: idx > 0, forward: idx < maxIdx.current });
  }, [loc.key, navType]);

  return (
    <header className="topbar">
      <button className="topbar__icon topbar__hamburger" onClick={onToggleSidebar} aria-label={sidebarOpen ? 'Skjul sidemeny' : 'Vis sidemeny'} title="Sidemeny" aria-expanded={sidebarOpen}>
        <Icon name="menu" size={22} />
      </button>
      <Link to="/" className="topbar__brand" aria-label={`${system?.name || 'Skjold'} – hjem`}>
        <Logo size={28} />
        <span className="topbar__name">Skjold</span>
      </Link>
      <div className="topbar__history">
        <button className="topbar__icon" onClick={() => navigate(-1)} disabled={!hist.back} aria-label="Tilbake" title="Tilbake">
          <Icon name="arrowLeft" size={20} />
        </button>
        <button className="topbar__icon" onClick={() => navigate(1)} disabled={!hist.forward} aria-label="Fremover" title="Fremover">
          <Icon name="arrowRight" size={20} />
        </button>
      </div>
      <TopSearch />
      <div className="topbar__right">
        <Link to="/search" className="topbar__icon topbar__search-mobile" aria-label="Søk">
          <Icon name="search" size={22} />
        </Link>
        {user?.isAdmin && <ActivityButton />}
        <Link to="/settings" className="topbar__icon topbar__settings" aria-label="Innstillinger" title="Innstillinger">
          <Icon name="settings" size={21} />
        </Link>
        <Menu
          label={`Konto: ${user?.username ?? ''}`}
          heading={user?.username}
          buttonClassName="topbar__avatar-btn"
          dataNav={false}
          trigger={
            <>
              <span className="avatar-circle">{(user?.username ?? '?').slice(0, 1).toUpperCase()}</span>
              <Icon name="chevronDown" size={14} className="topbar__avatar-chev" />
            </>
          }
          items={[
            { label: 'Innstillinger', icon: 'settings', onSelect: () => navigate('/settings') },
            { label: 'Konto', icon: 'user', onSelect: () => navigate('/settings?tab=account') },
            { label: 'Koble til en enhet', icon: 'link', onSelect: () => navigate('/link') },
            'separator',
            { label: 'Logg ut', icon: 'logout', danger: true, onSelect: () => void logout() },
          ]}
        />
      </div>
    </header>
  );
}

function TopSearch() {
  const navigate = useNavigate();
  const loc = useLocation();
  const onSearch = loc.pathname === '/search';
  const urlQ = onSearch ? new URLSearchParams(loc.search).get('q') ?? '' : '';
  const [value, setValue] = useState(urlQ);
  const input = useRef<HTMLInputElement>(null);

  // Clear when leaving the search page; adopt the URL when arriving from elsewhere.
  useEffect(() => {
    if (!onSearch) setValue('');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [onSearch]);
  useEffect(() => {
    if (onSearch && document.activeElement !== input.current) setValue(urlQ);
  }, [onSearch, urlQ]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        const el = input.current;
        if (el && el.offsetParent !== null) {
          el.focus();
          el.select();
        } else navigate('/search');
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [navigate]);

  const go = (v: string) => {
    const q = v.trim();
    navigate(q ? `/search?q=${encodeURIComponent(q)}` : '/search', { replace: window.location.pathname === '/search' });
  };

  return (
    <form
      className="topsearch"
      role="search"
      onSubmit={(e) => {
        e.preventDefault();
        go(value);
      }}
    >
      <Icon name="search" size={18} className="topsearch__icon" />
      <input
        ref={input}
        type="search"
        className="topsearch__input"
        placeholder="Søk i filmer, serier og personer"
        aria-label="Søk"
        value={value}
        onChange={(e) => {
          setValue(e.target.value);
          go(e.target.value);
        }}
        onKeyDown={(e) => {
          if (e.key === 'Escape') {
            setValue('');
            input.current?.blur();
          }
        }}
      />
      <kbd className="topsearch__kbd" aria-hidden>
        {IS_MAC ? '⌘K' : 'Ctrl K'}
      </kbd>
    </form>
  );
}

const TASK_STATUS: Record<string, string> = {
  queued: 'I kø',
  pending: 'Venter',
  running: 'Kjører',
  completed: 'Fullført',
  done: 'Fullført',
  failed: 'Feilet',
  cancelled: 'Avbrutt',
};

function ActivityButton() {
  const [open, setOpen] = useState(false);
  const [tasks, setTasks] = useState<Task[] | null>(null);
  const [sessions, setSessions] = useState<PlaybackSession[] | null>(null);
  const wrap = useRef<HTMLDivElement>(null);

  const load = () => {
    api.tasks().then(setTasks).catch(() => setTasks((t) => t ?? []));
    if (open) api.sessions().then(setSessions).catch(() => setSessions((s) => s ?? []));
  };
  useEffect(load, [open]); // eslint-disable-line react-hooks/exhaustive-deps
  useInterval(load, open ? 3000 : 20000);

  useEffect(() => {
    if (!open) return;
    const onDown = (e: MouseEvent) => {
      if (wrap.current && !wrap.current.contains(e.target as Node)) setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && setOpen(false);
    document.addEventListener('mousedown', onDown);
    window.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onDown);
      window.removeEventListener('keydown', onKey);
    };
  }, [open]);

  const running = tasks?.filter((t) => t.status === 'running' || t.status === 'queued' || t.status === 'pending') ?? [];
  const playing = sessions?.filter((s) => s.active !== false) ?? [];

  return (
    <div className="activity" ref={wrap}>
      <button
        className={`topbar__icon ${open ? 'is-open' : ''}`}
        onClick={() => setOpen((o) => !o)}
        aria-label="Aktivitet"
        title="Aktivitet"
        aria-expanded={open}
        aria-haspopup="dialog"
      >
        <Icon name="activity" size={21} />
        {running.length > 0 && <span className="topbar__dot" aria-label={`${running.length} oppgaver kjører`} />}
      </button>
      {open && (
        <div className="activity__popover glass" role="dialog" aria-label="Aktivitet">
          <div className="activity__head">Spilles nå</div>
          {!sessions && <div className="activity__empty"><Spinner size={18} /></div>}
          {sessions && playing.length === 0 && <div className="activity__empty">Ingen avspillinger akkurat nå.</div>}
          {playing.map((s) => (
            <Link key={s.id} to={`/item/${encodeURIComponent(s.itemId)}`} className="activity__row" onClick={() => setOpen(false)}>
              <Icon name="play" size={14} />
              <div className="activity__main">
                <div className="activity__title">{s.title ?? 'Ukjent'}</div>
                <div className="activity__sub">
                  {[s.user, s.device, s.method === 'direct' ? 'Direkte' : s.method === 'remux' ? 'Remux' : 'Omkoding'].filter(Boolean).join(' · ')}
                </div>
              </div>
            </Link>
          ))}
          <div className="activity__head">Oppgaver</div>
          {!tasks && <div className="activity__empty"><Spinner size={18} /></div>}
          {tasks && tasks.length === 0 && <div className="activity__empty">Ingen oppgaver.</div>}
          {tasks?.slice(0, 6).map((t) => (
            <div key={t.id} className="activity__row">
              <Icon name={t.status === 'running' ? 'refresh' : t.status === 'failed' ? 'info' : 'check'} size={14} />
              <div className="activity__main">
                <div className="activity__title">{t.title}</div>
                <div className="activity__sub">
                  {TASK_STATUS[t.status] ?? t.status}
                  {t.status === 'running' ? ` · ${Math.round(t.progress * 100)} %` : ''}
                </div>
                {t.status === 'running' && <ProgressBar value={t.progress} className="activity__progress" />}
              </div>
            </div>
          ))}
          <Link to="/settings?tab=tasks" className="activity__more" onClick={() => setOpen(false)}>
            Vis alle oppgaver
          </Link>
        </div>
      )}
    </div>
  );
}

/* ───────────────────────────── Sidebar */

function Sidebar() {
  const { user } = useAuth();
  const { libraries, activeDownloads } = useShellData();
  const loc = useLocation();
  const tab = new URLSearchParams(loc.search).get('tab');
  const [libsOpen, setLibsOpen] = useState(() => readLocal('skjold.sidebarLibraries', true));

  const genreTarget = useMemo(() => {
    const first = libraries?.find((l) => l.type === 'movies') ?? libraries?.[0];
    return first ? libraryHref(first, 'categories') : '/movies?tab=categories';
  }, [libraries]);

  const isSettings = loc.pathname === '/settings';
  const adminActive = isSettings && !!tab && ADMIN_TABS.includes(tab);

  return (
    <aside className="sidebar" aria-label="Sidemeny">
      <nav className="sidebar__nav" aria-label="Hovedmeny">
        <SideLink to="/" icon="home" label="Hjem" active={loc.pathname === '/'} />

        <div className="sidebar__section">
          <button
            className="sidebar__label sidebar__label--toggle"
            aria-expanded={libsOpen}
            onClick={() =>
              setLibsOpen((o) => {
                writeLocal('skjold.sidebarLibraries', !o);
                return !o;
              })
            }
          >
            <Icon name="chevronDown" size={12} strokeWidth={2.6} className="sidebar__chev" />
            <span>Biblioteker</span>
          </button>
          {libsOpen &&
            (libraries ?? []).map((lib: Library) => (
              <SideLink
                key={lib.id}
                to={libraryHref(lib)}
                icon={lib.type === 'movies' ? 'film' : 'tv'}
                label={lib.name}
                active={loc.pathname === `/library/${lib.id}` && tab !== 'categories'}
              />
            ))}
          {libsOpen && libraries && libraries.length === 0 && (
            <SideLink to={user?.isAdmin ? '/settings?tab=libraries' : '/movies'} icon="plus" label={user?.isAdmin ? 'Legg til bibliotek' : 'Filmer'} active={false} muted />
          )}
        </div>

        <div className="sidebar__section">
          <div className="sidebar__label">
            <span>Oppdag</span>
          </div>
          <SideLink to="/discover" icon="sparkles" label="For deg" active={loc.pathname === '/discover'} />
          <SideLink to={genreTarget} icon="tag" label="Sjangre" active={tab === 'categories' && (loc.pathname.startsWith('/library/') || loc.pathname === '/movies' || loc.pathname === '/shows')} />
        </div>

        <div className="sidebar__section">
          <div className="sidebar__label">
            <span>Mitt</span>
          </div>
          <SideLink to="/favorites" icon="heart" label="Favoritter" active={loc.pathname === '/favorites'} />
          <SideLink
            to="/downloads"
            icon="download"
            label="Nedlastinger"
            active={loc.pathname === '/downloads'}
            badge={activeDownloads > 0 ? activeDownloads : undefined}
          />
        </div>
      </nav>

      <div className="sidebar__bottom">
        {user?.isAdmin && <SideLink to="/settings?tab=libraries" icon="shield" label="Administrasjon" active={adminActive} />}
        <SideLink
          to="/settings?tab=account"
          label={user?.username ?? ''}
          active={isSettings && !adminActive}
          leading={<span className="avatar-circle avatar-circle--sm">{(user?.username ?? '?').slice(0, 1).toUpperCase()}</span>}
        />
      </div>
    </aside>
  );
}

function SideLink({
  to,
  icon,
  label,
  active,
  badge,
  leading,
  muted,
}: {
  to: string;
  icon?: IconName;
  label: string;
  active: boolean;
  badge?: number;
  leading?: ReactNode;
  muted?: boolean;
}) {
  return (
    <Link
      to={to}
      className={`sidebar__link ${active ? 'is-active' : ''} ${muted ? 'is-muted' : ''}`}
      aria-current={active ? 'page' : undefined}
      title={label}
      data-nav
    >
      {leading ?? (icon && <Icon name={icon} size={21} className="sidebar__icon" />)}
      <span className="sidebar__text">{label}</span>
      {badge != null && (
        <span className="sidebar__badge" aria-label={`${badge} aktive`}>
          {badge}
        </span>
      )}
    </Link>
  );
}
