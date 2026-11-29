// Subtitle look from Skjold Web › Spiller (used by the player and the preview in settings).
import type { WebPrefs } from '../../utils/webPrefs';

export const SUB_SIZE: Record<WebPrefs['subtitleSize'], string> = { small: '0.8', normal: '1', large: '1.3', xlarge: '1.65' };
export const SUB_BG: Record<WebPrefs['subtitleBackground'], { bg: string; shadow: string }> = {
  none: { bg: 'transparent', shadow: 'none' },
  shadow: { bg: 'transparent', shadow: '0 0 4px #000, 0 0 2px #000, 0 2px 3px #000' },
  translucent: { bg: 'rgba(0, 0, 0, 0.55)', shadow: 'none' },
  solid: { bg: '#000', shadow: 'none' },
};

/** VTTCue.line for «Posisjon» (negative = lines from the bottom). Controls visible lift the text a bit more. */
export function cueLine(pos: WebPrefs['subtitlePosition'], controls: boolean): number | 'auto' {
  if (pos === 'top') return 1;
  if (pos === 'raised') return controls ? -6 : -3;
  return controls ? -5 : 'auto';
}
