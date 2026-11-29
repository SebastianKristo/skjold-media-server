// Profile pictures and Skjold profile fields on users (docs/SKJOLD-CLOUD.md F2).
// Columns are added here at import (auth.ts imports this module) instead of in db.ts migrations.
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';
import { db, get, run } from './db.js';
import { HttpError } from './util/misc.js';

const cols = (db.prepare('PRAGMA table_info(users)').all() as { name: string }[]).map((c) => c.name);
for (const [name, def] of [
  ['active', 'INTEGER NOT NULL DEFAULT 1'], // 0 = disabled (e.g. removed in Skjold Cloud) – history is kept
  ['source', 'TEXT'], // 'skjold' = created from a Skjold account
  ['display_name', 'TEXT'],
  ['avatar_src', 'TEXT'], // picture URL the avatar was fetched from, or 'upload'
  ['avatar_etag', 'TEXT'],
  ['avatar_type', 'TEXT'],
  ['avatar_fetched_at', 'INTEGER'],
] as const) {
  if (!cols.includes(name)) db.exec(`ALTER TABLE users ADD COLUMN ${name} ${def}`);
}

export const AVATAR_MAX_BYTES = 2 * 1024 * 1024;
const AVATAR_SIZE = 256;
const REFRESH_MS = 24 * 3600_000;
export const avatarDir = path.join(config.dataDir, 'avatars');
fs.mkdirSync(avatarDir, { recursive: true });

const fileFor = (userId: string) => path.join(avatarDir, `${userId.replace(/[^A-Za-z0-9_-]/g, '')}.jpg`);

export interface AvatarRow {
  id: string;
  avatar_etag?: string | null;
  avatar_src?: string | null;
  avatar_fetched_at?: number | null;
}

/** URL clients use for a user's avatar (cache-busted by the ETag), or null. */
export const avatarUrlFor = (row: AvatarRow) => (row.avatar_etag ? `/api/users/${row.id}/avatar?v=${row.avatar_etag}` : null);

/** ffmpeg: centre-crop + scale to 256×256 JPEG. Resolves null if ffmpeg is missing or fails. */
function resize(input: Buffer): Promise<Buffer | null> {
  return new Promise((resolve) => {
    let child;
    try {
      child = spawn(config.ffmpeg, [
        '-hide_banner', '-loglevel', 'error', '-i', 'pipe:0', '-frames:v', '1',
        '-vf', `scale=${AVATAR_SIZE}:${AVATAR_SIZE}:force_original_aspect_ratio=increase,crop=${AVATAR_SIZE}:${AVATAR_SIZE}`,
        '-q:v', '3', '-f', 'image2', '-c:v', 'mjpeg', 'pipe:1',
      ], { stdio: ['pipe', 'pipe', 'ignore'] });
    } catch {
      return resolve(null);
    }
    const out: Buffer[] = [];
    const timer = setTimeout(() => child.kill('SIGKILL'), 15_000);
    child.stdout.on('data', (c: Buffer) => out.push(c));
    child.on('error', () => resolve(null));
    child.on('close', (code) => {
      clearTimeout(timer);
      const buf = Buffer.concat(out);
      resolve(code === 0 && buf.length > 0 ? buf : null);
    });
    child.stdin.on('error', () => undefined);
    child.stdin.end(input);
  });
}

const sniff = (b: Buffer) =>
  b[0] === 0xff && b[1] === 0xd8 ? 'image/jpeg'
  : b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) ? 'image/png'
  : b.subarray(0, 4).toString('latin1') === 'RIFF' && b.subarray(8, 12).toString('latin1') === 'WEBP' ? 'image/webp'
  : b.subarray(0, 3).toString('latin1') === 'GIF' ? 'image/gif'
  : null;

