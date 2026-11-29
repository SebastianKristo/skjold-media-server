// Dominant artwork colours for the detail page background (Plex tints the page with the poster/backdrop palette).
import { useEffect, useState } from 'react';
import { imageUrl } from '../../api/client';

export interface Palette {
  /** top-left, top-right, bottom tints (CSS colours, already darkened) */
  a: string;
  b: string;
  c: string;
}

const cache = new Map<string, Palette | null>();

function rgbToHsl(r: number, g: number, b: number): [number, number, number] {
  r /= 255;
  g /= 255;
  b /= 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return [0, 0, l];
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  const h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return [h * 60, s, l];
}

/** Average of a region → a dark, gently saturated tint. */
function tint(data: Uint8ClampedArray, w: number, x0: number, x1: number, y0: number, y1: number, light: number): string {
  let r = 0;
  let g = 0;
  let b = 0;
  let n = 0;
  for (let y = y0; y < y1; y++)
    for (let x = x0; x < x1; x++) {
      const i = (y * w + x) * 4;
      // Weight saturated pixels higher so the hue survives grey/black areas.
      const [, s] = rgbToHsl(data[i], data[i + 1], data[i + 2]);
      const k = 0.35 + s;
      r += data[i] * k;
      g += data[i + 1] * k;
      b += data[i + 2] * k;
      n += k;
    }
  if (!n) return 'hsl(0 0% 12%)';
  const [h, s] = rgbToHsl(r / n, g / n, b / n);
  return `hsl(${Math.round(h)} ${Math.round(Math.min(0.55, s) * 100)}% ${Math.round(light * 100)}%)`;
}

export function samplePalette(src: string): Promise<Palette | null> {
  if (cache.has(src)) return Promise.resolve(cache.get(src)!);
  return new Promise((resolve) => {
    const img = new Image();
    const url = imageUrl(src, 160);
    if (!url) return resolve(null);
    if (new URL(url, window.location.href).origin !== window.location.origin) img.crossOrigin = 'anonymous';
    img.decoding = 'async';
    img.onload = () => {
      try {
        const w = 24;
        const h = 16;
        const c = document.createElement('canvas');
        c.width = w;
        c.height = h;
        const ctx = c.getContext('2d', { willReadFrequently: true });
        if (!ctx) return resolve(null);
        ctx.drawImage(img, 0, 0, w, h);
        const { data } = ctx.getImageData(0, 0, w, h);
        const p: Palette = {
          a: tint(data, w, 0, 10, 0, 10, 0.22),
          b: tint(data, w, 14, 24, 0, 10, 0.18),
          c: tint(data, w, 0, 24, 8, 16, 0.1),
        };
        cache.set(src, p);
        resolve(p);
      } catch {
        cache.set(src, null); // tainted canvas (cross-origin without CORS)
        resolve(null);
      }
    };
    img.onerror = () => {
      cache.set(src, null);
      resolve(null);
    };
    img.src = url;
  });
}

export function usePalette(src: string | null | undefined): Palette | null {
  const [p, setP] = useState<Palette | null>(() => (src ? cache.get(src) ?? null : null));
  useEffect(() => {
    let alive = true;
    if (!src) return setP(null);
    samplePalette(src).then((v) => alive && setP(v));
    return () => {
      alive = false;
    };
  }, [src]);
  return p;
}
