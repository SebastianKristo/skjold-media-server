/** Pure subtitle helpers: decoding, SRT/VTT parsing & serialisation, offset shifting. */

export interface Cue {
  index: number;
  start: number; // seconds
  end: number;
  text: string;
}

/** Decode subtitle bytes: UTF-8 (with/without BOM), UTF-16, else Windows-1252 (common for Nordic .srt files). */
export function decodeSubtitle(buf: Buffer): string {
  if (buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf) return buf.subarray(3).toString('utf8');
  if (buf[0] === 0xff && buf[1] === 0xfe) return new TextDecoder('utf-16le').decode(buf.subarray(2));
  if (buf[0] === 0xfe && buf[1] === 0xff) return new TextDecoder('utf-16be').decode(buf.subarray(2));
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(buf);
  } catch {
    return new TextDecoder('windows-1252').decode(buf);
  }
}

function parseTime(t: string): number {
  const m = t.trim().match(/^(?:(\d+):)?(\d{1,2}):(\d{1,2})[.,](\d{1,3})$/);
  if (!m) return NaN;
  const h = Number(m[1] ?? 0);
  const min = Number(m[2]);
  const s = Number(m[3]);
  const ms = Number(m[4]!.padEnd(3, '0'));
  return h * 3600 + min * 60 + s + ms / 1000;
}

/** Parses both SRT and WebVTT. */
export function parseCues(input: string): Cue[] {
  const text = input.replace(/\r\n?/g, '\n').replace(/^﻿/, '');
  const blocks = text.split(/\n{2,}/);
  const cues: Cue[] = [];
  for (const block of blocks) {
    const lines = block.split('\n').filter((l, i) => i > 0 || l.trim() !== '');
    const tIdx = lines.findIndex((l) => l.includes('-->'));
    if (tIdx === -1) continue;
    const [a, bRaw] = lines[tIdx]!.split('-->');
    const b = bRaw!.trim().split(/\s+/)[0]!; // strip VTT cue settings
    const start = parseTime(a!);
    const end = parseTime(b);
    if (Number.isNaN(start) || Number.isNaN(end)) continue;
    const body = lines.slice(tIdx + 1).join('\n').trim();
    if (!body) continue;
    cues.push({ index: cues.length + 1, start, end, text: body });
  }
  return cues.sort((x, y) => x.start - y.start).map((c, i) => ({ ...c, index: i + 1 }));
}

function fmt(t: number, sep: '.' | ','): string {
  const clamped = Math.max(0, t);
  const totalMs = Math.round(clamped * 1000);
  const h = Math.floor(totalMs / 3_600_000);
  const m = Math.floor((totalMs % 3_600_000) / 60_000);
  const s = Math.floor((totalMs % 60_000) / 1000);
  const ms = totalMs % 1000;
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}${sep}${String(ms).padStart(3, '0')}`;
}

/** Convert SRT-ish markup to VTT-safe markup (keeps <i>, <b>, <u>; drops {\an8} style ASS tags and <font>). */
function vttText(t: string) {
  return t
    .replace(/\{\\[^}]*\}/g, '')
    .replace(/<\/?font[^>]*>/gi, '')
    .replace(/-->/g, '→');
}

export function toVtt(cues: Cue[], offsetMs = 0): string {
  const off = offsetMs / 1000;
  const parts = ['WEBVTT', ''];
  for (const c of cues) {
    const s = c.start + off;
    const e = c.end + off;
    if (e <= 0) continue;
    parts.push(`${fmt(s, '.')} --> ${fmt(e, '.')}`, vttText(c.text), '');
  }
  return parts.join('\n');
}

export function toSrt(cues: Cue[], offsetMs = 0): string {
  const off = offsetMs / 1000;
  const parts: string[] = [];
  let i = 1;
  for (const c of cues) {
    const s = c.start + off;
    const e = c.end + off;
    if (e <= 0) continue;
    parts.push(String(i++), `${fmt(s, ',')} --> ${fmt(e, ',')}`, c.text.replace(/\{\\[^}]*\}/g, ''), '');
  }
  return parts.join('\n');
}

/** Validate and normalise user-edited cues. */
export function sanitizeCues(raw: unknown): Cue[] {
  if (!Array.isArray(raw)) throw new Error('cues må være en liste');
  return raw
    .map((c: any) => ({
      index: 0,
      start: Number(c.start),
      end: Number(c.end),
      text: String(c.text ?? '').replace(/\r\n?/g, '\n').trim(),
    }))
    .filter((c) => Number.isFinite(c.start) && Number.isFinite(c.end) && c.end > c.start && c.text)
    .sort((a, b) => a.start - b.start)
    .map((c, i) => ({ ...c, index: i + 1 }));
}
