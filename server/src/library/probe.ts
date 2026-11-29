import { spawn } from 'node:child_process';
import { config } from '../config.js';
import { normalizeLang } from '../util/lang.js';

export interface VideoInfo {
  codec: string;
  width: number;
  height: number;
  profile: string | null;
  level: number | null;
  pixFmt: string | null;
  bitDepth: number;
  hdr: 'SDR' | 'HDR10' | 'HLG' | 'DV';
  fps: number | null;
  bitrate: number | null;
}
export interface AudioInfo {
  index: number; // absolute stream index
  audioIndex: number; // index among audio streams (0..n)
  codec: string;
  channels: number;
  language: string | null;
  title: string | null;
  default: boolean;
  bitrate: number | null;
}
export interface EmbeddedSub {
  index: number;
  subIndex: number;
  codec: string;
  language: string | null;
  title: string | null;
  forced: boolean;
  default: boolean;
  hearingImpaired: boolean;
  textBased: boolean;
}
export interface Chapter {
  start: number;
  end: number;
  title: string | null;
}
export interface ProbeResult {
  container: string;
  duration: number;
  bitrate: number;
  size: number;
  video: VideoInfo | null;
  audio: AudioInfo[];
  subs: EmbeddedSub[];
  chapters: Chapter[];
}

const TEXT_SUB_CODECS = new Set(['subrip', 'srt', 'ass', 'ssa', 'webvtt', 'mov_text', 'text', 'microdvd', 'subviewer', 'stl', 'ttml']);

export function run(cmd: string, args: string[], opts: { timeoutMs?: number; maxBuffer?: number } = {}): Promise<{ stdout: Buffer; stderr: string; code: number | null }> {
  return new Promise((resolve, reject) => {
    const p = spawn(cmd, args, { stdio: ['ignore', 'pipe', 'pipe'] });
    const out: Buffer[] = [];
    let outLen = 0;
    let err = '';
    const max = opts.maxBuffer ?? 256 * 1024 * 1024;
    p.stdout.on('data', (d: Buffer) => {
      outLen += d.length;
      if (outLen <= max) out.push(d);
    });
    p.stderr.on('data', (d: Buffer) => {
      if (err.length < 64_000) err += d.toString();
    });
    let timer: NodeJS.Timeout | undefined;
    if (opts.timeoutMs) timer = setTimeout(() => p.kill('SIGKILL'), opts.timeoutMs);
    p.on('error', reject);
    p.on('close', (code) => {
      if (timer) clearTimeout(timer);
      resolve({ stdout: Buffer.concat(out), stderr: err, code });
    });
  });
}

function containerFrom(formatName: string, filePath: string): string {
  const ext = filePath.split('.').pop()?.toLowerCase() ?? '';
  if (formatName.includes('matroska')) return ext === 'webm' ? 'webm' : 'mkv';
  if (formatName.includes('mp4') || formatName.includes('mov')) {
    if (ext === 'mov') return 'mov';
    if (ext === 'm4v') return 'm4v';
    return 'mp4';
  }
  if (formatName.includes('mpegts')) return 'ts';
  if (formatName.includes('avi')) return 'avi';
  return ext || formatName.split(',')[0]!;
}

export async function probe(filePath: string): Promise<ProbeResult> {
  const { stdout, code, stderr } = await run(
    config.ffprobe,
    ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', '-show_chapters', filePath],
    { timeoutMs: 120_000 },
  );
  if (code !== 0) throw new Error(`ffprobe feilet: ${stderr.slice(0, 300)}`);
  const data = JSON.parse(stdout.toString());
  const streams: any[] = data.streams ?? [];
  const fmt = data.format ?? {};
  const duration = Number(fmt.duration) || Number(streams.find((s) => s.codec_type === 'video')?.duration) || 0;

  let video: VideoInfo | null = null;
  const v = streams.find((s) => s.codec_type === 'video' && !(s.disposition?.attached_pic));
  if (v) {
    const sideData: any[] = v.side_data_list ?? [];
    let hdr: VideoInfo['hdr'] = 'SDR';
    if (sideData.some((d) => /dovi|dolby vision/i.test(d.side_data_type ?? '')) || v.codec_tag_string === 'dvh1' || v.codec_tag_string === 'dvhe') hdr = 'DV';
    else if (v.color_transfer === 'smpte2084') hdr = 'HDR10';
    else if (v.color_transfer === 'arib-std-b67') hdr = 'HLG';
    const pix: string | null = v.pix_fmt ?? null;
    const bitDepth = Number(v.bits_per_raw_sample) || (pix && /10le|p010|10be/.test(pix) ? 10 : pix && /12le/.test(pix) ? 12 : 8);
    let fps: number | null = null;
    if (v.avg_frame_rate && v.avg_frame_rate !== '0/0') {
      const [a, b] = String(v.avg_frame_rate).split('/').map(Number);
      if (a && b) fps = Math.round((a / b) * 1000) / 1000;
    }
    video = {
      codec: normalizeVideoCodec(v.codec_name),
      width: v.width ?? 0,
      height: v.height ?? 0,
      profile: v.profile ?? null,
      level: v.level ?? null,
      pixFmt: pix,
      bitDepth,
      hdr,
      fps,
      bitrate: Number(v.bit_rate) || null,
    };
  }
  const audio: AudioInfo[] = streams
    .filter((s) => s.codec_type === 'audio')
    .map((s, i) => ({
      index: s.index,
      audioIndex: i,
      codec: s.codec_name ?? 'unknown',
      channels: s.channels ?? 2,
      language: normalizeLang(s.tags?.language),
      title: s.tags?.title ?? null,
      default: !!s.disposition?.default,
      bitrate: Number(s.bit_rate) || null,
    }));
  const subs: EmbeddedSub[] = streams
    .filter((s) => s.codec_type === 'subtitle')
    .map((s, i) => ({
      index: s.index,
      subIndex: i,
      codec: s.codec_name ?? 'unknown',
      language: normalizeLang(s.tags?.language),
      title: s.tags?.title ?? null,
      forced: !!s.disposition?.forced || /forced/i.test(s.tags?.title ?? ''),
      default: !!s.disposition?.default,
      hearingImpaired: !!s.disposition?.hearing_impaired || /sdh|hearing/i.test(s.tags?.title ?? ''),
      textBased: TEXT_SUB_CODECS.has(s.codec_name),
    }));
  const chapters: Chapter[] = (data.chapters ?? []).map((c: any) => ({
    start: Number(c.start_time) || 0,
    end: Number(c.end_time) || 0,
    title: c.tags?.title ?? null,
  }));
  return {
    container: containerFrom(fmt.format_name ?? '', filePath),
    duration,
    bitrate: Number(fmt.bit_rate) || 0,
    size: Number(fmt.size) || 0,
    video,
    audio,
    subs,
    chapters,
  };
}

export function normalizeVideoCodec(c: string | undefined): string {
  if (!c) return 'unknown';
  if (c === 'h265') return 'hevc';
  if (c === 'libdav1d') return 'av1';
  return c;
}

export const AUDIO_CODEC_ALIASES: Record<string, string> = { dca: 'dts', 'pcm_s16le': 'pcm', 'pcm_s24le': 'pcm' };
