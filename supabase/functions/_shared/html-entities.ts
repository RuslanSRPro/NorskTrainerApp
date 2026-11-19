// supabase/functions/_shared/html-entities.ts
// C-1118-08 (agreed 19.11.2026): ONE decoder of HTML entities for the NAOB parsers. Before, every parser had its
// own short list (å/ø/æ and a few signs): «&eacute;n fugl i hånden ...», «1814&ndash;1905», «&laquo;...&raquo;»
// stayed in expressions, explanations and labels (query 629: 67 expression texts, 59 explanations, 11 labels,
// 2 catalog expressions). Same table as private.d10_decode_html_entities_v1 (migration 20261119100000).
//   1. &amp; first, as the old decoders did (so «&amp;aring;» still becomes «å»);
//   2. numeric entities (&#233; &#xE9;);
//   3. named entities from the table; an unknown name stays as it is.
// Non-breaking spaces (&nbsp; &#160;) become an ordinary space, as before. Pure function, no network.

export const HTML_NAMED_ENTITIES: Record<string, string> = {
  // Norwegian / Nordic
  aring: 'å', Aring: 'Å', oslash: 'ø', Oslash: 'Ø', aelig: 'æ', AElig: 'Æ',
  // Latin letters with diacritics
  agrave: 'à', aacute: 'á', acirc: 'â', atilde: 'ã', auml: 'ä',
  Agrave: 'À', Aacute: 'Á', Acirc: 'Â', Atilde: 'Ã', Auml: 'Ä',
  ccedil: 'ç', Ccedil: 'Ç',
  egrave: 'è', eacute: 'é', ecirc: 'ê', euml: 'ë', Egrave: 'È', Eacute: 'É', Ecirc: 'Ê', Euml: 'Ë',
  igrave: 'ì', iacute: 'í', icirc: 'î', iuml: 'ï', Igrave: 'Ì', Iacute: 'Í', Icirc: 'Î', Iuml: 'Ï',
  ntilde: 'ñ', Ntilde: 'Ñ',
  ograve: 'ò', oacute: 'ó', ocirc: 'ô', otilde: 'õ', ouml: 'ö',
  Ograve: 'Ò', Oacute: 'Ó', Ocirc: 'Ô', Otilde: 'Õ', Ouml: 'Ö',
  ugrave: 'ù', uacute: 'ú', ucirc: 'û', uuml: 'ü', Ugrave: 'Ù', Uacute: 'Ú', Ucirc: 'Û', Uuml: 'Ü',
  yacute: 'ý', yuml: 'ÿ', Yacute: 'Ý', szlig: 'ß', eth: 'ð', ETH: 'Ð', thorn: 'þ', THORN: 'Þ',
  // signs
  nbsp: ' ', ensp: ' ', emsp: ' ', thinsp: ' ',
  quot: '"', apos: "'", lt: '<', gt: '>',
  ndash: '–', mdash: '—', hellip: '…', shy: '',
  lsquo: '‘', rsquo: '’', sbquo: '‚', ldquo: '“', rdquo: '”', bdquo: '„', laquo: '«', raquo: '»',
  deg: '°', middot: '·', bull: '•', times: '×', divide: '÷', plusmn: '±', minus: '−',
  sect: '§', para: '¶', copy: '©', reg: '®', trade: '™', euro: '€', pound: '£', cent: '¢',
  frac12: '½', frac14: '¼', frac34: '¾', sup1: '¹', sup2: '²', sup3: '³', micro: 'µ',
  prime: '′', Prime: '″', dagger: '†', Dagger: '‡', iexcl: '¡', iquest: '¿',
};

export function decodeHtmlEntities(value: string): string {
  return String(value ?? '')
    .replace(/&amp;/g, '&')
    .replace(/&#x([0-9a-f]+);/gi, (m, h) => fromCode(parseInt(h, 16), m))
    .replace(/&#([0-9]+);/g, (m, d) => fromCode(Number(d), m))
    .replace(/&([a-zA-Z][a-zA-Z0-9]*);/g, (m, name) => HTML_NAMED_ENTITIES[name] ?? m);
}

function fromCode(code: number, original: string): string {
  if (!Number.isFinite(code) || code <= 0 || code > 0x10ffff) return original;
  if (code === 160) return ' ';
  try { return String.fromCodePoint(code); } catch { return original; }
}
