// Old /admin/* links (bookmarks, server «Trenger oppmerksomhet» items, apps) → the matching /settings page.
import { Navigate, useLocation } from 'react-router-dom';
import { joinTarget, LEGACY_ADMIN } from './nav';

export function AdminRedirect() {
  const loc = useLocation();
  const path = loc.pathname.replace(/^\/admin\/?/, '').replace(/\/$/, '');
  const target = LEGACY_ADMIN[path] ?? LEGACY_ADMIN[path.split('/')[0] ?? ''] ?? 'status/dashbord';
  return <Navigate to={joinTarget(target, loc.search, loc.hash)} replace />;
}
