// /settings – one settings area laid out like Plex Web: a narrow sidebar with plain text groups
// («<brukernavn>», «Skjold Web», «<servernavn> ▾», «Status») and one page at a time on the right.
// On phones the sidebar is a list that pushes into the pages.
import { useEffect, useMemo, useRef, useState, type ComponentType } from 'react';
import { Link, Navigate, useLocation, useNavigate } from 'react-router-dom';
import { useAuth } from '../../auth/AuthContext';
import { UserAvatar } from '../../components/UserAvatar';
import { useMediaQuery } from '../../utils/hooks';
import { readLocal, writeLocal } from '../../utils/storage';
import { joinTarget, LEGACY_SETTINGS, LEGACY_TABS, PAGES, pageFor, searchPages, type GroupId, type SettingsPageDef } from './nav';
import { AdvancedProvider, AIcon, Dot, useAdminSystem } from './ui';
import { AccountPage, DevicesPage, LoginSecurityPage, ProfilesPage } from './AccountPages';
import { WebGeneralPage, WebPlaybackPage, WebSubtitlesPage } from './WebPages';
import { AdvancedPage, RemoteAccessPage, ScheduledTasksPage, ServerGeneralPage, TranscodingPage } from './ServerPages';
import { LibrariesPage } from './LibrariesPage';
import { UsersPage } from './UsersPage';
import { MetadataPage } from './MetadataPage';
import { DownloadersPage } from './DownloadersPage';
import { ActivityPage, DashboardPage, HistoryPage, LogsPage, RequestsPage } from './StatusPages';
import '../../styles/settings.css';

const COMPONENTS: Record<string, ComponentType> = {
  konto: AccountPage,
  innlogging: LoginSecurityPage,
  enheter: DevicesPage,
  profiler: ProfilesPage,
  'web/generelt': WebGeneralPage,
  'web/avspilling': WebPlaybackPage,
  'web/undertekster': WebSubtitlesPage,
  'server/generelt': ServerGeneralPage,
  'server/biblioteker': LibrariesPage,
  'server/fjerntilgang': RemoteAccessPage,
  'server/brukere': UsersPage,
  'server/transkoding': TranscodingPage,
  'server/nedlastere': DownloadersPage,
  'server/metadata': MetadataPage,
  'server/oppgaver': ScheduledTasksPage,
  'server/avansert': AdvancedPage,
  'status/dashbord': DashboardPage,
  'status/aktivitet': ActivityPage,
  'status/historikk': HistoryPage,
  'status/foresporsler': RequestsPage,
  'status/logger': LogsPage,
};

export function SettingsPage() {
  const { user } = useAuth();
  const loc = useLocation();
  const mobile = useMediaQuery('(max-width: 900px)');
  const [adv, setAdv] = useState<Record<string, boolean>>({});
  const path = loc.pathname.replace(/^\/settings\/?/, '').replace(/\/$/, '');
  const page = pageFor(path);

  if (!user) return null;
  // Old links: ?tab=…, the previous /settings/<a>/<b> paths
  const tab = new URLSearchParams(loc.search).get('tab');
  if (tab) return <Navigate to={joinTarget(LEGACY_TABS[tab] ?? 'konto', loc.search, loc.hash)} replace />;
  if (path && !page) return <Navigate to={LEGACY_SETTINGS[path] ? joinTarget(LEGACY_SETTINGS[path]!, loc.search, loc.hash) : '/settings'} replace />;
  if (page?.admin && !user.isAdmin) return <Navigate to="/settings/konto" replace />;
  if (!page && !mobile) return <Navigate to="/settings/konto" replace />;

  const Body = page ? COMPONENTS[page.path] : undefined;
  return (
    <div className={`set ${page ? 'has-page' : ''}`}>
      <Sidebar current={page} />
      <main className="set-main">
        {page && (
          <Link to="/settings" className="set-back">
            <AIcon name="chevronLeft" size={16} /> Innstillinger
          </Link>
        )}
        {page && Body && (
          <AdvancedProvider open={!!adv[page.path]} toggle={() => setAdv((a) => ({ ...a, [page.path]: !a[page.path] }))}>
            <Body key={page.path} />
          </AdvancedProvider>
        )}
      </main>
    </div>
  );
}

