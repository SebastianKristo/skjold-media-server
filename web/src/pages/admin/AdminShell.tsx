// /admin – Silo-style admin shell: sidebar with ⌘K search, grouped navigation, build card and «Tilbake til appen».
import { useEffect, useMemo, useRef, useState, type ComponentType } from 'react';
import { Link, Navigate, useLocation, useNavigate } from 'react-router-dom';
import { useAuth } from '../../auth/AuthContext';
import { admin } from '../../api/admin';
import { AdvancedProvider, AIcon, SkjoldMark } from './ui';
import { NAV, pageFor, searchNav, type NavGroup } from './nav';
import { ActivityPage, AlertsPage, DashboardPage, LogsPage, TasksPage } from './MonitorPages';
import { CollectionsPage, HistoryPage, LibrariesPage, MarkersPage, PreparedDownloadsPage, SubtitleFilesPage } from './LibraryPages';
import { DownloadSettingsPage, HomeSectionsPage, LibrarySettingsPage, NetworkPage, PlaybackSettingsPage, ScheduledTasksPage, ServerGeneralPage } from './SettingsPages';
import { CloudPage, DevicesAdminPage, EnginePage, LoginSecurityPage, PluginsPage, ProvidersPage, UsersPage } from './IntegrationPages';
import { DownloadersPage, RequestsPage } from './ArrPages';
import '../../styles/admin.css';

const PAGES: Record<string, ComponentType> = {
  dashbord: DashboardPage,
  aktivitet: ActivityPage,
  'logger/serverlogg': LogsPage,
  'logger/varsler': AlertsPage,
  'logger/oppgaver': TasksPage,
  'biblioteker/biblioteker': LibrariesPage,
  'biblioteker/samlinger': CollectionsPage,
  'biblioteker/hjem-seksjoner': HomeSectionsPage,
  'biblioteker/undertekstfiler': SubtitleFilesPage,
  'biblioteker/innstillinger': LibrarySettingsPage,
  brukere: UsersPage,
  foresporsler: RequestsPage,
  'avspilling/historikk': HistoryPage,
  'avspilling/hopp-over-markorer': MarkersPage,
  'avspilling/innstillinger': PlaybackSettingsPage,
  'nedlastinger/forberedte-filer': PreparedDownloadsPage,
  'nedlastinger/innstillinger': DownloadSettingsPage,
  'server/generelt': ServerGeneralPage,
  'server/nettverk': NetworkPage,
  'server/planlagte-oppgaver': ScheduledTasksPage,
  'server/skjold-cloud': CloudPage,
  'sikkerhet/innlogging': LoginSecurityPage,
  'sikkerhet/enheter': DevicesAdminPage,
  'integrasjoner/plugins': PluginsPage,
  'integrasjoner/leverandorer': ProvidersPage,
  'integrasjoner/motor': EnginePage,
  'integrasjoner/nedlastere': DownloadersPage,
};

const IS_MAC = typeof navigator !== 'undefined' && /mac|iphone|ipad/i.test(navigator.platform || navigator.userAgent);

export function AdminShell() {
  const { user } = useAuth();
  const loc = useLocation();
  const path = loc.pathname.replace(/^\/admin\/?/, '').replace(/\/$/, '');
  const [adv, setAdv] = useState<Record<string, boolean>>({});

  if (!user?.isAdmin) return <Navigate to="/settings" replace />;
  const isMobile = typeof window !== 'undefined' && window.matchMedia('(max-width: 900px)').matches;
  if (!path && !isMobile) return <Navigate to="/admin/dashbord" replace />;
  const Page = PAGES[path];

  return (
    <div className={`adm ${path ? 'has-page' : ''}`}>
      <Sidebar path={path} />
      <main className="adm-main" id="main">
        <div className="adm-mobilebar">
          <Link to="/admin">
            <AIcon name="chevronLeft" size={18} /> Administrer
          </Link>
        </div>
        <div className="adm-main__inner">
          {Page ? (
            <AdvancedProvider open={!!adv[path]} toggle={() => setAdv((a) => ({ ...a, [path]: !a[path] }))}>
              <Page key={path} />
            </AdvancedProvider>
          ) : (
            <div className="a-empty">
              <b>Siden finnes ikke</b>
              <Link className="a-link" to="/admin/dashbord">
                Til dashbordet
              </Link>
            </div>
          )}
        </div>
      </main>
    </div>
  );
}

