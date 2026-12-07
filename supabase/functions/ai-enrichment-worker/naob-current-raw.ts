// C-1207-04 (decided 07.12.2026, review of the chain): the NAOB glosses published in a catalog row (raw_sources.glosses)
// came from some earlier snapshot. They are a generation basis only while the latest publication of their address
// still has them: same address, same anchor, same expression; the current text replaces the stored one. A gloss without
// address or anchor cannot be checked and is not a basis. The catalog row itself is not changed (published content
// stays). Pure (no imports), so the test runs the real context assembly in Node.
export type NaobCurrentRow = { naob_slug?: string | null; anchor_id?: string | null; expression_lemma?: string | null;
  gloss_text?: string | null; gloss_type?: string | null; context_label?: string | null };

const norm = (v: unknown) => String(v ?? '').normalize('NFC').toLowerCase().trim().replace(/\s+/g, ' ');

export function currentNaobRawSources(rawSources: any, currentRows: NaobCurrentRow[]): { raw_sources: any; kept: number; not_current: number } {
  const glosses = Array.isArray(rawSources?.glosses) ? rawSources.glosses : [];
  const byKey = new Map<string, NaobCurrentRow>();
  for (const row of currentRows ?? []) {
    if (row?.naob_slug && row?.anchor_id) byKey.set(`${row.naob_slug}|${row.anchor_id}|${norm(row.expression_lemma)}`, row);
  }
  const kept: any[] = [];
  let notCurrent = 0;
  for (const g of glosses) {
    const row = g?.slug && g?.anchor_id ? byKey.get(`${g.slug}|${g.anchor_id}|${norm(g.naob_form)}`) : undefined;
    if (!row) { notCurrent++; continue; }
    kept.push({ ...g, gloss: row.gloss_text ?? g.gloss, type: row.gloss_type ?? g.type,
      context: row.context_label ?? g.context ?? null });
  }
  return { raw_sources: { ...rawSources, glosses: kept, ...(notCurrent ? { naob_not_current: notCurrent } : {}) },
    kept: kept.length, not_current: notCurrent };
}
