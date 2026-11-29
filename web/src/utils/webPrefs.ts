// «Skjold Web» preferences (Innstillinger › Skjold Web): per browser, in localStorage. Settings that also exist as
// user preferences on the server (quality, autoplay, intro skip, languages) are written there too.
import { useSyncExternalStore } from 'react';
import type { QualityId } from '../api/types';
import { readLocal, writeLocal } from './storage';

export type WebQuality = 'auto' | QualityId;
export type LogLevel = 'error' | 'warn' | 'info' | 'debug';

export interface WebPrefs {
  timeFormat: '24h' | '12h';
  rememberTab: boolean;
  qualityHome: WebQuality;
  qualityAway: WebQuality;
  autoAdjustSlow: boolean;
  nextCountdown: number; // seconds
  subtitleSize: 'small' | 'normal' | 'large' | 'xlarge';
  subtitleBackground: 'none' | 'shadow' | 'translucent' | 'solid';
  subtitlePosition: 'bottom' | 'raised' | 'top';
  logLevel: LogLevel;
  showStats: boolean;
}

const KEY = 'skjold.web.prefs';
export const DEFAULT_WEB_PREFS: WebPrefs = {
  timeFormat: '24h',
  rememberTab: true,
  qualityHome: 'auto',
  qualityAway: 'auto',
  autoAdjustSlow: true,
  nextCountdown: 10,
  subtitleSize: 'normal',
  subtitleBackground: 'shadow',
  subtitlePosition: 'bottom',
  logLevel: 'warn',
  showStats: false,
};

let current: WebPrefs = { ...DEFAULT_WEB_PREFS, ...readLocal<Partial<WebPrefs>>(KEY, {}) };
const listeners = new Set<() => void>();

export function getWebPrefs(): WebPrefs {
  return current;
}

export function setWebPrefs(patch: Partial<WebPrefs>) {
  current = { ...current, ...patch };
  writeLocal(KEY, current);
  listeners.forEach((l) => l());
}

export function useWebPrefs(): WebPrefs {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    () => current,
  );
}

/** «Auto» = Original at home, 4 Mbps 1080p away (and slow-network stepping); explicit choices win. */
export function resolveWebQuality(q: WebQuality, away: boolean): QualityId {
  if (q !== 'auto') return q;
  return away ? '1080p-4' : 'original';
}

/** Next lower quality for «Juster automatisk på tregt nett». */
export const STEP_DOWN: Partial<Record<QualityId, QualityId>> = {
  original: '1080p-8',
  '1080p-20': '1080p-8',
  '1080p-8': '1080p-4',
  '1080p-4': '720p-3',
  '1080p-2': '720p-1.5',
  '720p-3': '720p-2',
  '720p-2': '720p-1.5',
  '720p-1.5': '480p-1',
  '480p-1': '360p-0.5',
};

/** Clock time honouring «Tidsformat». */
export function formatTimeOfDay(d: Date | string | number): string {
  const date = d instanceof Date ? d : new Date(d);
  return date.toLocaleTimeString('nb-NO', { hour: '2-digit', minute: '2-digit', hour12: current.timeFormat === '12h' });
}

export function formatDateTime(d: Date | string | number): string {
  const date = d instanceof Date ? d : new Date(d);
  return `${date.toLocaleDateString('nb-NO', { day: 'numeric', month: 'short' })} ${formatTimeOfDay(date)}`;
}

const RANK: Record<LogLevel, number> = { error: 0, warn: 1, info: 2, debug: 3 };
/** Client log honouring «Loggnivå» (Feilsøking). */
export const clientLog = {
  error: (...a: unknown[]) => RANK[current.logLevel] >= 0 && console.error('[skjold]', ...a),
  warn: (...a: unknown[]) => RANK[current.logLevel] >= 1 && console.warn('[skjold]', ...a),
  info: (...a: unknown[]) => RANK[current.logLevel] >= 2 && console.info('[skjold]', ...a),
  debug: (...a: unknown[]) => RANK[current.logLevel] >= 3 && console.debug('[skjold]', ...a),
};