function Sidebar({ current }: { current: SettingsPageDef | undefined }) {
  const { user, system } = useAuth();
  const navigate = useNavigate();
  const [q, setQ] = useState('');
  const input = useRef<HTMLInputElement>(null);
  const hits = useMemo(() => searchPages(q, !!user?.isAdmin), [q, user?.isAdmin]);
  const [serverOpen, setServerOpen] = useState(() => readLocal('skjold.settings.serverOpen', true));
  const sys = useAdminSystem(!!user?.isAdmin);
  const engineBad = sys?.engine.mode === 'jellyfin' && !sys.engine.ready;

  useEffect(() => {
    if (current?.group === 'server' && !serverOpen) setServerOpen(true);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [current?.group]);

  const go = (p: SettingsPageDef, find?: string | null) => {
    setQ('');
    navigate(`/settings/${p.path}${find ? `?finn=${encodeURIComponent(find)}` : ''}`);
  };
  const items = (g: GroupId) => PAGES.filter((p) => p.group === g).map((p) => <SideLink key={p.path} p={p} active={current?.path === p.path} />);

  return (
    <nav className="set-side" aria-label="Innstillinger">
      <div className="set-search" role="search">
        <AIcon name="search" size={15} />
        <input
          ref={input}
          type="search"
          placeholder="Søk i innstillinger"
          aria-label="Søk i innstillinger"
          value={q}
          onChange={(e) => setQ(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === 'Enter' && hits[0]) go(hits[0].page, hits[0].match);
            if (e.key === 'Escape') setQ('');
          }}
        />
      </div>
      {q ? (
        <div className="set-results">
          {hits.length === 0 && <div className="set-results__none">Ingen treff</div>}
          {hits.map((h) => (
            <button key={h.page.path + (h.match ?? '')} className="set-link" onClick={() => go(h.page, h.match)}>
              <span>
                {h.page.label}
                <small>{h.match ?? GROUP_LABEL[h.page.group]}</small>
              </span>
            </button>
          ))}
        </div>
      ) : (
        <>
          <div className="set-group">
            <div className="set-group__head set-group__head--user">
              <UserAvatar user={user} small />
              <span>{user?.displayName || user?.username}</span>
            </div>
            {items('user')}
          </div>
          <div className="set-group">
            <div className="set-group__head">Skjold Web</div>
            {items('web')}
          </div>
          {user?.isAdmin && (
            <>
              <div className="set-group">
                <button
                  type="button"
                  className="set-group__head set-group__head--btn"
                  aria-expanded={serverOpen}
                  onClick={() =>
                    setServerOpen((o) => {
                      writeLocal('skjold.settings.serverOpen', !o);
                      return !o;
                    })
                  }
                >
                  <Dot tone={sys ? (engineBad ? 'red' : 'green') : undefined} />
                  <span>{system?.name ?? 'Server'}</span>
                  <AIcon name="chevronDown" size={14} className="set-group__chev" />
                </button>
                {serverOpen && items('server')}
              </div>
              <div className="set-group">
                <div className="set-group__head">Status</div>
                {items('status')}
              </div>
            </>
          )}
        </>
      )}
    </nav>
  );
}

const GROUP_LABEL: Record<GroupId, string> = { user: 'Konto', web: 'Skjold Web', server: 'Server', status: 'Status' };

function SideLink({ p, active }: { p: SettingsPageDef; active: boolean }) {
  return (
    <Link to={`/settings/${p.path}`} className={`set-link ${active ? 'is-active' : ''}`} aria-current={active ? 'page' : undefined} data-nav>
      <span>{p.label}</span>
      <AIcon name="chevron" size={14} className="set-link__chev" />
    </Link>
  );
}
