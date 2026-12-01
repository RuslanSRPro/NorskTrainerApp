export function isEmptyAnswerRefusal(detail: unknown): boolean {
  if (typeof detail !== 'string') return false;
  try { const d=JSON.parse(detail); return d?.code==='AI_NO_TRANSLATION_RETURNED' && typeof d?.refusal?.code==='string' && Boolean(d.refusal.code); }
  catch { return false; }
}
export function removeSupersededTranslationReview(items: Array<Record<string, any>>, problem: Record<string, any>): void {
  if (problem.reason!=='ai_rejected' || !problem.lexeme_id || !isEmptyAnswerRefusal(problem.detail)) return;
  for(let i=items.length-1;i>=0;i--) if(items[i].lexeme_id===problem.lexeme_id && items[i].code==='TRANSLATION_REVIEW') items.splice(i,1);
}
// C-1201-08 (decided 01.12.2026): "final" (hopeless) items are hidden behind a checkbox in the app. The rule itself is
// on the server (public.d10_problem_is_final_v1, rows of get_job_problem_items_v2 carry is_final); here the gate items
// and the translation marks of get-job-status take the mark of their problem row. No row -> not final (visible).
export function markFinalReviewItems(items: Array<Record<string, any>>, problems: Array<Record<string, any>>): void {
  const gateReasons = new Set(['pos_unconfirmed', 'not_found', 'not_confirmed']);
  const finalGate = new Set<string>(); const finalCards = new Set<string>();
  for (const row of problems) {
    if (row?.is_final !== true) continue;
    if (gateReasons.has(String(row.reason)) && row.detail) finalGate.add(`${String(row.lemma ?? '').toLowerCase()}|${String(row.detail)}`);
    if (row.lexeme_id && row.reason !== 'example_reserve') finalCards.add(String(row.lexeme_id));
  }
  for (const item of items) {
    if (item.kind === 'problem') { item.final = item.final === true; continue; }
    if (item.kind === 'gate') item.final = finalGate.has(`${String(item.word ?? '').toLowerCase()}|${String(item.code ?? '')}`);
    else if (item.kind === 'translation') item.final = Boolean(item.lexeme_id) && finalCards.has(String(item.lexeme_id));
    else item.final = false;
  }
}
