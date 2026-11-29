import type { FastifyInstance } from 'fastify';
import { all } from '../db.js';
import { summary } from '../items.js';
import type { ItemRow } from '../metadata/matcher.js';
import { HttpError } from '../util/misc.js';
import { mergeArrCalendar } from '../arr/index.js';

const DAY = /^\d{4}-\d{2}-\d{2}$/;

/**
 * Episode calendar: episodes in the library grouped by air date (premiere_date).
 * `scope=mine` keeps shows the user has watched something from or marked as favourite.
 * Sonarr/Radarr items are merged in by arr/calendar.ts (docs/ARR.md §2).
 */
export default async function calendarRoutes(app: FastifyInstance) {
  app.get<{ Querystring: { from?: string; to?: string; scope?: string } }>('/api/calendar', async (req) => {
    const { from, to, scope } = req.query;
    if (!from || !to || !DAY.test(from) || !DAY.test(to)) throw new HttpError(400, 'from og to må være på formen ÅÅÅÅ-MM-DD');
    const params: any[] = [from, to];
    let mine = '';
    if (scope === 'mine') {
      mine = `AND i.show_id IN (
        SELECT DISTINCT COALESCE(x.show_id, x.id) FROM user_data u JOIN items x ON x.id = u.item_id
        WHERE u.user_id = ? AND (u.played = 1 OR u.position > 0 OR u.favorite = 1))`;
      params.push(req.user.id);
    }
    const rows = all<ItemRow>(
      `SELECT i.* FROM items i
       WHERE i.type = 'episode' AND i.premiere_date IS NOT NULL
         AND substr(i.premiere_date, 1, 10) BETWEEN ? AND ? ${mine}
       ORDER BY substr(i.premiere_date, 1, 10), i.show_id, i.season_number, i.episode_number
       LIMIT 500`,
      ...params,
    );
    const days = new Map<string, any[]>();
    for (const row of rows) {
      const day = String(row.premiere_date).slice(0, 10);
      if (!days.has(day)) days.set(day, []);
      days.get(day)!.push({ ...summary(row, req.user.id), premiere: row.episode_number === 1 });
    }
    // + Sonarr episodes / Radarr releases (linked to library items, not duplicated) – shared with the Jellyfin engine
    return mergeArrCalendar([...days].map(([date, items]) => ({ date, items })), { from, to, scope, userId: req.user.id });
  });
}
