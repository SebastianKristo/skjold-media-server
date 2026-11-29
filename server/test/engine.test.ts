import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

process.env.SKJOLD_DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'skjold-engine-test-'));

const { summary, imageRefs, badgesFrom, subtitleTracks, audioStreams, segment, containerOf, credits } = await import('../src/engine/jellyfin/map.js');
const { mergeShowCredits } = await import('../src/items.js');
const { parseProviderQuery } = await import('../src/engine/jellyfin/browse.js');
const { jellyfinProfile } = await import('../src/engine/jellyfin/playback.js');
const { qualityById } = await import('../src/playback/profiles.js');
const { match, on } = await import('../src/engine/router.js');

const id = (n: number) => String(n).padStart(32, '0');

const movie = {
  Id: id(1), Type: 'Movie', Name: 'The Matrix', ProductionYear: 1999, CommunityRating: 8.21, OfficialRating: '15', RunTimeTicks: 81_600_000_000,
  Genres: ['Action'], DateCreated: '2026-01-01T00:00:00Z', ImageTags: { Primary: 'p1', Logo: 'l1' }, BackdropImageTags: ['b1'],
  UserData: { PlaybackPositionTicks: 40_800_000_000, PlayCount: 1, IsFavorite: true, Played: false, LastPlayedDate: '2026-02-01T00:00:00Z' },
  MediaStreams: [
    { Type: 'Subtitle', Index: 0, Codec: 'subrip', Language: 'nor', IsExternal: true, IsTextSubtitleStream: true, Path: '/m/x.nor.srt' },
    { Type: 'Video', Index: 1, Codec: 'hevc', Width: 3840, Height: 2160, VideoRangeType: 'DOVIWithHDR10', BitDepth: 10 },
    { Type: 'Audio', Index: 2, Codec: 'truehd', Channels: 8, IsDefault: true, Title: 'TrueHD Atmos 7.1', Language: 'eng' },
    { Type: 'Audio', Index: 3, Codec: 'ac3', Channels: 6, Language: 'nor' },
    { Type: 'Subtitle', Index: 4, Codec: 'PGSSUB', Language: 'eng', IsTextSubtitleStream: false },
  ],
};

test('movie summary maps Jellyfin fields to the Skjold contract', () => {
  const s = summary(movie);
  assert.equal(s.type, 'movie');
  assert.equal(s.rating, 8.2);
  assert.equal(s.runtime, 8160);
  assert.equal(s.posterUrl, `/api/images/items/${id(1)}/poster`);
  assert.equal(s.logoUrl, `/api/images/items/${id(1)}/logo`);
  assert.equal(s.userData.position, 4080);
  assert.equal(s.userData.progress, 0.5);
  assert.equal(s.userData.favorite, true);
  assert.deepEqual(s.badges, ['4K', 'DOLBY VISION', 'ATMOS']);
});

test('missing image tags give null URLs', () => {
  const s = summary({ Id: id(2), Type: 'Movie', Name: 'Bare', ImageTags: {}, BackdropImageTags: [] });
  assert.equal(s.posterUrl, null);
  assert.equal(s.backdropUrl, null);
  assert.equal(s.thumbUrl, null);
  assert.equal(s.logoUrl, null);
});

test('episode images fall back to series poster / parent backdrop', () => {
  const ep = {
    Id: id(3), Type: 'Episode', Name: 'Pilot', SeriesId: id(4), SeriesName: 'Breaking Bad', SeasonId: id(5), ParentIndexNumber: 1, IndexNumber: 1,
    ImageTags: { Primary: 'still' }, SeriesPrimaryImageTag: 'sp', ParentBackdropItemId: id(4), ParentBackdropImageTags: ['sb'],
  };
  const r = imageRefs(ep);
  assert.deepEqual(r.poster, { id: id(4), type: 'Primary', tag: 'sp' });
  assert.deepEqual(r.thumb, { id: id(3), type: 'Primary', tag: 'still' });
  assert.deepEqual(r.backdrop, { id: id(4), type: 'Backdrop', tag: 'sb' });
  const s = summary(ep);
  assert.equal(s.showTitle, 'Breaking Bad');
  assert.equal(s.seasonNumber, 1);
  assert.equal(s.seasonId, id(5));
});

