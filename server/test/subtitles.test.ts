import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseCues, toVtt, toSrt, decodeSubtitle } from '../src/subtitles/format.js';

const srt = `1
00:00:01,000 --> 00:00:03,500
Hei, hvordan går det?

2
00:00:04,000 --> 00:00:06,000
<i>Bra, takk.</i>
`;

test('parse srt', () => {
  const cues = parseCues(srt);
  assert.equal(cues.length, 2);
  assert.equal(cues[0]!.start, 1);
  assert.equal(cues[0]!.end, 3.5);
  assert.equal(cues[1]!.text, '<i>Bra, takk.</i>');
});

test('vtt with offset', () => {
  const vtt = toVtt(parseCues(srt), 1500);
  assert.match(vtt, /^WEBVTT/);
  assert.match(vtt, /00:00:02\.500 --> 00:00:05\.000/);
  const back = parseCues(vtt);
  assert.equal(back[1]!.start, 5.5);
});

test('negative offset drops cues before zero', () => {
  const out = toSrt(parseCues(srt), -4000);
  assert.equal(parseCues(out).length, 1);
});

test('latin1 decoding', () => {
  const buf = Buffer.from([0x62, 0xe5, 0x74, 0x20, 0xf8, 0x79]); // "båt øy" in windows-1252
  assert.equal(decodeSubtitle(buf), 'båt øy');
});

test('vtt cue settings are ignored', () => {
  const cues = parseCues('WEBVTT\n\n00:01.000 --> 00:02.000 align:start position:10%\nHallo\n');
  assert.equal(cues.length, 1);
  assert.equal(cues[0]!.end, 2);
});
