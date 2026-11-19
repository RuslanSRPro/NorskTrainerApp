// supabase/functions/frequency-level-worker/terms.ts
// C-1119-05: pure helpers of the frequency worker (no network, no database) - tested by
// supabase/functions/tests/frequency-terms.test.mts.
//   * search strings of a word (its forms) and of an expression (forms of its first verb, [a|b] alternatives,
//     optional (...) parts, noe / noen slots as patterns, seg / sin as pronoun patterns)
//   * the Spraakbanken part of a string (version 2, 4096 small parts; the cutting script
//     646_sprakbanken_shards_v2.py uses the same rule): key = first word, or for a "head" (a very frequent first word,
//     manifest.json) first word + "\u0001" + (FNV-1a(second word) mod K); part = FNV-1a 32 bit of the key mod 4096
//   * the lookup of a term inside one part's text (exact line / line pattern), without splitting the text
//   * the NB N-gram API answer -> occurrences per million (the API's y is a PERCENT per year)

export const SB_SHARDS = 4096;
export const SB_CORPUS_WORDS = 1_175_000_000;
export const API_FROM_YEAR = 1990;
export const API_TO_YEAR = 2021;
export const MAX_VARIANTS = 24;

export type Term = {
  key: string;            // unique text of the term (literal text, or the pattern source)
  text: string | null;    // literal text (exact match), null for a pattern
  pattern: string | null; // regular expression source (anchored), null for a literal
  first: string | null;   // literal first word (the Spraakbanken part), null when the first token is not literal
  api: boolean;           // the NB API can be asked (literal, 1-3 words, no noe / noen slot)
  sb: boolean;            // Spraakbanken is searched with it (false for the literal seg / sin copy of a pattern)
  tokens: number;
  words: string[];        // the tokens as written (noe / noen / seg / sin kept), for the part of a head
};


const SLOT = new Set(['noe', 'noen']);
const SLOT_POSS = new Set(['noens']);
const REFL = new Set(['seg']);
const POSS = new Set(['sin', 'sitt', 'sine']);
const SPECIAL = (x: string) => SLOT.has(x) || SLOT_POSS.has(x) || REFL.has(x) || POSS.has(x);
const RX_SLOT = '\\S+(?: \\S+){0,2}';
const RX_SLOT_POSS = '(?:\\S+s|hans|hennes|deres|min|din|vår)';
const RX_REFL = '(?:seg|meg|deg|oss|dere|dem)';
const RX_POSS = '(?:sin|sitt|sine|min|mitt|mine|din|ditt|dine|hans|hennes|vår|vårt|våre|deres)';

