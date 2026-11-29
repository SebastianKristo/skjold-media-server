/**
 * GET /api/engine/debug/item/:id (admin): raw Jellyfin JSON for an item and the queries Skjold builds on it, each run with
 * the API key alone and with the Skjold user's hidden Jellyfin user. Used by the e2e workflow when a check fails, and
 * handy when a show looks empty in Skjold. Never includes keys or tokens.
 */
import type { FastifyRequest } from 'fastify';
import { jf, type Query } from './client.js';
import { jfUser } from './users.js';
import { libraryIdForPath, orphansOf, type ItemsResult } from './items.js';
import type { Dto } from './map.js';

const FIELDS = 'ProviderIds,Path,ParentId,ChildCount,RecursiveItemCount,DateLastRefreshed,DateCreated,SortName,Tags';

/** Compact view of a list result (the full DTOs are huge). */
const brief = (r: ItemsResult | Dto[]) => {
  const items: Dto[] = Array.isArray(r) ? r : r.Items ?? [];
  return {
    total: Array.isArray(r) ? r.length : r.TotalRecordCount ?? items.length,
    items: items.slice(0, 50).map((i) => ({
      Id: i.Id, Type: i.Type, Name: i.Name, ParentId: i.ParentId, SeriesId: i.SeriesId, SeasonId: i.SeasonId, ParentIndexNumber: i.ParentIndexNumber,
      IndexNumber: i.IndexNumber, LocationType: i.LocationType, IsVirtual: i.IsVirtualItem, OfficialRating: i.OfficialRating, ChildCount: i.ChildCount,
      ProviderIds: i.ProviderIds, Path: i.Path,
    })),
  };
};

async function attempt(path: string, query: Query, full = false) {
  try {
    const r = await jf<any>('GET', path, { query, timeoutMs: 60_000 });
    return full ? r : brief(r);
  } catch (e: any) {
    return { error: String(e?.message ?? e), jfStatus: e?.jfStatus ?? null, detail: e?.detail ?? null };
  }
}

export async function debugItem(req: FastifyRequest, id: string) {
  if (!/^[0-9a-f]{32}$/i.test(id.replace(/-/g, ''))) return { error: 'ugyldig id' };
  const uid = await jfUser((req as any).user.id);
  const both = async (label: string, path: string, q: Query, out: Dto) => {
    out[`${label} (API-nøkkel)`] = await attempt(path, q);
    out[`${label} (bruker)`] = await attempt(path, { ...q, userId: uid });
  };
  const out: Dto = { jellyfinUserId: uid };
  out.item = await attempt('/Items', { ids: id, fields: FIELDS }, true);
  out.itemForUser = await attempt(`/Items/${id}`, { userId: uid, fields: FIELDS }, true);
  const it: Dto | undefined = out.item?.Items?.[0];
  const seriesId = it?.Type === 'Series' ? id : it?.SeriesId;
  await both('/Items?parentId', '/Items', { parentId: id, fields: FIELDS }, out);
  await both('/Items?parentId&recursive', '/Items', { parentId: id, recursive: true, fields: FIELDS }, out);
  if (seriesId) {
    await both('/Shows/{id}/Seasons', `/Shows/${seriesId}/Seasons`, { fields: FIELDS }, out);
    await both('/Shows/{id}/Episodes', `/Shows/${seriesId}/Episodes`, { fields: FIELDS }, out);
    out['/Shows/NextUp (bruker)'] = await attempt('/Shows/NextUp', { userId: uid, seriesId, fields: FIELDS });
    const series = it?.Type === 'Series' ? it : (await attempt('/Items', { ids: seriesId, fields: FIELDS }, true))?.Items?.[0];
    const lib = await libraryIdForPath(series?.Path).catch(() => null);
    out.libraryId = lib;
    // Not key-based: what Jellyfin really has for this series (SeriesId / SeasonId / numbers per child)
    const all = await attempt('/Items', { parentId: lib ?? undefined, recursive: true, includeItemTypes: 'Season,Episode', fields: FIELDS }, true);
    out['bibliotek: sesonger/episoder med SeriesId'] = all?.Items ? brief((all.Items as Dto[]).filter((x) => x.SeriesId === seriesId)) : all;
    out.orphans = await orphansOf(seriesId).catch((e) => ({ error: String(e?.message ?? e) }));
  }
  try {
    const u = await jf<Dto>('GET', `/Users/${uid}`);
    const p = u.Policy ?? {};
    out.userPolicy = {
      IsHidden: p.IsHidden, IsDisabled: p.IsDisabled, EnableAllFolders: p.EnableAllFolders, EnabledFolders: p.EnabledFolders, MaxParentalRating: p.MaxParentalRating,
      MaxParentalSubRating: p.MaxParentalSubRating, BlockUnratedItems: p.BlockUnratedItems, BlockedTags: p.BlockedTags, AllowedTags: p.AllowedTags,
      AccessSchedules: p.AccessSchedules, DisplayMissingEpisodes: u.Configuration?.DisplayMissingEpisodes,
    };
  } catch (e: any) {
    out.userPolicy = { error: String(e?.message ?? e) };
  }
  try {
    const vfs = await jf<Dto[]>('GET', '/Library/VirtualFolders');
    out.libraries = vfs.map((v) => ({
      Name: v.Name, ItemId: v.ItemId, CollectionType: v.CollectionType, Locations: v.Locations, RefreshStatus: v.RefreshStatus,
      EnableAutomaticSeriesGrouping: v.LibraryOptions?.EnableAutomaticSeriesGrouping, PreferredMetadataLanguage: v.LibraryOptions?.PreferredMetadataLanguage,
    }));
  } catch (e: any) {
    out.libraries = { error: String(e?.message ?? e) };
  }
  return out;
}
