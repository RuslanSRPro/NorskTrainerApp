// supabase/functions/_shared/lexin-idiom-text.ts
// C-1218-31 (found by the check of 18.12.2026, holde 1873): how a Lexin idiom text (E-idi / N-idi) splits into the expression and
// its gloss. Used by lexin-enrichment-worker and its Russian fallback (d10-lexin-ru.ts), which both compare the expression with the
// card's lemma. Not used by source-senses.ts: its idiom text is part of stored addresses (see decisions/D124_audit.md).
// C-1218-31: the gloss is the bracketed group at the END only. An optional word in brackets INSIDE the expression stays part of it:
// «holde (et) øye med noen (vokte noen)» is «holde øye med noen» (or «holde et øye med noen»), gloss «vokte noen». Before, the text
// was cut at the first bracket - «holde» - which equals the lemma of the word card: the translation of the expression was stored as a
// translation of the word (holde 1873: «тримати під наглядом, пильнувати»), and the expression card could not find its own.
// C-1218-32 (audit of 922 Lexin idioms, 18.12): brackets are read by depth. The gloss is the LAST top-level bracket group when it ends
// the text - with its own nested brackets («kjøpe katta i sekken (kjøpe noe og bli lurt (fordi man ...))»); a final group that holds
// only placeholder words («se mørkt på (noe)», «(seg)») is an optional part of the expression, not a gloss. Every other top-level
// group of the expression is optional, also inside a word («stopp(er)»): the variants are all its combinations (at most 16).
const PLACEHOLDER = new Set(['noe', 'noen', 'seg', 'sin', 'sitt', 'sine', 'en', 'et', 'ei', 'det', 'den', 'de', 'man', 'meg', 'deg',
  'oss', 'dere', 'ham', 'han', 'henne', 'hun', 'dem', 'sg', 'ngn', 'ngt', 'noens', 'sin/sitt/sine']);
type Group = { start: number; end: number };   // positions of «(» and «)»
function topGroups(t: string): Group[] {
  const out: Group[] = []; let depth = 0, start = -1;
  for (let i = 0; i < t.length; i++) {
    if (t[i] === '(') { if (depth === 0) start = i; depth++; }
    else if (t[i] === ')') { if (depth === 0) continue; depth--; if (depth === 0) out.push({ start, end: i }); }   // a stray «)» is ignored
  }
  return out;
}
// C-1218-32: Lexin sometimes misses the final «)» («få (noe) i havn (fullføre (noe) (på en god måte)»): the missing brackets are
// closed at the end. Before, such a text was cut at its first bracket - «få», the lemma of a word card (the holde class again).
function balanced(t: string): string {
  let depth = 0;
  for (const ch of t) { if (ch === '(') depth++; else if (ch === ')' && depth > 0) depth--; }
  return t + ')'.repeat(depth);
}
const placeholderOnly = (inner: string) => { const w = inner.trim().toLowerCase().split(/\s+/).filter(Boolean); return w.length > 0 && w.length <= 2 && w.every((x) => PLACEHOLDER.has(x)); };
const space = (s: string) => s.replace(/\s+/g, ' ').replace(/\s+([,.;:!?])/g, '$1').trim();

export function parseIdiomText(text: string): {
  expressionText: string;
  expressionVariants: string[];
  gloss: string | null;
  glossTerms: string[];
} {
  const t = balanced(text.trim());
  const groups = topGroups(t);
  let body = t, gloss: string | null = null, optional: Group[] = groups;
  const last = groups[groups.length - 1];
  if (last && !t.slice(last.end + 1).trim() && t.slice(0, last.start).trim() && !placeholderOnly(t.slice(last.start + 1, last.end))) {
    gloss = t.slice(last.start + 1, last.end).trim() || null; body = t.slice(0, last.start).trimEnd(); optional = groups.slice(0, -1);
  }
  // every combination of the optional groups: removed or kept without its brackets
  const combos: string[] = [];
  const k = Math.min(optional.length, 4);
  for (let mask = 0; mask < (1 << k); mask++) {
    let out = '', at = 0;
    optional.forEach((g, i) => {
      out += body.slice(at, g.start);
      const keep = i < k ? (mask >> i) & 1 : 0;
      if (keep) out += body.slice(g.start + 1, g.end);
      at = g.end + 1;
    });
    out += body.slice(at);
    combos.push(space(out));
  }
  const expressionVariants = [...new Set(combos.filter(Boolean))];
  const glossTerms = (gloss ?? '').split(/[,;]/).map((x) => x.trim()).filter(Boolean);
  return { expressionText: expressionVariants[0] ?? space(body), expressionVariants, gloss, glossTerms };
}
