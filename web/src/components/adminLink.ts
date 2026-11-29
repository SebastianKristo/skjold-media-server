// The server admin area (/admin) is built separately; fall back to the settings page in builds without it.
// (?raw only checks that the file exists – the module itself is never loaded from here.)
export const HAS_ADMIN = Object.keys(import.meta.glob('../pages/admin/AdminShell.tsx', { query: '?raw', import: 'default' })).length > 0;

/** Wrench in the top bar. */
export const ADMIN_HREF = HAS_ADMIN ? '/admin' : '/settings';
/** «Rediger bibliotek» in library menus. */
export const ADMIN_LIBRARIES_HREF = HAS_ADMIN ? '/admin/biblioteker/biblioteker' : '/settings?tab=libraries';