test('episode rating: CommunityRating → rating (one decimal), also in list summaries', () => {
  const ep = { Id: id(7), Type: 'Episode', Name: 'Pilot', SeriesId: id(4), ParentIndexNumber: 1, IndexNumber: 1, CommunityRating: 7.26, RunTimeTicks: 34_800_000_000 };
  const s = summary(ep);
  assert.equal(s.type, 'episode');
  assert.equal(s.rating, 7.3);
  assert.equal(s.runtime, 3480);
  assert.equal(summary({ ...ep, CommunityRating: undefined }).rating, null);
  assert.equal(summary({ ...ep, CommunityRating: 0 }).rating, 0);
});

test('episode credits: series cast first, guest stars flagged, Norwegian crew roles, creators kept', () => {
  const ep = credits([
    { Id: 'a', Name: 'Bryan Cranston', Type: 'Actor', Role: 'Walter White' },
    { Id: 'g', Name: 'Gjest', Type: 'GuestStar', Role: 'Tuco' },
    { Id: 'd', Name: 'Vince Gilligan', Type: 'Director' },
    { Id: 'w', Name: 'Peter Gould', Type: 'Writer', Role: 'Screenplay' },
  ]);
  assert.deepEqual(ep.crew.map((c) => c.role), ['Regi', 'Manus']);
  assert.equal(ep.cast.find((c) => c.personId === 'g')!.guest, true);
  assert.equal(ep.cast.find((c) => c.personId === 'a')!.guest, undefined);
  const series = credits([
    { Id: 'p', Name: 'Aaron Paul', Type: 'Actor', Role: 'Jesse Pinkman' },
    { Id: 'a', Name: 'Bryan Cranston', Type: 'Actor', Role: 'Walter' },
    { Id: 'c', Name: 'Vince Gilligan', Type: 'Creator' },
  ]);
  assert.equal(series.crew[0]!.role, 'Skaper');
  const merged = mergeShowCredits(ep, series);
  assert.deepEqual(merged.cast.map((c) => c.personId), ['p', 'a', 'g']);
  assert.equal(merged.cast[1]!.role, 'Walter White'); // the episode's own role wins
  assert.deepEqual(merged.crew.map((c) => c.role), ['Regi', 'Manus', 'Skaper']);
  // An item without own crew takes the series crew
  assert.deepEqual(mergeShowCredits({ cast: [], crew: [] }, series).crew.map((c) => c.personId), ['c']);
});

test('series user data → progress from unplayed count', () => {
  const s = summary({ Id: id(6), Type: 'Series', Name: 'X', ChildCount: 2, RecursiveItemCount: 10, UserData: { UnplayedItemCount: 4, Played: false } });
  assert.equal(s.childCount, 2);
  assert.equal(s.unplayedCount, 4);
  assert.equal(s.userData.progress, 0.6);
});

test('audio indices are relative, subtitle ids stable across external subs', () => {
  const a = audioStreams(movie.MediaStreams);
  assert.deepEqual(a.map((x) => [x.index, x.jfIndex]), [[0, 2], [1, 3]]);
  const subs = subtitleTracks(movie.Id, { Id: movie.Id, MediaStreams: movie.MediaStreams });
  assert.equal(subs.length, 2);
  const pgs = subs.find((s) => s.format === 'pgs')!;
  assert.equal(pgs.textBased, false);
  assert.equal(pgs.url, null);
  // embedded sub keyed by file index (4 - 1 external) → adding another external sub keeps the id
  assert.match(pgs.id, /_e3$/);
  const more = [{ Type: 'Subtitle', Index: 0, IsExternal: true, Path: '/new.srt', IsTextSubtitleStream: true, Codec: 'srt' }, ...movie.MediaStreams.map((s) => ({ ...s, Index: s.Index + 1 }))];
  const subs2 = subtitleTracks(movie.Id, { Id: movie.Id, MediaStreams: more });
  assert.ok(subs2.some((s) => s.id === pgs.id));
  assert.equal(subs.find((s) => s.format === 'srt')!.url, `/api/subtitles/${subs.find((s) => s.format === 'srt')!.id}.vtt`);
});

