// supabase/functions/_shared/expression-variants.ts
//
// D10 25.11.2026 (C-1123-31): one dictionary entry written with several spellings.
// Ordbøkene stores such an entry once, with the alternatives in the lemma:
//   "[være|bli] skilt"        -> "være skilt", "bli skilt"
//   "gå (under) seil"         -> "gå under seil", "gå seil"
//   "kikke/se på" (slash on)  -> "kikke på", "se på"
// The card stays one card (the lemma in the database is not changed); every place that compares or shows the
// lemma goes through this file, so the app (title, example colouring, exercises) and the server (text
// recognition, frequency) read the notation the same way. No dependencies: imported by Deno and by the app.

export const MAX_EXPRESSION_VARIANTS = 24;

export type ExpandOptions = {
  // "a/b" between word characters counts as two alternatives (off: the slash stays part of the word)
  slash?: boolean;
  // an optional part at the start or the end: 'both' gives the long and the short string,
  // 'short' only the short one (every "x for" is also an "x"; the frequency counter needs only that one)
  edgeOptional?: 'both' | 'short';
  max?: number;
};

const ALT_GROUP = /\[([^\[\]]*)\]/;
const OPT_GROUP = /\(([^()]*)\)/;
const SLASH_WORD = /[\p{L}\p{N}_]+(?:\/[\p{L}\p{N}_]+)+/u;

// "a/b" counts as alternatives only inside an expression (several words: "kikke/se på"); a single word with a
// slash is left as written
const multiword = (s: string) => /\S\s+\S/.test(s.trim());

/** True when the lemma holds alternatives: "[a|b]", or "a/b" inside a several-word expression. */
export function hasSpellingVariants(lemma: string, slash?: boolean): boolean {
  const s = String(lemma ?? '');
  return /\[[^\[\]]*\|[^\[\]]*\]/.test(s) || ((slash ?? multiword(s)) && SLASH_WORD.test(s));
}

/** Every concrete spelling of the lemma, lowercase, without a leading "å". */
export function expandExpressionVariants(lemma: string, options: ExpandOptions = {}): string[] {
  const max = options.max ?? MAX_EXPRESSION_VARIANTS;
  const edge = options.edgeOptional ?? 'both';
  let todo = [String(lemma ?? '').toLowerCase().trim().replace(/^å\s+/, '')];
  const done: string[] = [];
  while (todo.length && done.length < max) {
    const s = todo.shift()!;
    const opt = s.match(OPT_GROUP);
    const alt = s.match(ALT_GROUP);
    const sl = options.slash ? s.match(SLASH_WORD) : null;
    const first = [opt, alt, sl].filter((m): m is RegExpMatchArray => m != null)
      .sort((a, b) => (a.index ?? 0) - (b.index ?? 0))[0];
    if (!first) {
      const clean = s.replace(/\s+/g, ' ').trim();
      if (clean && !done.includes(clean)) done.push(clean);
    } else {
      const at = first.index ?? 0;
      const before = s.slice(0, at);
      const after = s.slice(at + first[0].length);
      if (first === opt) {
        const without = before + after;
        // attached to a word ("noe(n)"): the two words "noen" and "noe"; free-standing at an edge: see `edge`
        // ('short' keeps the frequency counter's rule unchanged: any edge, attached or not)
        const attached = edge === 'both' && /[\p{L}\p{N}]$/u.test(before);
        const atEdge = !attached && (!before.trim() || !after.trim());
        if (atEdge && edge === 'short') todo.push(without);
        else todo.push(before + first[1] + after, without);
      } else {
        const parts = (first === alt ? first[1].split('|') : first[0].split('/')).map((x) => x.trim());
        for (const a of parts) todo.push(before + a + after);
      }
    }
    if (todo.length > max * 4) todo = todo.slice(0, max * 4);
  }
  return done;
}

export type VariantSegment = { text: string; variant: boolean };

/** The lemma cut into plain text and alternative groups: "[være|bli] skilt" -> "være / bli" (variant), " skilt". */
export function variantSegments(lemma: string): VariantSegment[] {
  const s = String(lemma ?? '');
  const out: VariantSegment[] = [];
  const rx = multiword(s) ? /\[([^\[\]]*\|[^\[\]]*)\]|[\p{L}\p{N}_]+(?:\/[\p{L}\p{N}_]+)+/gu
    : /\[([^\[\]]*\|[^\[\]]*)\]/gu;
  let cursor = 0;
  for (const m of s.matchAll(rx)) {
    const at = m.index ?? 0;
    if (at > cursor) out.push({ text: s.slice(cursor, at), variant: false });
    const parts = (m[1] != null ? m[1].split('|') : m[0].split('/')).map((x) => x.trim()).filter(Boolean);
    out.push({ text: parts.join(' / '), variant: true });
    cursor = at + m[0].length;
  }
  if (cursor < s.length) out.push({ text: s.slice(cursor), variant: false });
  return out;
}

