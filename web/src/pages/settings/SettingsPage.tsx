import { useSearchParams } from 'react-router-dom';
import { useAuth } from '../../auth/AuthContext';
import { Icon, type IconName } from '../../components/Icon';
import { useDocumentTitle } from '../../utils/hooks';
import { AccountSettings } from './AccountSettings';
import { EngineSettings } from './EngineSettings';
import { LibrariesSettings } from './LibrariesSettings';
import { PlaybackSettings } from './PlaybackSettings';
import { PluginsSettings } from './PluginsSettings';
import { ServerSettingsPanel } from './ServerSettingsPanel';
import { TasksPanel } from './TasksPanel';
import { UsersSettings } from './UsersSettings';

type Tab = 'playback' | 'account' | 'libraries' | 'users' | 'server' | 'engine' | 'plugins' | 'tasks';

const TABS: { id: Tab; label: string; icon: IconName; admin?: boolean }[] = [
  { id: 'playback', label: 'Avspilling', icon: 'play' },
  { id: 'account', label: 'Konto', icon: 'user' },
  { id: 'libraries', label: 'Biblioteker', icon: 'library', admin: true },
  { id: 'users', label: 'Brukere', icon: 'user', admin: true },
  { id: 'server', label: 'Server', icon: 'settings', admin: true },
  { id: 'engine', label: 'Motor', icon: 'activity', admin: true },
  { id: 'plugins', label: 'Plugins', icon: 'grid', admin: true },
  { id: 'tasks', label: 'Oppgaver', icon: 'clock', admin: true },
];

export function SettingsPage() {
  const { user } = useAuth();
  const [params, setParams] = useSearchParams();
  const tabs = TABS.filter((t) => !t.admin || user?.isAdmin);
  const tab = (tabs.find((t) => t.id === params.get('tab'))?.id ?? 'playback') as Tab;
  useDocumentTitle('Innstillinger');

  return (
    <div className="page page--padded-top settings">
      <h1 className="large-title">Innstillinger</h1>
      <div className="settings__layout">
        <nav className="settings__nav" aria-label="Innstillinger">
          {tabs.map((t, i) => (
            <div key={t.id}>
              {t.admin && !tabs[i - 1]?.admin && <div className="settings__nav-heading">Administrasjon</div>}
              <button
                className={`settings__tab ${tab === t.id ? 'is-active' : ''}`}
                aria-current={tab === t.id ? 'page' : undefined}
                onClick={() => setParams({ tab: t.id }, { replace: true })}
                data-nav
              >
                <Icon name={t.icon} size={18} />
                {t.label}
              </button>
            </div>
          ))}
        </nav>
        <div className="settings__panel">
          {tab === 'playback' && <PlaybackSettings />}
          {tab === 'account' && <AccountSettings />}
          {tab === 'libraries' && <LibrariesSettings />}
          {tab === 'users' && <UsersSettings />}
          {tab === 'server' && <ServerSettingsPanel />}
          {tab === 'engine' && <EngineSettings />}
          {tab === 'plugins' && <PluginsSettings />}
          {tab === 'tasks' && <TasksPanel />}
        </div>
      </div>
    </div>
  );
}
