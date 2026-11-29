/** Language helpers – normalize everything to ISO 639-2/B three-letter codes. */
const table: [string, string, string[]][] = [
  // [639-2/B, 639-1, aliases...]
  ['nor', 'no', ['nb', 'nob', 'nn', 'nno', 'norsk', 'norwegian', 'bokmal', 'bokmål', 'nynorsk']],
  ['eng', 'en', ['english', 'engelsk']],
  ['swe', 'sv', ['swedish', 'svenska', 'svensk']],
  ['dan', 'da', ['danish', 'dansk']],
  ['fin', 'fi', ['finnish', 'suomi', 'finsk']],
  ['ice', 'is', ['isl', 'icelandic', 'islandsk']],
  ['ger', 'de', ['deu', 'german', 'deutsch', 'tysk']],
  ['fre', 'fr', ['fra', 'french', 'francais', 'français', 'fransk']],
  ['spa', 'es', ['spanish', 'espanol', 'español', 'spansk']],
  ['ita', 'it', ['italian', 'italiano', 'italiensk']],
  ['por', 'pt', ['portuguese', 'portugues', 'português', 'pob', 'pt-br', 'portugisisk']],
  ['dut', 'nl', ['nld', 'dutch', 'nederlands', 'nederlandsk']],
  ['pol', 'pl', ['polish', 'polski', 'polsk']],
  ['rus', 'ru', ['russian', 'russisk']],
  ['ukr', 'uk', ['ukrainian', 'ukrainsk']],
  ['jpn', 'ja', ['japanese', 'japansk']],
  ['kor', 'ko', ['korean', 'koreansk']],
  ['chi', 'zh', ['zho', 'chinese', 'kinesisk', 'chs', 'cht']],
  ['ara', 'ar', ['arabic', 'arabisk']],
  ['tur', 'tr', ['turkish', 'tyrkisk']],
  ['gre', 'el', ['ell', 'greek', 'gresk']],
  ['heb', 'he', ['hebrew', 'hebraisk']],
  ['hin', 'hi', ['hindi']],
  ['tha', 'th', ['thai']],
  ['vie', 'vi', ['vietnamese']],
  ['cze', 'cs', ['ces', 'czech', 'tsjekkisk']],
  ['hun', 'hu', ['hungarian', 'ungarsk']],
  ['rum', 'ro', ['ron', 'romanian', 'rumensk']],
  ['est', 'et', ['estonian']],
  ['lav', 'lv', ['latvian']],
  ['lit', 'lt', ['lithuanian']],
  ['hrv', 'hr', ['croatian']],
  ['srp', 'sr', ['serbian']],
  ['slv', 'sl', ['slovenian']],
  ['slo', 'sk', ['slk', 'slovak']],
  ['bul', 'bg', ['bulgarian']],
  ['per', 'fa', ['fas', 'persian', 'farsi']],
  ['ind', 'id', ['indonesian']],
  ['may', 'ms', ['msa', 'malay']],
  ['som', 'so', ['somali']],
  ['urd', 'ur', ['urdu']],
];

const lookup = new Map<string, string>();
const toTwo = new Map<string, string>();
const names: Record<string, string> = {
  nor: 'Norsk', eng: 'Engelsk', swe: 'Svensk', dan: 'Dansk', fin: 'Finsk', ice: 'Islandsk', ger: 'Tysk',
  fre: 'Fransk', spa: 'Spansk', ita: 'Italiensk', por: 'Portugisisk', dut: 'Nederlandsk', pol: 'Polsk',
  rus: 'Russisk', ukr: 'Ukrainsk', jpn: 'Japansk', kor: 'Koreansk', chi: 'Kinesisk', ara: 'Arabisk',
  tur: 'Tyrkisk', gre: 'Gresk', heb: 'Hebraisk', hin: 'Hindi', tha: 'Thai', vie: 'Vietnamesisk',
  cze: 'Tsjekkisk', hun: 'Ungarsk', rum: 'Rumensk',
};
for (const [b, one, aliases] of table) {
  lookup.set(b, b);
  lookup.set(one, b);
  for (const a of aliases) lookup.set(a, b);
  toTwo.set(b, one);
}

export function normalizeLang(input: string | null | undefined): string | null {
  if (!input) return null;
  const s = input.trim().toLowerCase().replace('_', '-');
  if (!s || s === 'und' || s === 'unk' || s === 'mis' || s === 'zxx') return null;
  return lookup.get(s) ?? lookup.get(s.split('-')[0]!) ?? (s.length === 3 ? s : null);
}

export function isLangToken(token: string): boolean {
  return lookup.has(token.toLowerCase());
}

export function langTo2(code: string | null): string | null {
  if (!code) return null;
  return toTwo.get(code) ?? null;
}

export function langName(code: string | null): string {
  if (!code) return 'Ukjent';
  return names[code] ?? code.toUpperCase();
}
