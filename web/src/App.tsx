import { lazy, Suspense, useEffect } from 'react';
import { BrowserRouter, Link, Route, Routes, useLocation } from 'react-router-dom';
import { AuthProvider, useAuth } from './auth/AuthContext';
import { AppShell } from './components/AppShell';
import { EmptyState, PageLoader } from './components/Feedback';
import { ToastProvider } from './components/Toast';
import { AppAuthPage, AuthCallbackPage, LoginPage, SetupPage, UnreachablePage } from './pages/AuthPages';
import { LinkDevicePage } from './pages/LinkDevicePage';
import { DetailPage } from './pages/detail/DetailPage';
import { DownloadsPage } from './pages/DownloadsPage';
import { HomePage } from './pages/HomePage';
import { FavoritesPage, ForYouPage } from './pages/DiscoverPages';
import { LibraryPage, LibraryRoute } from './pages/LibraryPage';
import { PersonPage } from './pages/PersonPage';
import { SearchPage } from './pages/SearchPage';
import { installSpatialNav } from './utils/spatialNav';
import { CalendarPage } from './pages/CalendarPage';
import { ArrSearchPage } from './pages/ArrSearchPage';
import { ProfilesProvider } from './components/ProfilePicker';

// Heavier, less frequently used screens are split out (player pulls in hls.js on demand).
const PlayerRoute = lazy(() => import('./player/PlayerPage').then((m) => ({ default: m.PlayerRoute })));
const SettingsPage = lazy(() => import('./pages/settings/SettingsPage').then((m) => ({ default: m.SettingsPage })));
const AdminShell = lazy(() => import('./pages/admin/AdminShell').then((m) => ({ default: m.AdminShell })));
const SubtitleEditorPage = lazy(() => import('./pages/SubtitleEditorPage').then((m) => ({ default: m.SubtitleEditorPage })));

function Gate() {
  const { status } = useAuth();
  const { pathname } = useLocation();
  useEffect(() => installSpatialNav(), []);

  if (status === 'loading') return <PageLoader />;
  if (status === 'unreachable') return <UnreachablePage />;
  // Browser sign-in for apps and the return from «Logg inn med Skjold» work signed in or not.
  if (pathname === '/auth/app') return <AppAuthPage />;
  if (pathname === '/auth/callback') return <AuthCallbackPage />;
  if (status === 'setup') return <SetupPage />;
  if (status === 'login') return <LoginPage />;

  return (
    <Suspense fallback={<PageLoader />}>
      <Routes>
        <Route path="/play/:id" element={<PlayerRoute />} />
        <Route path="/admin/*" element={<AdminShell />} />
        <Route element={<AppShell />}>
          <Route index element={<HomePage />} />
          <Route path="movies" element={<LibraryPage key="movie" kind="movie" />} />
          <Route path="shows" element={<LibraryPage key="show" kind="show" />} />
          <Route path="library/:id" element={<LibraryRoute />} />
          <Route path="discover" element={<ForYouPage />} />
          <Route path="favorites" element={<FavoritesPage />} />
          <Route path="search" element={<SearchPage />} />
          <Route path="downloads" element={<DownloadsPage />} />
          <Route path="calendar" element={<CalendarPage />} />
          <Route path="request" element={<ArrSearchPage />} />
          <Route path="settings" element={<SettingsPage />} />
          <Route path="settings/:section/:page" element={<SettingsPage />} />
          <Route path="link" element={<LinkDevicePage />} />
          <Route path="item/:id" element={<DetailPage />} />
          <Route path="person/:id" element={<PersonPage />} />
          <Route path="subtitles/:id/edit" element={<SubtitleEditorPage />} />
          <Route
            path="*"
            element={
              <div className="page page--padded-top">
                <EmptyState icon="info" title="Siden finnes ikke" action={<Link to="/" className="btn btn--primary" data-nav>Til forsiden</Link>} />
              </div>
            }
          />
        </Route>
      </Routes>
    </Suspense>
  );
}

export function App() {
  return (
    <BrowserRouter future={{ v7_startTransition: true, v7_relativeSplatPath: true }}>
      <AuthProvider>
        <ToastProvider>
          <ProfilesProvider>
            <Gate />
          </ProfilesProvider>
        </ToastProvider>
      </AuthProvider>
    </BrowserRouter>
  );
}
