// App shell, laid out like Plex Web: full-width top bar (menu, logo, back, wide search capsule, tools, avatar)
// over a near-black canvas, a rounded sidebar panel on the left and the content column on the right.
// ≥1100 px: full sidebar (hamburger → icon rail) · 861–1099: icon rail (hamburger → overlay) · ≤860: drawer.
// The «minimer» button hides the sidebar entirely (compact layout).
import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Link, Outlet, useLocation, useNavigate, useNavigationType } from 'react-router-dom';
import { api } from '../api/endpoints';
import type { Library, PlaybackSession, Task } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { airplaySupported, chromecastSupported, endCastSession, loadCast, requestCastSession, useCast } from '../player/cast';
import { useInterval, useMediaQuery } from '../utils/hooks';
import { readLocal, writeLocal } from '../utils/storage';
import { ADMIN_HREF } from './adminLink';
import { SETTINGS_HREF } from '../pages/settings/nav';
import { ProgressBar, Spinner } from './Feedback';
import { Icon, Wordmark, type IconName } from './Icon';
import { Menu } from './Menu';
import { PlayProvider } from './PlayContext';
import { SelectionProvider } from './Selection';
import { libraryHref, ShellDataProvider, useShellData } from './ShellData';
import { UserAvatar } from './UserAvatar';
import { useProfiles } from './ProfilePicker';

const IS_MAC = typeof navigator !== 'undefined' && /mac|iphone|ipad/i.test(navigator.platform || navigator.userAgent);
const LAST_SEEN_KEY = 'skjold.newItemsSeenAt';

export function AppShell() {
  return (
    <ShellDataProvider>
      <PlayProvider>
        <SelectionProvider>
          <Shell />
        </SelectionProvider>
      </PlayProvider>
    </ShellDataProvider>
  );
}

