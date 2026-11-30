// Skjold-ringen rundt profilbilder: fem buer i fargene til Skjold-familien (Skriv, Notat, gull, Bilder, Media), med
// små åpninger mellom. Samme ring som i resten av Skjold (skjold/app/src/ring.ts). Startpunktet er øverst, med klokka.
// Vises bare for den innloggede brukeren når økten er fra «Logg inn med Skjold» (User.skjoldSession), og i lister
// for brukere som er koblet til en Skjold-konto.
import type { CSSProperties, ReactNode } from 'react';

export const RING_FARGER = ['#f0c46a', '#e0705a', '#b04a9a', '#7a8cff', '#5fb3a1'];

/** conic-gradient med fem buer på 72° og åpninger på `apning` grader; den første buen er sentrert øverst. */
export function ringGradient(apning = 7): string {
  const del = 360 / RING_FARGER.length;
  const stopp = RING_FARGER.map((f, i) => {
    const a = i * del + apning / 2,
      b = (i + 1) * del - apning / 2;
    return `transparent ${a - apning / 2}deg ${a}deg, ${f} ${a}deg ${b}deg, transparent ${b}deg ${(i + 1) * del}deg`;
  });
  return `conic-gradient(from -${del / 2}deg, ${stopp.join(', ')})`;
}

/** Ringtykkelse og luft mellom ring og bilde for et bilde på `px` piksler. */
export function ringMaal(px: number) {
  const tykk = Math.max(2, Math.round(px / 18));
  const luft = Math.max(1.5, Math.round(px / 28));
  return { tykk, luft, padding: tykk + luft };
}

/** Stil for den runde rammen (`ytre`) og bildet inni (`indre`, luft i bakgrunnsfargen). */
export function ringStil(px: number, bakgrunn = 'var(--bg, #0b0b0c)'): { ytre: CSSProperties; indre: CSSProperties } {
  const { luft, padding } = ringMaal(px);
  return {
    // Luften tegnes innenfor ringen (padding = ring + luft), så ringen er like tykk også på små bilder.
    ytre: { width: px, height: px, borderRadius: '50%', flexShrink: 0, padding, background: ringGradient(), boxSizing: 'border-box', display: 'inline-flex' },
    indre: { width: '100%', height: '100%', borderRadius: '50%', overflow: 'hidden', boxShadow: `0 0 0 ${luft}px ${bakgrunn}`, display: 'flex', alignItems: 'center', justifyContent: 'center' },
  };
}

/** Legger Skjold-ringen rundt `children` (et rundt bilde) når `on` er sann; ellers vises bildet som før. */
export function SkjoldRing({ on, size, bg, title, children }: { on: boolean | undefined; size: number; bg?: string; title?: string; children: ReactNode }) {
  if (!on) return <>{children}</>;
  const s = ringStil(size, bg);
  return (
    <span className="skjold-ring" style={s.ytre} title={title}>
      <span className="skjold-ring__inner" style={s.indre}>
        {children}
      </span>
    </span>
  );
}
