// C-1117-22 (agreed 17.11.2026): ranks of one translation group (entity, language, type, Lexin entry, sense group)
// without ties. Kept apart from index.ts so it can be tested without Deno.

export type RankedRow = { id: string; translation: string; translation_rank: number | null };

const norm = (v: string) => String(v ?? '').toLowerCase().trim();

// the AI's order first; a variant the AI did not return comes AFTER its list (old rank, then id); 1..n, no ties
export function groupRanks(group: RankedRow[], ordered: string[]): Map<string, number> {
  const position = new Map<string, number>();
  (ordered ?? []).forEach((v, i) => { const k = norm(v); if (!position.has(k)) position.set(k, i); });
  const sorted = [...group].sort((a, b) =>
    (position.get(norm(a.translation)) ?? Number.MAX_SAFE_INTEGER) -
      (position.get(norm(b.translation)) ?? Number.MAX_SAFE_INTEGER) ||
    (a.translation_rank ?? 999) - (b.translation_rank ?? 999) || String(a.id).localeCompare(String(b.id)));
  return new Map(sorted.map((row, i) => [row.id, i + 1]));
}

// two rows of the group with the same rank
export function hasRankTies(group: RankedRow[]): boolean {
  const seen = new Set<number>();
  for (const r of group) {
    if (r.translation_rank == null) continue;
    if (seen.has(r.translation_rank)) return true;
    seen.add(r.translation_rank);
  }
  return false;
}