/** Title text for the card: "[være|bli] skilt" -> "være / bli skilt". Text without alternatives is unchanged. */
export function formatVariantLemma(lemma: string): string {
  const s = String(lemma ?? '');
  if (!hasSpellingVariants(s)) return s;
  return variantSegments(s).map((x) => x.text).join('').replace(/\s+/g, ' ').trim();
}

const SLOT_WORDS = new Set(['noen', 'noe', 'noens', 'sin', 'si', 'sitt', 'sine', '___', 'seg', 'meg', 'deg', 'oss', 'dere']);

/** Words of the lemma that are the same in every variant (lowercase); used to colour only the differing words. */
export function fixedVariantWords(lemma: string): Set<string> {
  const fixed = new Set<string>();
  for (const seg of variantSegments(String(lemma ?? '').replace(OPT_GROUP_GLOBAL, ' '))) {
    if (seg.variant) continue;
    for (const w of seg.text.toLowerCase().match(/[\p{L}\p{N}_]+/gu) ?? []) {
      if (w !== 'å' && !SLOT_WORDS.has(w)) fixed.add(w);
    }
  }
  return fixed;
}
const OPT_GROUP_GLOBAL = /\(([^()]*)\)/g;

/** Inside a highlighted example range: the word ranges that belong to the varying part of the lemma. */
export function variantWordRanges(text: string, range: { start: number; end: number }, lemma: string):
  { start: number; end: number }[] {
  if (!hasSpellingVariants(lemma)) return [];
  const fixed = fixedVariantWords(lemma);
  const out: { start: number; end: number }[] = [];
  const piece = text.slice(range.start, range.end);
  for (const m of piece.matchAll(/[\p{L}\p{N}_]+/gu)) {
    const w = m[0].toLowerCase();
    if (fixed.has(w) || SLOT_WORDS.has(w)) continue;
    const start = range.start + (m.index ?? 0);
    out.push({ start, end: start + m[0].length });
  }
  return out;
}

// C-1206-05 (decided 06.12.2026, D70 revised): THE spellings of a unit for identity comparisons - the same rule as the
// database identity (private.d10_identity_variant_info_v2), so the NAOB explanation filter, the meaning guard and the
// card identity read the notation alike. Supported notation (checked on the real entries, query 984):
//   - optional part in parentheses, attached letters «like(så)», «(i)mellom», «noe(n)», nested «(noe(n))»;
//   - optional separate word(s) «gå (under) seil», «(det er) godt», «(for noen)»;
//   - alternatives «[a|b]», and «a/b» inside a several-word unit, also inside parentheses «(ha/få)».
// An explanation in parentheses cannot make a false match: it only adds the unit without it (the real unit) and an
// unattested spelling with it. Not supported (kept as written, reported in `unsupported`): a comma or digits inside
// parentheses. More than 24 spellings: `complete = false` (the caller treats it as no match, with the reason).
export type UnitSpellings = { spellings: string[]; complete: boolean; unsupported: string[] };
export const MAX_UNIT_SPELLINGS = 24;

export function unitSpellings(lemma: unknown): UnitSpellings {
  const start = String(lemma ?? '').normalize('NFC').trim().replace(/^å\s+/i, '').toLowerCase()
    .replace(/\s*\/\s*/g, '/').replace(/\s+/g, ' ');
  const unsupported = [...start.matchAll(/\(([^()]*)\)/g)].map((m) => m[1]).filter((t) => /[,\d]/.test(t));
  const todo = [start];
  const done: string[] = [];
  let complete = true;
  while (todo.length && done.length < MAX_UNIT_SPELLINGS) {
    const s = todo.shift()!;
    const o = s.match(/\([^()]*\)/);
    const a = s.match(/\[[^\[\]]*\]/);
    const sl = /\S\s+\S/.test(s) ? s.match(/[\p{L}\p{N}_]+(?:\/[\p{L}\p{N}_]+)+/u) : null;
    const first = [o, a, sl].filter((m): m is RegExpMatchArray => m != null)
      .sort((x, y) => (x.index ?? 0) - (y.index ?? 0))[0];
    if (!first) {
      const clean = s.replace(/\s+/g, ' ').trim();
      if (clean && !done.includes(clean)) done.push(clean);
    } else {
      const at = first.index ?? 0;
      const before = s.slice(0, at);
      const after = s.slice(at + first[0].length);
      const branches = first === o ? [first[0].slice(1, -1), '']
        : first === a ? first[0].slice(1, -1).split('|') : first[0].split('/');
      for (const b of branches) todo.push(before + b.trim() + after);
    }
    if (todo.length > 96) { todo.length = 96; complete = false; }
  }
  if (todo.length) complete = false;
  return { spellings: done, complete, unsupported };
}
