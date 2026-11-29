import crypto from 'node:crypto';

export const newId = () => crypto.randomUUID().replace(/-/g, '');
export const now = () => new Date().toISOString();
export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export class HttpError extends Error {
  constructor(public statusCode: number, message: string) {
    super(message);
  }
}
export const notFound = (what = 'Ikke funnet') => new HttpError(404, what);
export const badRequest = (msg: string) => new HttpError(400, msg);
export const forbidden = (msg = 'Krever administrator') => new HttpError(403, msg);

/** Run async tasks with a concurrency limit. */
export async function pool<T>(items: T[], limit: number, fn: (item: T, i: number) => Promise<void>) {
  let next = 0;
  const workers = Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) {
      const i = next++;
      await fn(items[i]!, i);
    }
  });
  await Promise.all(workers);
}

export function clamp(v: number, lo: number, hi: number) {
  return Math.max(lo, Math.min(hi, v));
}

export function normalizeTitle(s: string) {
  return s
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/&/g, 'and')
    .replace(/[^a-z0-9æøå]+/g, ' ')
    .trim();
}

/** Strip leading articles for sorting. */
export function sortTitle(title: string) {
  return title.replace(/^(the|a|an|en|et|ei|der|die|das|le|la|les)\s+/i, '').trim();
}
