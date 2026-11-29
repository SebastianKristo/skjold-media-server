/**
 * Age ratings → minimum age (docs/PROFILES.md «Barnefilter»). Norwegian ratings, MPAA and US TV ratings:
 * A/G/TV-Y/TV-G = 0, 6/7/TV-Y7 = 6–7, 9/PG/TV-PG = 9, 12/PG-13/TV-14 = 12, 15 = 15, 16/R = 16, 18/NC-17/TV-MA = 18.
 * Unknown / unrated → null (hidden for kids).
 */
const NAMED: Record<string, number> = {
  A: 0, G: 0, U: 0, L: 0, AL: 0, 'TV-Y': 0, 'TV-G': 0, TVY: 0, TVG: 0, 'ALLE': 0, 'TILLATT FOR ALLE': 0, 'BARN': 0,
  'TV-Y7': 7, 'TV-Y7-FV': 7, TVY7: 7,
  PG: 9, 'TV-PG': 9, TVPG: 9,
  'PG-13': 12, PG13: 12, 'TV-14': 12, TV14: 12, '12A': 12,
  R: 16, 'NC-17': 18, NC17: 18, 'TV-MA': 18, TVMA: 18, X: 18, XXX: 18, AO: 18,
};
const UNRATED = /^(nr|ur|unrated|not rated|not-rated|approved|e|exempt|n\/a|-)$/i;

export function ratingAge(r: string | null | undefined): number | null {
  if (r == null) return null;
  let s = String(r).trim();
  if (!s || UNRATED.test(s)) return null;
  if (s.toUpperCase() in NAMED) return NAMED[s.toUpperCase()]!;
  // country prefixes: "NO-12", "US:PG-13", "de/12", "FSK 12", "DE-FSK16"
  s = s.replace(/^[a-z]{2}\s*[-:/]\s*/i, '').replace(/^(fsk|bbfc|kijkwijzer|pegi)\s*-?\s*/i, '').trim();
  const up = s.toUpperCase();
  if (up in NAMED) return NAMED[up]!;
  const n = up.match(/^(\d{1,2})\s*(\+|ÅR|AR|A)?$/);
  if (n) {
    const v = Number(n[1]);
    return v >= 0 && v <= 21 ? v : null;
  }
  return null;
}

/** Can a profile with `max` see an item rated `rating`? Unknown rating → no. Adults (max null) → yes. */
export function ratingAllowed(rating: string | null | undefined, max: string | null | undefined): boolean {
  if (max == null) return true;
  const limit = ratingAge(max);
  if (limit == null) return false;
  const v = ratingAge(rating);
  return v != null && v <= limit;
}

/** Valid values for `maxRating` in the admin forms */
export const MAX_RATINGS = ['A', '6', '7', '9', '12', '15', '16', '18'];
