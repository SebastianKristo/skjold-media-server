import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseMovie, parseEpisode, parseSubtitleName, isExtra, parseSeasonDir } from '../src/library/parser.js';

test('movie: folder convention', () => {
  const r = parseMovie('/m/The Matrix (1999)/The Matrix (1999) - 1080p.mkv', '/m');
  assert.equal(r.title, 'The Matrix');
  assert.equal(r.year, 1999);
});

test('movie: scene release name', () => {
  const r = parseMovie('/m/Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-FLUX.mkv', '/m');
  assert.equal(r.title, 'Dune Part Two');
  assert.equal(r.year, 2024);
});

test('movie: title starting with a year', () => {
  const r = parseMovie('/m/2001.A.Space.Odyssey.1968.1080p.BluRay.x264.mkv', '/m');
  assert.equal(r.title, '2001 A Space Odyssey');
  assert.equal(r.year, 1968);
});

test('movie: tmdb id tag', () => {
  const r = parseMovie('/m/Kon-Tiki (2012) [tmdbid-87818]/Kon-Tiki.mkv', '/m');
  assert.equal(r.title, 'Kon-Tiki');
  assert.equal(r.year, 2012);
  assert.equal(r.ids.tmdb, 87818);
});

test('movie: no year', () => {
  const r = parseMovie('/m/Troll_Hunter_720p.mp4', '/m');
  assert.equal(r.title, 'Troll Hunter');
  assert.equal(r.year, null);
});

test('episode: standard', () => {
  const r = parseEpisode('/tv/Breaking Bad (2008)/Season 02/Breaking Bad - S02E05 - Breakage.mkv', '/tv/Breaking Bad (2008)')!;
  assert.equal(r.showTitle, 'Breaking Bad');
  assert.equal(r.showYear, 2008);
  assert.equal(r.season, 2);
  assert.equal(r.episode, 5);
  assert.equal(r.episodeTitle, 'Breakage');
});

test('episode: scene name and multi episode', () => {
  const r = parseEpisode('/tv/Skam/Skam.S01E01E02.NORWEGIAN.720p.WEB-DL.mkv', '/tv/Skam')!;
  assert.equal(r.season, 1);
  assert.equal(r.episode, 1);
  assert.equal(r.episodeEnd, 2);
  assert.equal(r.episodeTitle, null);
});

test('episode: 1x02 and season folder only', () => {
  assert.equal(parseEpisode('/tv/Lilyhammer/Lilyhammer 1x02.avi', '/tv/Lilyhammer')!.episode, 2);
  const r = parseEpisode('/tv/Exit/Sesong 2/Episode 3.mkv', '/tv/Exit')!;
  assert.equal(r.season, 2);
  assert.equal(r.episode, 3);
});

test('episode: specials folder', () => {
  const r = parseEpisode('/tv/Doctor Who/Specials/Doctor Who S00E01.mkv', '/tv/Doctor Who')!;
  assert.equal(r.season, 0);
});

test('season dir', () => {
  assert.equal(parseSeasonDir('Season 1'), 1);
  assert.equal(parseSeasonDir('Sesong 03'), 3);
  assert.equal(parseSeasonDir('S2'), 2);
  assert.equal(parseSeasonDir('Specials'), 0);
  assert.equal(parseSeasonDir('Random'), null);
});

test('subtitle names', () => {
  const a = parseSubtitleName('/m/Film (2020)/Film (2020).nb.forced.srt', 'Film (2020)');
  assert.equal(a.language, 'nor');
  assert.equal(a.forced, true);
  const b = parseSubtitleName('/m/x/Film.English.SDH.srt', 'Film');
  assert.equal(b.language, 'eng');
  assert.equal(b.hearingImpaired, true);
});

test('extras', () => {
  assert.equal(isExtra('/m/Film (2020)/Extras/Making of.mkv', '/m'), true);
  assert.equal(isExtra('/m/Film (2020)/Film-trailer.mp4', '/m'), true);
  assert.equal(isExtra('/m/Film (2020)/Film (2020).mkv', '/m'), false);
});
