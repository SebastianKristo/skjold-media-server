// Per-user ratings («Gi vurdering» on the detail pages). Stored on their own, keyed by the item id the client sees,
// so they work with both the builtin engine and Jellyfin (whose ids are not rows in `items`).
import { db, get, run } from './db.js';
import { badRequest, now } from './util/misc.js';

db.exec(`CREATE TABLE IF NOT EXISTS user_ratings (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  item_id TEXT NOT NULL,
  rating INTEGER NOT NULL,
  rated_at TEXT NOT NULL,
  PRIMARY KEY (user_id, item_id)
)`);

/** 1–10 (clients show 1–5 stars, 2 points per star), or null when not rated. */
export function getRating(userId: string, itemId: string): number | null {
  return get<{ rating: number }>('SELECT rating FROM user_ratings WHERE user_id = ? AND item_id = ?', userId, itemId)?.rating ?? null;
}

export function setRating(userId: string, itemId: string, rating: unknown): number | null {
  if (rating === null || rating === undefined || rating === 0) {
    run('DELETE FROM user_ratings WHERE user_id = ? AND item_id = ?', userId, itemId);
    return null;
  }
  const n = Number(rating);
  if (!Number.isInteger(n) || n < 1 || n > 10) throw badRequest('rating må være et heltall fra 1 til 10, eller null');
  run(
    `INSERT INTO user_ratings (user_id, item_id, rating, rated_at) VALUES (?, ?, ?, ?)
     ON CONFLICT (user_id, item_id) DO UPDATE SET rating = excluded.rating, rated_at = excluded.rated_at`,
    userId, itemId, n, now(),
  );
  return n;
}
