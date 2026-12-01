export function isEmptyAnswerRefusal(detail: unknown): boolean {
  if (typeof detail !== 'string') return false;
  try { const d=JSON.parse(detail); return d?.code==='AI_NO_TRANSLATION_RETURNED' && typeof d?.refusal?.code==='string' && Boolean(d.refusal.code); }
  catch { return false; }
}
export function removeSupersededTranslationReview(items: Array<Record<string, any>>, problem: Record<string, any>): void {
  if (problem.reason!=='ai_rejected' || !problem.lexeme_id || !isEmptyAnswerRefusal(problem.detail)) return;
  for(let i=items.length-1;i>=0;i--) if(items[i].lexeme_id===problem.lexeme_id && items[i].code==='TRANSLATION_REVIEW') items.splice(i,1);
}
