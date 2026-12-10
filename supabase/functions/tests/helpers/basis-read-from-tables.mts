// C-1207-19 stage B: the worker reads the AI content of a card through d10_basis_read_v1('card_ai_content'); handler
// tests that fake the tables answer that read from the same fake tables (entity_translations / entity_examples of the
// fake `from`), so the old content the tests set up still reaches G7. Other reads answer with no rows.
export async function basisReadFromTables(from: (table: string) => any, args: any): Promise<{ data: any; error: null }> {
  const kind = args?.p_kind;
  if (kind === 'card_ai_content') {
    const tr = ((await from('entity_translations'))?.data ?? []) as any[];
    const ex = ((await from('entity_examples'))?.data ?? []) as any[];
    const ai = (r: any) => r.source === undefined || String(r.source).toLowerCase() === 'ai_fallback';
    const t = tr.filter(ai), x = ex.filter(ai);
    return { data: { kind, args: args.p_args, fp: 'fp-card_ai_content', rows: [{
      translations: t.map((r) => ({ id: r.id, language_code: r.language_code, translation: r.translation,
        translation_type: r.translation_type, translation_rank: r.translation_rank, enrichment_evidence: r.enrichment_evidence ?? null })),
      examples: x.map((r) => ({ id: r.id, language_code: r.language_code ?? 'nb', example_text: r.example_text, translation_uk: r.translation_uk,
        example_highlights: r.enrichment_evidence?.example_highlights ?? null })) }],
      meta: { translations: Object.fromEntries(t.map((r) => [r.id, r.updated_at ?? null])),
        examples: Object.fromEntries(x.map((r) => [r.id, { updated_at: r.updated_at ?? null, enrichment_evidence: r.enrichment_evidence ?? null }])) } },
      error: null };
  }
  if (kind === 'expression_row') return { data: { kind, fp: 'fp-' + kind, rows: [], meta: null }, error: null };
  return { data: { kind, fp: 'fp-' + kind, rows: kind === 'card_content' ? [{ translations: [], examples: [] }] : [], meta: null }, error: null };
}
