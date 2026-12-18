// supabase/functions/_shared/lexin-idiom-text.ts
// C-1218-31 (found by the check of 18.12.2026, holde 1873): how a Lexin idiom text (E-idi / N-idi) splits into the expression and
// its gloss. Used by lexin-enrichment-worker and its Russian fallback (d10-lexin-ru.ts), which both compare the expression with the
// card's lemma. Not used by source-senses.ts: its idiom text is part of stored addresses (see decisions/D124_audit.md).
// C-1218-31: the gloss is the bracketed group at the END only. An optional word in brackets INSIDE the expression stays part of it:
// «holde (et) øye med noen (vokte noen)» is «holde øye med noen» (or «holde et øye med noen»), gloss «vokte noen». Before, the text
// was cut at the first bracket - «holde» - which equals the lemma of the word card: the translation of the expression was stored as a
// translation of the word (holde 1873: «тримати під наглядом, пильнувати»), and the expression card could not find its own.
export function parseIdiomText(text: string): {
  expressionText: string;
  expressionVariants: string[];
  gloss: string | null;
  glossTerms: string[];
} {
  const t = text.trim();
  const tail = t.match(/^(.*?)\s*\(([^()]*)\)\s*$/s);
  let body = t, gloss: string | null = null;
  if (tail && tail[1].trim()) { body = tail[1].trim(); gloss = tail[2].trim(); }
  else if (t.includes('(') && !/\)/.test(t.slice(t.indexOf('(')))) { body = t.slice(0, t.indexOf('(')).trim(); gloss = t.slice(t.indexOf('(') + 1).trim(); }
  const space = (s: string) => s.replace(/\s+/g, ' ').trim();
  const without = space(body.replace(/\s*\([^()]*\)/g, ' '));
  const withOptional = space(body.replace(/\(([^()]*)\)/g, '$1'));
  const expressionVariants = [...new Set([without, withOptional].filter(Boolean))];
  const glossTerms = (gloss ?? '').split(/[,;]/).map((x) => x.trim()).filter(Boolean);
  return { expressionText: without, expressionVariants, gloss, glossTerms };
}