function Shell() {
  const loc = useLocation();
  const [collapsed, setCollapsed] = useState(() => readLocal('skjold.sidebarCollapsed', false));
  const [minimized, setMinimized] = useState(() => readLocal('skjold.compactLayout', false));
  const [drawer, setDrawer] = useState(false);
  const wide = useMediaQuery('(min-width: 1100px)');
  // In /settings the settings sidebar replaces the main one (like Plex); the hamburger opens it as a drawer.
  const inSettings = loc.pathname.startsWith('/settings');

  useEffect(() => {
    window.scrollTo(0, 0);
    setDrawer(false);
  }, [loc.pathname]);

  useEffect(() => {
    if (!drawer) return;
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && setDrawer(false);
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [drawer]);

  const toggleSidebar = () => {
    if (inSettings) {
      setDrawer((p) => !p);
      return;
    }
    if (!wide || minimized) {
      if (minimized && wide) {
        setMinimized(false);
        writeLocal('skjold.compactLayout', false);
        return;
      }
      setDrawer((p) => !p);
      return;
    }
    setCollapsed((c) => {
      writeLocal('skjold.sidebarCollapsed', !c);
      return !c;
    });
  };
  const toggleMinimized = () =>
    setMinimized((m) => {
      writeLocal('skjold.compactLayout', !m);
      return !m;
    });

  const cls = ['shell', collapsed && 'shell--collapsed', minimized && 'shell--minimized', inSettings && 'shell--settings', drawer && 'shell--drawer'].filter(Boolean).join(' ');

  return (
    <div className={cls}>
      <a href="#main" className="skip-link">
        Hopp til innhold
      </a>
      <TopBar onToggleSidebar={toggleSidebar} sidebarOpen={drawer || (wide && !collapsed && !minimized && !inSettings)} minimized={minimized} onToggleMinimized={toggleMinimized} />
      <Sidebar />
      {drawer && <div className="sidebar-scrim" onClick={() => setDrawer(false)} aria-hidden />}
      <main id="main" className="main">
        <Outlet />
      </main>
    </div>
  );
}

/* ───────────────────────────── Top bar */

function TopBar({
  onToggleSidebar,
  sidebarOpen,
  minimized,
  onToggleMinimized,
}: {
  onToggleSidebar: () => void;
  sidebarOpen: boolean;
  minimized: boolean;
  onToggleMinimized: () => void;
}) {
  const { user, logout } = useAuth();
  const { device, openPicker } = useProfiles();
  const navigate = useNavigate();
  const loc = useLocation();
  const navType = useNavigationType();
  const [canBack, setCanBack] = useState(false);
  const [searchOpen, setSearchOpen] = useState(false);

  useEffect(() => {
    const idx = (window.history.state as { idx?: number } | null)?.idx ?? 0;
    setCanBack(idx > 0);
  }, [loc.key, navType]);
  useEffect(() => setSearchOpen(false), [loc.pathname]);

  const newCount = useNewItemsCount();

  return (
    <header className={`topbar ${searchOpen ? 'topbar--search-open' : ''}`}>
      <div className="topbar__inner">
        <div className="topbar__left">
          <button className="topbar__icon topbar__hamburger" onClick={onToggleSidebar} aria-label={sidebarOpen ? 'Skjul sidemeny' : 'Vis sidemeny'} title="Sidemeny" aria-expanded={sidebarOpen}>
            <Icon name="menu" size={24} />
          </button>
          <Link to="/" className="topbar__brand" aria-label="Skjold Media – hjem">
            <Wordmark size={20} />
          </Link>
          <button className="topbar__icon topbar__back" onClick={() => (canBack ? navigate(-1) : navigate('/'))} disabled={!canBack && loc.pathname === '/'} aria-label="Tilbake" title="Tilbake">
            <Icon name="arrowLeft" size={22} />
          </button>
        </div>
        <TopSearch open={searchOpen} onClose={() => setSearchOpen(false)} />
        <div className="topbar__right">
          <button className="topbar__icon topbar__search-toggle" onClick={() => setSearchOpen(true)} aria-label="Søk" title="Søk">
            <Icon name="search" size={22} />
          </button>
          <button
            className={`topbar__icon topbar__minimize ${minimized ? 'is-on' : ''}`}
            onClick={onToggleMinimized}
            aria-pressed={minimized}
            aria-label={minimized ? 'Vis sidemeny igjen' : 'Kompakt visning'}
            title={minimized ? 'Vis sidemeny igjen' : 'Kompakt visning'}
          >
            <Icon name={minimized ? 'maximize' : 'minimize'} size={21} />
          </button>
          <span className="topbar__divider" aria-hidden />
          {user?.isAdmin && <ActivityButton />}
          {user?.isAdmin && (
            <Link to={ADMIN_HREF} className="topbar__icon topbar__wrench" aria-label="Administrer server" title="Administrer server">
              <Icon name="wrench" size={21} />
            </Link>
          )}
          <CastButton />
          <Menu
            label={`Konto: ${user?.displayName || user?.username || ''}`}
            heading={newCount > 0 ? `${user?.displayName || user?.username} · ${newCount} nye titler` : user?.displayName || user?.username}
            buttonClassName="topbar__avatar-btn"
            dataNav={false}
            tooltip={false}
            trigger={
              <>
                <span className="topbar__avatar" onClick={() => markNewItemsSeen()}>
                  <UserAvatar user={user} bg="var(--topbar-bg, var(--bg, #0b0b0c))" />
                  {newCount > 0 && (
                    <span className="topbar__badge" aria-label={`${newCount} nye titler`}>
                      {newCount > 99 ? '99+' : newCount}
                    </span>
                  )}
                </span>
                <Icon name="chevronDown" size={14} className="topbar__avatar-chev" />
              </>
            }
            items={[
              ...(device?.householdDevice ? [{ label: 'Bytt profil', icon: 'users' as const, onSelect: () => openPicker() }] : []),
              { label: 'Innstillinger', icon: 'settings', onSelect: () => navigate(SETTINGS_HREF.account) },
              ...(user?.isAdmin ? [{ label: 'Administrer server', icon: 'shield' as const, onSelect: () => navigate(SETTINGS_HREF.dashboard) }] : []),
              { label: 'Koble til en enhet', icon: 'link', onSelect: () => navigate('/link') },
              'separator',
              { label: 'Logg ut', icon: 'logout', danger: true, onSelect: () => void logout() },
            ]}
          />
        </div>
      </div>
    </header>
  );
}

/** Titles added since the account menu was last opened (badge on the avatar). */
let seenListeners: (() => void)[] = [];
function markNewItemsSeen() {
  writeLocal(LAST_SEEN_KEY, new Date().toISOString());
  seenListeners.forEach((fn) => fn());
}
function useNewItemsCount(): number {
  const [count, setCount] = useState(0);
  const load = () => {
    const since = readLocal<string | null>(LAST_SEEN_KEY, null);
    if (!since) {
      // First visit: start counting from now.
      writeLocal(LAST_SEEN_KEY, new Date().toISOString());
      setCount(0);
      return;
    }
    api
      .items({ type: ['movie', 'show'], sort: 'added', order: 'desc', limit: 100 })
      .then((r) => setCount(r.items.filter((i) => i.addedAt && i.addedAt > since).length))
      .catch(() => setCount(0));
  };
  useEffect(() => {
    load();
    const fn = () => setCount(0);
    seenListeners.push(fn);
    return () => {
      seenListeners = seenListeners.filter((f) => f !== fn);
    };
  }, []);
  useInterval(load, 5 * 60_000);
  return count;
}

function TopSearch({ open, onClose }: { open: boolean; onClose: () => void }) {
  const navigate = useNavigate();
  const loc = useLocation();
  const onSearch = loc.pathname === '/search';
  const urlQ = onSearch ? new URLSearchParams(loc.search).get('q') ?? '' : '';
  const [value, setValue] = useState(urlQ);
  const input = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (!onSearch) setValue('');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [onSearch]);
  useEffect(() => {
    if (onSearch && document.activeElement !== input.current) setValue(urlQ);
  }, [onSearch, urlQ]);
  useEffect(() => {
    if (open) input.current?.focus();
  }, [open]);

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
      className={`topsearch ${open ? 'is-open' : ''}`}
      role="search"
      onSubmit={(e) => {
        e.preventDefault();
        go(value);
      }}
    >
      <Icon name="search" size={20} className="topsearch__icon" />
      <input
        ref={input}
        type="search"
        className="topsearch__input"
        placeholder="Søk"
        aria-label="Søk i filmer, serier og personer"
        value={value}
        onChange={(e) => {
          setValue(e.target.value);
          go(e.target.value);
        }}
        onKeyDown={(e) => {
          if (e.key === 'Escape') {
            setValue('');
            input.current?.blur();
            onClose();
          }
        }}
        onBlur={() => !value && onClose()}
      />
      <kbd className="topsearch__kbd" aria-hidden>
        {IS_MAC ? '⌘K' : 'Ctrl K'}
      </kbd>
      <button type="button" className="topsearch__cancel" onClick={onClose} aria-label="Lukk søk">
        <Icon name="close" size={20} />
      </button>
    </form>
  );
}