function Sidebar({ path }: { path: string }) {
  const navigate = useNavigate();
  const { system } = useAuth();
  const [q, setQ] = useState('');
  const input = useRef<HTMLInputElement>(null);
  const hits = useMemo(() => searchNav(q), [q]);
  const [build, setBuild] = useState<{ version: string; sha: string | null } | null>(null);
  const activeGroup = pageFor(path)?.group.id;
  const [open, setOpen] = useState<Record<string, boolean>>(() => (activeGroup ? { [activeGroup]: true } : {}));

  useEffect(() => {
    if (activeGroup) setOpen((o) => ({ ...o, [activeGroup]: true }));
  }, [activeGroup]);
  useEffect(() => {
    admin.system().then((s) => setBuild({ version: s.version, sha: s.sha }), () => setBuild({ version: system?.version ?? '', sha: null }));
  }, [system?.version]);
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        input.current?.focus();
        input.current?.select();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  const go = (p: string, find?: string | null) => {
    setQ('');
    navigate(`/admin/${p}${find ? `?finn=${encodeURIComponent(find)}` : ''}`);
  };

  return (
    <aside className="adm-side" aria-label="Administrasjon">
      <Link to="/admin/dashbord" className="adm-brand">
        <SkjoldMark size={24} />
        <span className="adm-brand__word">SKJOLD</span>
        <span className="adm-brand__sub">Admin</span>
      </Link>
      <div className="adm-search" role="search">
        <AIcon name="search" size={15} />
        <input
          ref={input}
          type="search"
          placeholder="Søk i innstillinger"
          aria-label="Søk i innstillinger og sider"
          value={q}
          onChange={(e) => setQ(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === 'Enter' && hits[0]) go(hits[0].page.path, hits[0].match);
            if (e.key === 'Escape') setQ('');
          }}
        />
        <kbd aria-hidden>{IS_MAC ? '⌘K' : 'Ctrl K'}</kbd>
      </div>
      {q ? (
        <div className="adm-results">
          {hits.length === 0 && <div className="adm-results__hint" style={{ padding: '8px 10px' }}>Ingen treff</div>}
          {hits.map((h) => (
            <div key={h.page.path + (h.match ?? '')}>
              <button className="adm-link" onClick={() => go(h.page.path, h.match)}>
                <AIcon name={h.page.group.icon} />
                <span>
                  {h.page.group.children ? `${h.page.group.label} › ` : ''}
                  {h.page.label}
                </span>
              </button>
              {h.match && <div className="adm-results__hint">{h.match}</div>}
            </div>
          ))}
        </div>
      ) : (
        NAV.map((s) => (
          <nav key={s.label} aria-label={s.label}>
            <div className="adm-label">{s.label}</div>
            {s.groups.map((g) => (
              <Group key={g.id} g={g} path={path} open={!!open[g.id]} onToggle={() => setOpen((o) => ({ ...o, [g.id]: !o[g.id] }))} />
            ))}
          </nav>
        ))
      )}
      <div className="adm-side__bottom">
        <div className="adm-build">
          <div className="adm-build__label">BUILD</div>
          <div className="adm-build__value">
            {build ? `${build.version}${build.sha ? ` · ${build.sha}` : ''}` : '…'}
          </div>
        </div>
        <Link to="/" className="adm-back">
          ← Tilbake til appen
        </Link>
      </div>
    </aside>
  );
}

function Group({ g, path, open, onToggle }: { g: NavGroup; path: string; open: boolean; onToggle: () => void }) {
  if (!g.children) {
    return (
      <Link to={`/admin/${g.path}`} className={`adm-link ${path === g.path ? 'is-active' : ''}`} aria-current={path === g.path ? 'page' : undefined}>
        <AIcon name={g.icon} />
        {g.label}
      </Link>
    );
  }
  const inside = g.children.some((c) => c.path === path);
  return (
    <div>
      <button className={`adm-link ${open || inside ? 'is-open' : ''}`} onClick={onToggle} aria-expanded={open}>
        <AIcon name={g.icon} />
        {g.label}
        <AIcon name="chevron" size={14} className="adm-link__chev" />
      </button>
      {open && (
        <div className="adm-children">
          {g.children.map((c) => (
            <Link key={c.path} to={`/admin/${c.path}`} className={`adm-link ${path === c.path ? 'is-active' : ''}`} aria-current={path === c.path ? 'page' : undefined}>
              {c.label}
            </Link>
          ))}
        </div>
      )}
    </div>
  );
}