export function fnv1a32(text: string): number {
  let h = 0x811c9dc5;
  for (const b of new TextEncoder().encode(text)) {
    h ^= b;
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}
export type Heads = Record<string, number>;
export const partName = (n: number) => `s${String(n).padStart(4, '0')}.tsv.gz`;
const partOfKey = (key: string) => fnv1a32(key) % SB_SHARDS;
// the parts that can hold a term: one, or all K sub-parts of a head whose second word is not literal
export function partsOf(term: Term, heads: Heads): number[] {
  const w = term.words;
  if (!term.first) return [];
  const k = heads[term.first];
  if (!k) return [partOfKey(term.first)];
  const second = w[1] ?? '';
  if (w.length > 1 && SPECIAL(second)) return [...Array(k).keys()].map((i) => partOfKey(term.first + '\u0001' + i));
  return [partOfKey(term.first + '\u0001' + (fnv1a32(second) % k))];
}
export const zipfOf = (ipm: number) => (ipm > 0 ? Math.round((Math.log10(ipm) + 3) * 1000) / 1000 : null);

const escapeRx = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
// punctuation as its own token (Spraakbanken separates it with blanks)
const tokenize = (s: string) => s.toLowerCase().replace(/([,.!?;:])/g, ' $1 ').split(/\s+/).filter(Boolean);

// "(x y)" -> with and without; "[a|b]" -> each alternative; at most MAX_VARIANTS strings
export function expandVariants(lemma: string): string[] {
  let todo = [lemma.toLowerCase().trim().replace(/^å\s+/, '')];
  const done: string[] = [];
  while (todo.length && done.length < MAX_VARIANTS) {
    const s = todo.shift()!;
    const opt = s.match(/\(([^()]*)\)/);
    const alt = s.match(/\[([^\[\]]*)\]/);
    if (opt && (!alt || (opt.index ?? 0) <= (alt.index ?? 0))) {
      const at = opt.index ?? 0;
      const without = s.slice(0, at) + s.slice(at + opt[0].length);
      // an optional part at the start or the end: the shorter string already counts the longer one ("x (for)":
      // every "x for" is also an "x") -> only the shorter; in the middle ("gå (under) seil") both are separate
      const edge = !s.slice(0, at).trim() || !s.slice(at + opt[0].length).trim();
      if (edge) todo.push(without);
      else todo.push(s.slice(0, at) + opt[1] + s.slice(at + opt[0].length), without);
    } else if (alt) {
      const at = alt.index ?? 0;
      for (const a of alt[1].split('|')) todo.push(s.slice(0, at) + a + s.slice(at + alt[0].length));
    } else {
      const clean = s.replace(/\s+/g, ' ').trim();
      if (clean && !done.includes(clean)) done.push(clean);
    }
    if (todo.length > MAX_VARIANTS * 4) todo = todo.slice(0, MAX_VARIANTS * 4);
  }
  return done;
}

function termFromTokens(tokens: string[]): Term | null {
  const t = [...tokens];
  while (t.length && SLOT.has(t[t.length - 1])) t.pop();      // a slot at the end measures any continuation: dropped
  if (!t.length || SLOT.has(t[0]) || SLOT_POSS.has(t[0])) return null; // a slot at the start: no first word
  const special = t.some((x) => SLOT.has(x) || SLOT_POSS.has(x) || REFL.has(x) || POSS.has(x));
  const literal = t.join(' ');
  const firstLiteral = !(REFL.has(t[0]) || POSS.has(t[0]));
  if (!special) {
    const punct = t.some((x) => /^[,.!?;:]$/.test(x));   // the API takes its terms comma-separated
    return { key: literal, text: literal, pattern: null, first: t[0], api: t.length <= 3 && !punct, sb: true, tokens: t.length, words: t };
  }
  const rx = '^' + t.map((x) => SLOT.has(x) ? RX_SLOT : SLOT_POSS.has(x) ? RX_SLOT_POSS : REFL.has(x) ? RX_REFL :
    POSS.has(x) ? RX_POSS : escapeRx(x)).join(' ') + '$';
  return { key: rx, text: null, pattern: rx, first: firstLiteral ? t[0] : null, api: false, sb: true, tokens: t.length, words: t };
}

// an expression without a noe / noen slot is ALSO asked literally at the API (seg / sin as written)
// firstVerbForms: the forms of the first word (an array), or {verb: forms} for each alternative of "[ha|få] ..."
export function expressionTerms(lemma: string, firstVerbForms: string[] | Record<string, string[]> = []): Term[] {
  const out = new Map<string, Term>();
  const clean = (l: unknown) => [...new Set((Array.isArray(l) ? l : []).map((f) => String(f).toLowerCase().trim())
    .filter((f) => f && !/\s/.test(f)))];
  for (const variant of expandVariants(lemma)) {
    const tokens = tokenize(variant);
    if (!tokens.length) continue;
    const forms = Array.isArray(firstVerbForms) ? clean(firstVerbForms) : clean(firstVerbForms?.[tokens[0]]);
    const heads = forms.length ? [...new Set([tokens[0], ...forms])] : [tokens[0]];
    for (const head of heads) {
      const tt = [head, ...tokens.slice(1)];
      const term = termFromTokens(tt);
      if (term) out.set(term.key, term);
      const hasSlot = tt.some((x) => SLOT.has(x) || SLOT_POSS.has(x));
      if (!hasSlot && tt.length <= 3 && tt.some((x) => REFL.has(x) || POSS.has(x))) {
        const lit = tt.join(' ');
        // API only: Spraakbanken already counts it through the pronoun pattern (no double count)
        if (!out.has(lit)) out.set(lit, { key: lit, text: lit, pattern: null, first: tt[0], api: true, sb: false, tokens: tt.length, words: tt });
      }
    }
  }
  return [...out.values()];
}

export function wordTerms(lemma: string, forms: string[] = []): Term[] {
  const all = new Set([lemma, ...forms].map((f) => String(f ?? '').toLowerCase().trim()).filter((f) => f && !/\s/.test(f)));
  return [...all].map((w) => ({ key: w, text: w, pattern: null, first: w, api: true, sb: true, tokens: 1, words: [w] }));
}

// NB N-gram API answer -> { term(lower case): { ipm, raw } } over API_FROM_YEAR..API_TO_YEAR (a missing year = 0)
export function parseNbNgram(answer: unknown): Map<string, { ipm: number; raw: number }> {
  const out = new Map<string, { ipm: number; raw: number }>();
  const years = API_TO_YEAR - API_FROM_YEAR + 1;
  for (const item of Array.isArray(answer) ? answer : []) {
    const key = typeof item?.key === 'string' ? item.key.toLowerCase() : '';
    if (!key) continue;
    let rel = 0, raw = 0;
    for (const v of Array.isArray(item.values) ? item.values : []) {
      const year = Number(v?.x);
      if (!(year >= API_FROM_YEAR && year <= API_TO_YEAR)) continue;
      rel += Number(v?.y) || 0;
      raw += Number(v?.f) || 0;
    }
    const prev = out.get(key) ?? { ipm: 0, raw: 0 };
    out.set(key, { ipm: prev.ipm + rel / years * 1e4, raw: prev.raw + raw });   // y is a percent: % -> per million
  }
  return out;
}

// one Spraakbanken part's text (lines "n<TAB>frequency<TAB>ngram\n"): the frequency of an exact n-gram (0 = absent).
// A tab stands before the n-gram, so "gå i stykker" never matches inside "vil gå i stykker".
export function lookupExact(text: string, gram: string): number {
  const at = text.indexOf('\t' + gram + '\n');
  if (at < 0) return 0;
  const from = text.lastIndexOf('\t', at - 1) + 1;
  return Number(text.slice(from, at)) || 0;
}
// the summed frequency of every line whose n-gram matches a term pattern ("^...$" of the n-gram)
export function lookupPattern(text: string, pattern: string): number {
  const body = pattern.replace(/^\^/, '').replace(/\$$/, '');
  const re = new RegExp('^\\d\\t(\\d+)\\t' + body + '$', 'gmu');
  let sum = 0;
  for (const m of text.matchAll(re)) sum += Number(m[1]) || 0;
  return sum;
}
