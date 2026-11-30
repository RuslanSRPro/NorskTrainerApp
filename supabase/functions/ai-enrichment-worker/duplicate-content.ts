// C-1129 M179: hidden content is only a proposal for the existing G7 review.
// No source identity, approval, or dictionary rank is inherited by the main card.
import { selectOldPairs } from './main-sense-plan.ts';
import { oldAiExamplePair } from './card-example-need.ts';

export type DuplicateContent = { lexeme_id: string; proof: { ok?: boolean; rule?: string };
  translations?: any[]; examples?: any[] };
export async function duplicateContent(db: any, candidate: { id: string; kind: string }): Promise<DuplicateContent[]> {
  const { data, error } = await db.rpc('d10_duplicate_content_candidates_v2',
    { p_entity_id: candidate.id, p_kind: candidate.kind });
  // Optional salvage must never prevent the ordinary generation path.
  if (error || !Array.isArray(data)) return [];
  return data.filter((x: any) => x?.proof?.ok === true && x.proof.rule !== 'R4' && typeof x.lexeme_id === 'string');
}
export function duplicateTranslationProposal(inventories: DuplicateContent[], ref: (r: any) => string | null) {
  for (const x of inventories) {
    const rows = (x.translations ?? []).filter((r: any) => ['ai_fallback', 'lexin', 'manual'].includes(String(r.source).toLowerCase()) &&
      ['primary', 'expression_primary'].includes(r.translation_type) && String(r.translation ?? '').trim());
    // Never pair two languages from different aliases, entries, or publication methods.
    const groups = new Map<string, any[]>();
    for (const row of rows) {
      const key = [row.lexeme_id ?? '', row.expression_id ?? '', row.source, row.source_entry_id ?? ''].join(':');
      groups.set(key, [...(groups.get(key) ?? []), row]);
    }
    for (const rows of groups.values()) {
      const rank = (a: any, b: any) => Number(a.translation_rank ?? 999) - Number(b.translation_rank ?? 999) || String(a.id).localeCompare(String(b.id));
      const pair = selectOldPairs(rows.filter(r => r.language_code === 'uk').sort(rank), rows.filter(r => r.language_code === 'en').sort(rank), ref);
      if (pair) return { ...pair, borrowedFrom: x.lexeme_id };
    }
  }
  return null;
}
export function duplicateExampleProposal(inventories: DuplicateContent[]) {
  for (const x of inventories) {
    for (const row of x.examples ?? []) {
      if (row.language_code !== 'nb') continue;
      const pair = oldAiExamplePair(row);
      if (pair) return { ...pair, stored: { id: String(row.id), updatedAt: String(row.updated_at) }, borrowedFrom: x.lexeme_id };
    }
  }
  return null;
}