/* ───────────────────────────── Popovers (activity, cast) */

function usePopover() {
  const [open, setOpen] = useState(false);
  const wrap = useRef<HTMLDivElement>(null);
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
  return { open, setOpen, wrap };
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
  const { open, setOpen, wrap } = usePopover();
  const [tasks, setTasks] = useState<Task[] | null>(null);
  const [sessions, setSessions] = useState<PlaybackSession[] | null>(null);

  const load = () => {
    api.tasks().then(setTasks).catch(() => setTasks((t) => t ?? []));
    api.sessions().then(setSessions).catch(() => setSessions((s) => s ?? []));
  };
  useEffect(load, [open]); // eslint-disable-line react-hooks/exhaustive-deps
  useInterval(load, open ? 3000 : 20000);

  const running = tasks?.filter((t) => t.status === 'running' || t.status === 'queued' || t.status === 'pending') ?? [];
  const playing = sessions?.filter((s) => s.active !== false) ?? [];
  const busy = running.length + playing.length;

  return (
    <div className="popover-wrap" ref={wrap}>
      <button
        className={`topbar__icon ${open ? 'is-open' : ''}`}
        onClick={() => setOpen((o) => !o)}
        aria-label="Aktivitet"
        title="Aktivitet"
        aria-expanded={open}
        aria-haspopup="dialog"
      >
        <Icon name="activity" size={22} />
        {busy > 0 && <span className="topbar__dot" aria-label={`${busy} aktive`} />}
      </button>
      {open && (
        <div className="popover activity" role="dialog" aria-label="Aktivitet">
          <div className="popover__head">Spilles nå</div>
          {!sessions && <div className="popover__empty"><Spinner size={18} /></div>}
          {sessions && playing.length === 0 && <div className="popover__empty">Ingen avspillinger akkurat nå.</div>}
          {playing.map((s) => (
            <Link key={s.id} to={`/item/${encodeURIComponent(s.itemId)}`} className="popover__row" onClick={() => setOpen(false)}>
              <Icon name="play" size={14} />
              <div className="popover__main">
                <div className="popover__title">{s.title ?? 'Ukjent'}</div>
                <div className="popover__sub">
                  {[s.user, s.device, s.method === 'direct' ? 'Direkte' : s.method === 'remux' ? 'Remux' : 'Omkoding'].filter(Boolean).join(' · ')}
                </div>
              </div>
            </Link>
          ))}
          <div className="popover__head">Oppgaver</div>
          {!tasks && <div className="popover__empty"><Spinner size={18} /></div>}
          {tasks && tasks.length === 0 && <div className="popover__empty">Ingen oppgaver.</div>}
          {tasks?.slice(0, 6).map((t) => (
            <div key={t.id} className="popover__row">
              <Icon name={t.status === 'running' ? 'refresh' : t.status === 'failed' ? 'info' : 'check'} size={14} />
              <div className="popover__main">
                <div className="popover__title">{t.title}</div>
                <div className="popover__sub">
                  {TASK_STATUS[t.status] ?? t.status}
                  {t.status === 'running' ? ` · ${Math.round(t.progress * 100)} %` : ''}
                </div>
                {t.status === 'running' && <ProgressBar value={t.progress} className="popover__progress" />}
              </div>
            </div>
          ))}
          <Link to={SETTINGS_HREF.tasks} className="popover__more" onClick={() => setOpen(false)}>
            Vis alle oppgaver
          </Link>
        </div>
      )}
    </div>
  );
}