/** Store an image as the user's avatar (resized to 256 px when ffmpeg is available). */
export async function saveAvatar(userId: string, input: Buffer, src: string) {
  if (!input.length) throw new HttpError(400, 'Bildet er tomt');
  if (input.length > AVATAR_MAX_BYTES) throw new HttpError(413, 'Bildet er større enn 2 MB');
  const resized = await resize(input);
  // Without ffmpeg keep the original, but only for formats browsers show.
  const type = resized ? 'image/jpeg' : sniff(input);
  if (!type) throw new HttpError(415, 'Kunne ikke lese bildet (bruk JPEG, PNG, WebP eller GIF)');
  const bytes = resized ?? input;
  fs.writeFileSync(fileFor(userId), bytes);
  const etag = crypto.createHash('sha256').update(bytes).digest('base64url').slice(0, 16);
  run('UPDATE users SET avatar_src = ?, avatar_etag = ?, avatar_type = ?, avatar_fetched_at = ? WHERE id = ?', src, etag, type, Date.now(), userId);
  return { avatarUrl: avatarUrlFor({ id: userId, avatar_etag: etag }) };
}

export function removeAvatar(userId: string) {
  try {
    fs.unlinkSync(fileFor(userId));
  } catch {
    /* none */
  }
  run('UPDATE users SET avatar_src = NULL, avatar_etag = NULL, avatar_type = NULL, avatar_fetched_at = NULL WHERE id = ?', userId);
  return { ok: true };
}

/** Download a picture URL: https only, image/* only, max 2 MB (also when Content-Length is missing or lies). */
export async function downloadPicture(url: string): Promise<Buffer> {
  let u: URL;
  try {
    u = new URL(url);
  } catch {
    throw new HttpError(400, 'Ugyldig bildeadresse');
  }
  const https = (p: string) => p === 'https:' || (avatarPolicy.allowHttp && p === 'http:');
  if (!https(u.protocol)) throw new HttpError(400, 'Profilbilder hentes bare over https');
  const res = await fetch(u, { headers: { accept: 'image/*' }, redirect: 'follow', signal: AbortSignal.timeout(15_000) });
  if (!https(new URL(res.url).protocol)) throw new HttpError(400, 'Profilbilder hentes bare over https');
  if (!res.ok) throw new HttpError(502, `Profilbildet svarte HTTP ${res.status}`);
  const type = res.headers.get('content-type') ?? '';
  if (!/^image\//i.test(type)) throw new HttpError(415, 'Profilbildet er ikke et bilde');
  const len = Number(res.headers.get('content-length') ?? 0);
  if (len > AVATAR_MAX_BYTES) throw new HttpError(413, 'Profilbildet er større enn 2 MB');
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) {
    total += chunk.length;
    if (total > AVATAR_MAX_BYTES) throw new HttpError(413, 'Profilbildet er større enn 2 MB');
    chunks.push(Buffer.from(chunk));
  }
  return Buffer.concat(chunks);
}

/** Tests only: lets a local http server stand in for an https picture host. */
export const avatarPolicy = { allowHttp: false };

/** Fetch `picture` as the avatar when it changed or is older than 24 h. Uploaded avatars are left alone. */
export async function refreshAvatar(userId: string, picture: string | null | undefined, force = false) {
  if (!picture) return { skipped: true as const };
  const row = get<AvatarRow>('SELECT id, avatar_src, avatar_etag, avatar_fetched_at FROM users WHERE id = ?', userId);
  if (!row || row.avatar_src === 'upload') return { skipped: true as const };
  const fresh = row.avatar_src === picture && row.avatar_etag && Date.now() - (row.avatar_fetched_at ?? 0) < REFRESH_MS;
  if (fresh && !force) return { skipped: true as const };
  return saveAvatar(userId, await downloadPicture(picture), picture);
}

/** Name + picture from a Skjold login (id_token / userinfo / Skjold Cloud). Picture fetch runs in the background. */
export function updateProfile(userId: string, profile: { name?: string | null; picture?: string | null }, log?: (e: unknown) => void) {
  const name = profile.name?.trim().slice(0, 100);
  if (name) run('UPDATE users SET display_name = ? WHERE id = ?', name, userId);
  if (profile.picture) void refreshAvatar(userId, profile.picture).catch((e) => log?.(e));
}

export function readAvatar(userId: string) {
  const row = get<{ avatar_etag: string | null; avatar_type: string | null }>('SELECT avatar_etag, avatar_type FROM users WHERE id = ?', userId);
  if (!row?.avatar_etag) return null;
  try {
    return { bytes: fs.readFileSync(fileFor(userId)), etag: `"${row.avatar_etag}"`, type: row.avatar_type || 'image/jpeg' };
  } catch {
    return null;
  }
}
