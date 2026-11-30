/**
 * Bundled Jellyfin shares Skjold's file system, so Skjold can see when the file Jellyfin has for an item is gone –
 * typically renamed or moved by Radarr/Sonarr or by hand while Jellyfin did not notice (no file events through the
 * Unraid/Docker mount). ffmpeg then fails with «No such file or directory» and players only show a black picture.
 * Playback answers with a clear message instead and the library is rescanned so Jellyfin picks up the new path.
 */
import fs from 'node:fs';
import path from 'node:path';
import { HttpError } from '../../util/misc.js';
import { jf } from './client.js';
import { virtualFolders } from './items.js';
import { recordAlert } from '../../admin/alerts.js';

const lastScan = new Map<string, number>();
const SCAN_EVERY_MS = 10 * 60_000;

const norm = (s: string) => s.toLowerCase().replace(/[^a-z0-9æøå]+/g, ' ').trim();

/** A folder / file next to the missing one with the same title start («Gran Torino (2008) [1080p]» → «Gran Torino (2008)»). */
export function lookAlike(missing: string): string | null {
  const parent = path.dirname(missing);
  const title = norm(path.basename(missing).replace(/[([{].*$/, '').replace(/\.[^.]+$/, ''));
  if (title.length < 3) return null;
  try {
    const hit = fs.readdirSync(parent).find((n) => norm(n).startsWith(title) && n !== path.basename(missing));
    return hit ? path.join(parent, hit) : null;
  } catch {
    return null;
  }
}

/** Throws a readable error (and starts a rescan) when the media file does not exist here. */
export async function assertMediaFile(file: string | null | undefined, title: string, log: { warn: (o: object, m: string) => void }) {
  if (!file || !path.isAbsolute(file) || fs.existsSync(file)) return;
  const vfs = await virtualFolders().catch(() => []);
  const lib = vfs.find((v) => v.Locations.some((l) => file === l || file.startsWith(l.endsWith('/') ? l : `${l}/`)));
  const root = lib?.Locations.find((l) => file.startsWith(l.endsWith('/') ? l : `${l}/`)) ?? null;
  let rootOk = false;
  try {
    rootOk = !!root && fs.readdirSync(root).length > 0;
  } catch {
    rootOk = false;
  }
  if (!rootOk) {
    // The whole library folder is missing/empty in the container: a scan now would remove every item – never scan
    const msg = `Fant ikke mappen ${root ?? path.dirname(file)} i containeren (eller den er tom). Sjekk at mediemappen er koblet til i Docker/Unraid – Skjold skanner ikke biblioteket før mappen er tilbake.`;
    recordAlert('error', 'jellyfin', msg);
    log.warn({ file, root }, msg);
    throw new HttpError(409, msg);
  }
  // Moved / renamed file: let Jellyfin rescan that library (at most every 10 min per library)
  const key = lib!.ItemId;
  if (Date.now() - (lastScan.get(key) ?? 0) > SCAN_EVERY_MS) {
    lastScan.set(key, Date.now());
    await jf('POST', `/Items/${key}/Refresh`, { query: { recursive: true, metadataRefreshMode: 'Default', imageRefreshMode: 'Default' } }).catch(() => jf('POST', '/Library/Refresh').catch(() => undefined));
  }
  const near = lookAlike(path.dirname(file)) ?? lookAlike(file);
  const msg = `Filen til «${title}» finnes ikke lenger (${file})${near ? ` – nå heter den trolig ${near}` : ''}. Den er flyttet eller har fått nytt navn; biblioteket «${lib!.Name}» skannes på nytt nå. Prøv igjen om et par minutter.`;
  recordAlert('warning', 'jellyfin', `Filer er flyttet eller har fått nytt navn i «${lib!.Name}» – biblioteket skannes på nytt.`);
  log.warn({ file, near }, msg);
  throw new HttpError(409, msg);
}