/** «Spill av på»: Chromecast (Chrome/Edge, Cast SDK) and AirPlay (Safari). Hidden when neither is available. */
function CastButton() {
  const chromecast = useMemo(chromecastSupported, []);
  const airplay = useMemo(airplaySupported, []);
  const cast = useCast();
  const { open, setOpen, wrap } = usePopover();
  useEffect(() => {
    if (open && chromecast) void loadCast();
  }, [open, chromecast]);
  if (!chromecast && !airplay) return null;
  const connected = cast.state === 'connected';

  return (
    <div className="popover-wrap" ref={wrap}>
      <button
        className={`topbar__icon ${open ? 'is-open' : ''} ${connected ? 'is-casting' : ''}`}
        onClick={() => setOpen((o) => !o)}
        aria-label={connected ? `Spilles på ${cast.device ?? 'TV'}` : 'Spill av på'}
        title={connected ? `Spilles på ${cast.device ?? 'TV'}` : 'Spill av på'}
        aria-expanded={open}
        aria-haspopup="dialog"
      >
        <Icon name="cast" size={22} />
      </button>
      {open && (
        <div className="popover cast-pop" role="dialog" aria-label="Spill av på">
          <div className="popover__head">Spill av på</div>
          <div className={`popover__row ${!connected ? 'is-current' : ''}`}>
            <Icon name="tv" size={16} />
            <div className="popover__main">
              <div className="popover__title">Denne nettleseren</div>
            </div>
            {!connected && <Icon name="check" size={16} className="popover__check" />}
          </div>
          {chromecast && (
            <>
              {connected ? (
                <>
                  <div className="popover__row is-current">
                    <Icon name="cast" size={16} />
                    <div className="popover__main">
                      <div className="popover__title">{cast.device ?? 'Chromecast'}</div>
                      <div className="popover__sub">{cast.title ? `Spiller ${cast.title}` : 'Tilkoblet'}</div>
                    </div>
                    <Icon name="check" size={16} className="popover__check" />
                  </div>
                  <button className="popover__row popover__row--btn" onClick={() => (endCastSession(), setOpen(false))}>
                    <Icon name="close" size={16} />
                    <div className="popover__main">
                      <div className="popover__title">Koble fra</div>
                    </div>
                  </button>
                </>
              ) : (
                <button className="popover__row popover__row--btn" onClick={() => (void requestCastSession(), setOpen(false))} disabled={cast.state === 'loading'}>
                  <Icon name="cast" size={16} />
                  <div className="popover__main">
                    <div className="popover__title">Chromecast</div>
                    <div className="popover__sub">{cast.state === 'loading' ? 'Ser etter enheter …' : cast.state === 'connecting' ? 'Kobler til …' : 'Velg en enhet i nærheten'}</div>
                  </div>
                </button>
              )}
            </>
          )}
          {airplay && (
            <div className="popover__row">
              <Icon name="airplay" size={16} />
              <div className="popover__main">
                <div className="popover__title">AirPlay</div>
                <div className="popover__sub">Start avspilling og trykk AirPlay i spilleren</div>
              </div>
            </div>
          )}
        </div>
      )}
    </div>
  );
}

