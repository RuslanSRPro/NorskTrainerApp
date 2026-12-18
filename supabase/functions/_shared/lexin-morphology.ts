// supabase/functions/_shared/lexin-morphology.ts
// C-1218-28 (D124-a2.2 step 1, moved from point 7 by the user 18.12.2026): the gender of a Lexin noun entry, from the entry's own
// inflection text (E-mor / N-mor), with the basis it was read from. Only what the text shows:
//   article        «en (ei) vise visen …» -> m/f; «et lys lyset …» -> n; «ei …» -> f (a variant in brackets is added)
//   definite_form  no article: the definite singular, the first form that is not the lemma itself («klovnen klovner …» -> m,
//                  «-laget -lag …» -> n, «-stikken (el -stikka) …» -> m/f); its ending: -et n, -a f, -en m; variants «(el …)» added.
//   none           only plural forms («-pengene»), no inflection text, or an ending that proves nothing -> null (the candidate
//                  waits; the gate asks for a gender for nouns only).
// Nothing is guessed from the lemma alone or from the Ukrainian / English side.

export type LexinGender = { gender: string | null; basis: 'article' | 'definite_form' | null };
const ART: Record<string, string> = { en: 'm', ei: 'f', et: 'n' };
const ORDER = ['m', 'f', 'n'];
const join = (s: Set<string>) => ORDER.filter((g) => s.has(g)).join('/') || null;

function byEnding(form: string): string | null {
  const w = form.replace(/^-/, '').toLowerCase();
  if (!w || w.endsWith('ene') || w.endsWith('ane')) return null;   // a definite plural proves no gender
  if (w.endsWith('et')) return 'n';
  if (w.endsWith('a')) return 'f';
  if (w.endsWith('en')) return 'm';
  return null;
}

export function lexinGender(morText: string | null | undefined, lemma?: string | null): LexinGender {
  const text = String(morText ?? '').replace(/\u00a0/g, ' ').trim();
  if (!text) return { gender: null, basis: null };
  const lem = String(lemma ?? '').trim().toLowerCase();
  const art = new Set<string>(), def = new Set<string>();
  for (const part of text.split('|').map((p) => p.trim()).filter(Boolean)) {
    const a = part.match(/^(en|ei|et)\b(?:\s*\((en|ei|et)\))?/i);
    if (a) { art.add(ART[a[1].toLowerCase()]); if (a[2]) art.add(ART[a[2].toLowerCase()]); continue; }
    // no article: the first form that is not the lemma, with the variants «(el X)» / «(X)» right after it
    const m = part.match(/^((?:-?[\p{L}]+))(\s*\((?:el\.?\s+)?[^)]*\))?\s*(.*)$/u);
    if (!m) continue;
    let form = m[1], variants = m[2] ?? '', rest = m[3] ?? '';
    if (lem && (form.toLowerCase() === lem || form.toLowerCase() === '-' + lem)) {
      const n = rest.match(/^((?:-?[\p{L}]+))(\s*\((?:el\.?\s+)?[^)]*\))?/u);
      if (!n) continue;
      form = n[1]; variants = n[2] ?? '';
    }
    const g = byEnding(form);
    if (!g) continue;
    def.add(g);
    for (const v of variants.replace(/[()]/g, ' ').replace(/\bel\.?\b/g, ' ').split(/[\s,]+/).filter(Boolean)) {
      const gv = byEnding(v); if (gv) def.add(gv);
    }
  }
  if (art.size) return { gender: join(art), basis: 'article' };
  if (def.size) return { gender: join(def), basis: 'definite_form' };
  return { gender: null, basis: null };
}
