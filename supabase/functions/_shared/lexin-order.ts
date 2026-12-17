// supabase/functions/_shared/lexin-order.ts
// C-1216-18 (D113): the order of the Lexin translations inside one sense (entry + sense group) is a decision about its
// variants. A refresh that brings the same variants keeps the decision; before, every refresh put the raw order back, so
// a technical failure of the next step - or another answer of the model - changed the main translation of an unchanged card
// and hid its example.

/** C-1218-03: the variants that name another meaning than the explanation of their own Lexin entry go after the others; the order
 *  is otherwise kept. A synonym that sounds better moves nothing: the model only says which variants do NOT fit, the code places
 *  them. Nothing moves when no variant, or every variant, is named. */
export function fittingFirst(ordered: string[], otherSense: unknown): string[] {
  const no = new Set((Array.isArray(otherSense) ? otherSense : []).map(norm));
  const fits = ordered.filter((v) => !no.has(norm(v)));
  return fits.length === 0 || fits.length === ordered.length ? ordered : [...fits, ...ordered.filter((v) => no.has(norm(v)))];
}

/** The version of the order decision; a new one (another prompt) asks for every group again, the old order stays until then. */
export const REORDER_RUN_ID = 'aspect-reorder-v4-2026-12-17';

type Row = Record<string, any>;
const norm = (v: unknown) => String(v ?? '').toLowerCase().trim();
const groupKey = (r: Row) => [r.lexeme_id ?? '', r.expression_id ?? '', r.language_code, r.translation_type, r.source_entry_id ?? '', r.sense_rank ?? 1].join('|');
const groups = (rows: Row[]) => { const m = new Map<string, Row[]>(); for (const r of rows) m.set(groupKey(r), [...(m.get(groupKey(r)) ?? []), r]); return m; };

/** fresh: the rows of this refresh (raw order); previous: the stored Lexin rows of the same card. */
export function carryLexinOrder(fresh: Row[], previous: Row[]): { rows: Row[]; kept: number } {
  const old = groups(previous); let kept = 0;
  const rows = [...groups(fresh).entries()].flatMap(([key, group]) => {
    const before = old.get(key) ?? [];
    const by = new Map(before.map((r) => [norm(r.translation), r]));
    const ranks = new Set(before.map((r) => Number(r.translation_rank)));
    const same = before.length === group.length && by.size === group.length && group.every((r) => by.has(norm(r.translation))) &&
      ranks.size === group.length && group.every((_, i) => ranks.has(i + 1));
    if (same) kept++;
    return group.map((r) => {
      const p = by.get(norm(r.translation));
      if (!p) return r;
      // the canonical text depends on the row's own text only; the canonicalization step still decides it again
      const own = p.translation === r.translation
        ? { canonical_translation: p.canonical_translation ?? null, canonicalization_metadata: p.canonicalization_metadata ?? null } : {};
      if (!same) return { ...r, ...own };
      const current = before.every((x) => x.aspect_reorder_run === REORDER_RUN_ID);
      return { ...r, ...own, translation_rank: p.translation_rank,
        ...(current ? { aspect_reorder_run: p.aspect_reorder_run, aspect_reorder_note: p.aspect_reorder_note ?? null } : {}) };
    });
  });
  return { rows, kept };
}