test('badges / container helpers', () => {
  assert.deepEqual(badgesFrom([{ Type: 'Video', Height: 1080, Width: 1920, VideoRangeType: 'HDR10' }, { Type: 'Audio', Codec: 'eac3' }]), ['1080P', 'HDR', 'EAC3']);
  assert.equal(containerOf('mov,mp4,m4a,3gp,3g2,mj2'), 'mp4');
  assert.equal(containerOf('mkv'), 'mkv');
});

test('media segments map Outro → credits and skip unknown types', () => {
  assert.deepEqual(segment({ Id: 'a', Type: 'Outro', StartTicks: 10_000_000, EndTicks: 20_000_000 }), { id: 'a', type: 'credits', start: 1, end: 2, source: 'detected' });
  assert.equal(segment({ Id: 'b', Type: 'Commercial', StartTicks: 0, EndTicks: 1 }), null);
});

test('identify accepts pasted TMDB / IMDb links', () => {
  assert.deepEqual(parseProviderQuery('https://www.themoviedb.org/movie/603-the-matrix').providerIds, { Tmdb: '603' });
  assert.deepEqual(parseProviderQuery('https://www.imdb.com/title/tt0133093/').providerIds, { Imdb: 'tt0133093' });
  assert.deepEqual(parseProviderQuery('tmdb:1396').providerIds, { Tmdb: '1396' });
  assert.deepEqual(parseProviderQuery('The Matrix'), { name: 'The Matrix', providerIds: {} });
});

test('device profile carries quality limits', () => {
  const p = jellyfinProfile({ name: 'ios', containers: ['mp4', 'mov'], videoCodecs: ['h264', 'hevc'], audioCodecs: ['aac', 'ac3', 'eac3'], supportsHdr: true }, qualityById('720p-3'));
  assert.equal(p.MaxStreamingBitrate, 3_128_000);
  assert.equal(p.TranscodingProfiles[0]!.Container, 'mp4');
  assert.equal(p.TranscodingProfiles[0]!.AudioCodec, 'aac');
  assert.ok(p.CodecProfiles.some((c: any) => c.Conditions.some((x: any) => x.Property === 'Height' && x.Value === '720')));
  assert.ok(p.SubtitleProfiles.some((s) => s.Format === 'pgssub' && s.Method === 'Encode'));
  assert.ok(p.SubtitleProfiles.some((s) => s.Format === 'srt' && s.Method === 'External'));
  const web = jellyfinProfile({ name: 'web', containers: ['mp4'], videoCodecs: ['h264'], audioCodecs: ['aac'] }, qualityById('original'));
  assert.equal(web.TranscodingProfiles[0]!.Container, 'ts');
  assert.ok(web.CodecProfiles.some((c: any) => c.Conditions.some((x: any) => x.Property === 'VideoRangeType')));
});

test('engine router matches builtin paths', () => {
  on('GET', '/api/test-engine/:itemId/:width/:index.jpg', async () => 'ok');
  const m = match('GET', '/api/test-engine/abc/320/7.jpg')!;
  assert.deepEqual(m.params, { itemId: 'abc', width: '320', index: '7' });
  assert.equal(match('HEAD', '/api/test-engine/abc/320/7.jpg')?.params.index, '7');
  assert.equal(match('GET', '/api/test-engine/abc/320'), null);
});