/* ───────────────────────────── Sidebar */

const LIB_ICON: Record<string, IconName> = { movies: 'film', shows: 'tv', music: 'music' };

function Sidebar() {
  const { libraries, activeDownloads } = useShellData();
  const { user, system } = useAuth();
  const loc = useLocation();
  // Sonarr/Radarr (docs/ARR.md): «Søk og last ned» only when set up – admins also see it (with a setup hint) before that
  const arrOn = !!(system?.arr?.sonarr || system?.arr?.radarr);
  const showArrSearch = !user?.isKid && (arrOn || !!user?.isAdmin);
  const tab = new URLSearchParams(loc.search).get('tab');
  const moreRoutes = ['/search', '/favorites', '/discover'];
  const onMore = moreRoutes.includes(loc.pathname) || loc.pathname.startsWith('/settings') || tab === 'categories';
  const [moreOpen, setMoreOpen] = useState(() => readLocal('skjold.sidebarMore', false) || onMore);
  useEffect(() => {
    if (onMore) setMoreOpen(true);
  }, [onMore]);

  const genreTarget = useMemo(() => {
    const first = libraries?.find((l) => l.type === 'movies') ?? libraries?.[0];
    return first ? libraryHref(first, 'categories') : '/movies?tab=categories';
  }, [libraries]);

  return (
    <aside className="sidebar" aria-label="Sidemeny">
      <nav className="sidebar__nav" aria-label="Hovedmeny">
        <SideLink to="/" icon="home" label="Hjem" active={loc.pathname === '/'} />
        {(libraries ?? []).map((lib: Library) => (
          <SideLink
            key={lib.id}
            to={libraryHref(lib)}
            icon={LIB_ICON[lib.type] ?? 'library'}
            label={lib.name}
            active={loc.pathname === `/library/${encodeURIComponent(lib.id)}` || loc.pathname === `/library/${lib.id}`}
          />
        ))}
        {libraries && libraries.length === 0 && (
          <>
            <SideLink to="/movies" icon="film" label="Filmer" active={loc.pathname === '/movies'} />
            <SideLink to="/shows" icon="tv" label="Serier" active={loc.pathname === '/shows'} />
          </>
        )}
        <SideLink to="/downloads" icon="download" label="Nedlastinger" active={loc.pathname === '/downloads'} badge={activeDownloads > 0 ? activeDownloads : undefined} />
        <SideLink to="/calendar" icon="calendar" label="Kalender" active={loc.pathname === '/calendar'} />
        {showArrSearch && <SideLink to="/request" icon="downloadCloud" label="Søk og last ned" active={loc.pathname === '/request'} />}
        <button
          className={`sidebar__link sidebar__more ${moreOpen ? 'is-open' : ''}`}
          aria-expanded={moreOpen}
          onClick={() =>
            setMoreOpen((o) => {
              writeLocal('skjold.sidebarMore', !o);
              return !o;
            })
          }
          title="Mer"
          data-nav
        >
          <Icon name="dots" size={24} className="sidebar__icon" />
          <span className="sidebar__text">Mer</span>
          <Icon name="chevronRight" size={18} className="sidebar__chev" />
        </button>
        {moreOpen && (
          <div className="sidebar__sub">
            <SideLink to="/search" icon="search" label="Søk" active={loc.pathname === '/search'} />
            <SideLink to={genreTarget} icon="tag" label="Sjangre" active={false} />
            <SideLink to="/favorites" icon="bookmark" label="Favoritter" active={loc.pathname === '/favorites'} />
            <SideLink to="/discover" icon="sparkles" label="For deg" active={loc.pathname === '/discover'} />
            <SideLink to="/settings" icon="settings" label="Innstillinger" active={loc.pathname.startsWith('/settings')} />
          </div>
        )}
      </nav>
    </aside>
  );
}

function SideLink({ to, icon, label, active, badge, leading }: { to: string; icon?: IconName; label: string; active: boolean; badge?: number; leading?: ReactNode }) {
  return (
    <Link to={to} className={`sidebar__link ${active ? 'is-active' : ''}`} aria-current={active ? 'page' : undefined} title={label} data-nav>
      {leading ?? (icon && <Icon name={icon} size={24} className="sidebar__icon" />)}
      <span className="sidebar__text">{label}</span>
      {badge != null && (
        <span className="sidebar__badge" aria-label={`${badge} aktive`}>
          {badge}
        </span>
      )}
    </Link>
  );
}
