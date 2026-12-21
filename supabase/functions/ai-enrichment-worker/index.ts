import { applyRetainedRetryTranslation, retainedRetryTranslation, type RetainedRetryTranslation } from './translation-review-policy.ts';
import { sourceFetch, sourceHandler, throwIfSourceDeferred } from '../_shared/source-request.ts';
import { reviewRefusalDetail } from './review-refusal-detail.ts';
import { latestExpressionCheck } from './expression-source-check.ts';
import { attachExampleSourceContext } from './example-source-context.ts';
import { assertCurrentExampleReview, highlightScopeEvidence } from './example-target.ts';
// C-1207-06 (A): a write uses only the translation pairs the review accepted
import { CONTENT_RULES_VERSION, acceptedTranslations, SHORT_EQUIVALENT_RULE, EXPLANATION_READING_RULE, EXAMPLE_SENTENCE_RULE, GENERATE_WORDING_RULE } from './translation-review-policy.ts';
import { acceptedExampleFields, withAcceptedExample, examplePairRejected, releaseRejectedExample, claimReleasedExampleRetry } from './accepted-example.ts';
import { usableExpressionCheck } from './source-check-state.ts';
import { naobArticlePage, naobSearchPage, lexinAnswer, lexinValue } from './source-page-recognition.ts';   // C-1207-19 stage B fix
import { basisReader, basisReaderFull, recordRead, applyRefreshed, guardFailureOf, type BasisRead, type BasisReadResult, type PublishVariant, type PublishContinuation } from './basis-manifest.ts';   // C-1207-19
import { generateHighlightRepairs, applyModelHighlightRepair, literalHighlightRepair, tidyHighlightAnswer } from './highlight-repair.ts';
import { ownExpressionSnapshot, unpinnedExpressionSnapshot } from './ordbokene-expression-context.ts';
import { publicationProofs, PUBLISHED_WITHOUT_EXPLANATION } from '../_shared/ai-review-binding.ts';
import { currentNaobRawSources } from './naob-current-raw.ts';
import { comparedArticleSlugs, needsNaobReferenceGlosses, naobExpressionReferences, sameNaobExpression, expressionContext, expressionEvidence, currentExpressionEvidence, expressionTranslationsPayload,
  expressionOneLanguagePayload, currentJobG7Translation } from './expression-quality.ts';
import { reviewedHighlights } from '../_shared/example-highlights.ts';
import { reviewExpressions, generateExpressions, EXPRESSION_GENERATION_MODEL } from './expression-ai.ts';
// C-1207-08: effort high for the risky expression groups, the time budget of the call, the review continuation
import type { ReviewBudget } from './expression-ai.ts';
import { isResidueRetryable } from '../_shared/d10-enrichment-residue-policy.ts';   // C-1211-01
import { cardKeepsRule } from '../_shared/card-wording.ts';   // C-1218-09
import { reviewWords, WORD_REVIEWER } from './word-review.ts';   // C-1218-08
import { withCallDeadline, requireCallTime, failureDeferral, isBudgetStop, GEMINI_MIN_START_MS } from './call-deadline.ts';   // C-1217-14
import { leaseStore, withAiLeases, WORK_LEASE_TTL_S, type Lease } from './ai-lease.ts';
import { expressionReviewRisk, reviewDeferral, deferredDecision, CALL_REVIEW_BUDGET_MS, CONTINUATION_CALL_BUDGET_MS, withRiskWindow, currentRiskWindowMaxMs } from './review-risk.ts';
// C-1207-09: the cost of every AI call of the request, written once at its end
import { parseAnswerJson } from './stress-marks.ts';
import { newAiUsageScope, withAiUsage, currentAiUsage, recordAiUsage, type AiUsageScope } from './ai-usage.ts';
import { continuationStore, continuationEnabled, canonicalJson, sha256Hex, type ContinuationStore } from './review-continuation.ts';
import { reserveReviews, verdictSaver, interimOf, saveRepair, continuationIdentityFor, resumeContinuation, settleContinuations, deferredItemError, rememberedRefusal, repeatedRefusal, confirmBeforePublish, publishBlockedError, guardDeferredError, afterGuardFailure, rememberExampleRefusal, rememberOldExampleRefusal, rememberedOldExampleRefusal, hasLiveContinuation, type KeptReview } from './review-continuation-flow.ts';
import { g7FeedbackFor } from './refused-translations.ts';   // C-1207-11
import { bindingKey, bindingOf, compareEntries, lexinEntriesOf, selectedSense, verdictsByCode, type BindingQuestion, type EntryVerdict } from './lexin-entry-binding.ts';   // C-1216-05
import { blindEvidence, blindInput, conflictOfReview, englishForExample, RETAINED_ENGLISH_CONSTRAINT, RETAINED_PAIR_CONSTRAINT, withoutConflictingEnglish } from './retained-english.ts';   // C-1216-02 (R-EN)
// C-1215-02: one memory of verdicts per job for words and expressions; technical failures are never verdicts
import { jobPublicationOf, withJobPublication, publishedInJob, exampleVerdictOf, technicalAiFailure } from './job-verdict.ts';
// C-1206-07: the request really sent to the generator is recorded with the refusal; protocol errors of the review
import { generationRequestRecord, type GenerationRequestRecord } from './generation-request.ts';
import { OPENAI_WORD_MODEL } from './openai-json.ts';
import { AI_REVIEW_PROTOCOL_ERROR } from './review-protocol.ts';
import { refusalEntry, AiRefusalError, recordGeneration } from './refusal-entry.ts';   // C-1206-07b
// D10 10.11.2026 (agreed): the retry of a WORD goes to OpenAI (generation + review), as expressions
import { generateWordsOpenAI } from './openai-json.ts';
// C-1117-26: a Lexin entry is a source of a card only when it is bound to that card (R8/R9)
import { naobOwnText } from '../_shared/naob-own-text.ts';
import { boundNaobSource, naobBindingFromRpc, ownLexinEntries } from './homograph-scope.ts';
import type { ReviewInput, SubArticleUsage } from './pos-sense-guard.ts';
import { cardTranslationFromBasis, fallbackTranslationBasis, withCardTranslation } from './card-translation-anchor.ts';

async function reviewAll(inputs: ReviewInput[], accepted?: (ref: number, evidence: Record<string, unknown>) => void,
  rejected?: (ref: number, evidence: Record<string, unknown>) => void, wordProvider: 'gemini' | 'openai' = WORD_REVIEWER,
  // C-1207-08: the deadline of the outer call and the parallel limit of the high reviews (expressions only)
  budget: ReviewBudget = {}) {
  const expressions = inputs.filter(x => JSON.parse(x.context).basis === 'expression');
  const words = inputs.filter(x => JSON.parse(x.context).basis !== 'expression');
  const refusals = new Map<number, Record<string, unknown>>();
  const refuse = (ref: number, evidence: Record<string, unknown>) => { refusals.set(ref, evidence); rejected?.(ref, evidence); };
  // C-1217-14: every verdict goes to the caller the moment it arrives; a refusal that is judged once more below is provisional
  const isWord = (ref: number) => words.some(x => x.ref === ref);
  const original = new Map(inputs.map(x => [x.ref, x]));
  const inner: ReviewBudget = { ...budget, onVerdict: budget.onVerdict && ((ref, d, e) => budget.onVerdict!(ref, d, e,
    blindInput(original.get(ref)!, d, e, isWord(ref) ? wordProvider : 'openai') !== null)) };
  // a provisional refusal of an earlier call: its first review is not paid again
  const known = new Map([...(budget.interim ?? [])].filter(([ref, i]) => original.has(ref) &&
    blindInput(original.get(ref)!, i.decision, i.evidence, isWord(ref) ? wordProvider : 'openai') !== null));
  for (const [ref, i] of known) refuse(ref, i.evidence);
  const results = await Promise.all([wordReview(words.filter(x => !known.has(x.ref)), accepted, refuse, inner),
    reviewExpressions(expressions.filter(x => !known.has(x.ref)), accepted, refuse, undefined, inner)]);
  const decisions = new Map<number, string | null>(results.flatMap(x => [...x]));
  for (const [ref, i] of known) decisions.set(ref, i.decision);
  await reviewWithoutEnglish(inputs, decisions, refusals, wordProvider, accepted, rejected, budget);
  return decisions;
}

// the words of one call, every verdict reported the moment it arrives
async function wordReview(words: ReviewInput[], accepted: ((ref: number, evidence: Record<string, unknown>) => void) | undefined,
  rejected: ((ref: number, evidence: Record<string, unknown>) => void) | undefined, budget: ReviewBudget) {
  // C-1218-08: one reviewer for every word (word-review.ts)
  return await reviewWords(words, accepted, rejected, budget.onVerdict);
}

// C-1216-03 (R-EN): a Ukrainian refused together with a Lexin English of another sense gets ONE review without that English
// (see blindInput). A failure of this call is no verdict: the item is deferred like after any failed review.
async function reviewWithoutEnglish(inputs: ReviewInput[], decisions: Map<number, string | null>, refusals: Map<number, Record<string, unknown>>,
  wordProvider: string, accepted: ((ref: number, evidence: Record<string, unknown>) => void) | undefined,
  rejected: ((ref: number, evidence: Record<string, unknown>) => void) | undefined, budget: ReviewBudget): Promise<void> {
  const isExpression = (x: ReviewInput) => JSON.parse(x.context).basis === 'expression';
  const blind = inputs.flatMap((x) => blindInput(x, decisions.get(x.ref), refusals.get(x.ref), isExpression(x) ? 'openai' : wordProvider) ?? []);
  if (!blind.length) return;
  const original = new Map(inputs.map((x) => [x.ref, x]));
  const take = (ok: boolean, to: typeof accepted) => (ref: number, evidence: Record<string, unknown>) =>
    to?.(ref, blindEvidence(original.get(ref)!, evidence, refusals.get(ref), ok));
  const own: ReviewBudget = { ...budget, interim: undefined, onVerdict: budget.onVerdict && ((ref, d, e) =>
    budget.onVerdict!(ref, d, blindEvidence(original.get(ref)!, e, refusals.get(ref), d === null))) };   // C-1217-14: final
  const part = async (group: ReviewInput[], run: (group: ReviewInput[]) => Promise<Map<number, string | null>>) => {
    if (!group.length) return;
    try { for (const [ref, d] of await run(group)) decisions.set(ref, d); }
    catch (e) { throwIfSourceDeferred();
      for (const x of group) decisions.set(x.ref, failureDeferral(e, `review without the English failed: ${safeStringify(e).slice(0, 200)}`)); }
  };
  await Promise.all([
    part(blind.filter((x) => !isExpression(x)), (g) => wordReview(g, take(true, accepted), take(false, rejected), own)),
    part(blind.filter(isExpression), (g) => reviewExpressions(g, take(true, accepted), take(false, rejected), undefined, own))]);
}

// C-1207-08: the reviewer of the written content with its effort (was always 'gpt-6-luna')
const reviewerLabel = (review: unknown) => {
  const r: any = review ?? {};
  return typeof r.model === 'string' ? `${r.model}${typeof r.effort === 'string' ? '/' + r.effort : ''}` : 'gpt-6-luna';
};
// Preserve accepted text if repair or its independent review fails.
// C-1123-16: failures (optional) gets, per ref not repaired, what was tried and why it failed - diagnostics only.
async function repairAcceptedHighlights(inputs: ReviewInput[], failures?: Map<number, Record<string, unknown>>,
  firstReview: (ref: number) => unknown = () => null) {   // never part of the input: the reviewer must not see an earlier approval
  const accepted = new Map<number, { answer: any; review: any }>();
  if (!inputs.length) return accepted;
  const trace = new Map<number, Record<string, unknown>>(inputs.map(i => [i.ref, { at: new Date().toISOString() }]));
  const note = (ref: number, key: string, value: unknown) => { const t = trace.get(ref); if (t) t[key] = value; };
  // C-1207-06 (D): a refused repair keeps the reviewer's own reason and the highlight checks (was: decision code only)
  // C-1218-02 (være god og gøy): the same sentences were accepted a moment ago; the repair changes only the highlights. A second
  // opinion about the example («var is not supported») does not take back the first one when the new highlights are right.
  const fixedHighlights = (input: ReviewInput, decision: unknown, review: any) => {
    if (review?.highlight_review?.status !== 'accepted') return null;
    if (decision === null) return review;
    const first: any = firstReview(input.ref);
    if (!first || !EXAMPLE_ONLY_REASONS.has(String(decision)) || review.highlight_checks?.nb !== true || review.highlight_checks?.uk !== true) return null;
    return { ...first, highlight_review: review.highlight_review, highlight_checks: review.highlight_checks,
      highlight_repair_note: { example_judged_again: String(decision), reason: String(review.reason ?? '').slice(0, 400) },
      approved_proposal: { ...first.approved_proposal, answer: JSON.parse(JSON.stringify(input.answer)) } };
  };
  const reviewNote = (decision: unknown, review: any) => ({
    decision: typeof decision === 'string' ? decision.slice(0, 300) : decision === null ? 'accepted' : null,
    review_reason: typeof review?.reason === 'string' ? review.reason.slice(0, 600) : null,
    highlight_checks: review?.highlight_checks ?? null,
    highlight: review?.highlight_review ? { status: review.highlight_review.status, reason: review.highlight_review.reason,
      diagnostic: review.highlight_review.diagnostic ?? null } : null });
  try {
    // Cheap structural candidates still require the same independent semantic review.
    const structural:ReviewInput[]=[];
    for(const input of inputs)try {structural.push({...input,answer:literalHighlightRepair(input.answer)});}catch (e) { throwIfSourceDeferred(); /* model repair below */
      note(input.ref, 'literal', { skipped: e instanceof Error ? e.message.slice(0, 200) : String(e).slice(0, 200) }); }
    if(structural.length) {
      const evidence=new Map<number,any>();
      const decisions=await reviewAll(structural,(ref,review)=>evidence.set(ref,review),(ref,review)=>evidence.set(ref,review),'openai',{riskReview:false});
      for(const input of structural){ const fixed=fixedHighlights(input,decisions.get(input.ref),evidence.get(input.ref));
        if(fixed)accepted.set(input.ref,{answer:input.answer,review:fixed});
        else note(input.ref, 'literal', { proposed_nb: input.answer?.example_highlights_nb ?? null,
          proposed_uk: input.answer?.example_highlights_uk ?? null, ...reviewNote(decisions.get(input.ref), evidence.get(input.ref)) }); }
    }
    const remaining=inputs.filter(i=>!accepted.has(i.ref));
    if(!remaining.length)return accepted;
    const repairs = await generateHighlightRepairs(remaining.map(i => ({
      ref: i.ref, lemma: i.lemma, pos: i.pos, context: JSON.parse(i.context),
      highlight_scope: highlightScopeEvidence(i),
      example_nb: i.answer?.example_nb, example_translation_ua: i.answer?.example_translation_ua,
    })));
    const proposed: ReviewInput[] = [];
    for (const input of remaining) {
      try {
        const repair = repairs.get(input.ref);
        // C-1123-17: a joined fragment of the model repair is split once by the literal alignment
        if (repair) proposed.push({ ...input, answer: applyModelHighlightRepair(input.answer, repair) });
        else note(input.ref, 'model', { skipped: 'no_repair_proposal' });
      } catch (e) { throwIfSourceDeferred(); /* keep accepted text with pending highlights */
        note(input.ref, 'model', { skipped: e instanceof Error ? e.message.slice(0, 200) : String(e).slice(0, 200),
          proposal: repairs.get(input.ref) ?? null }); }
    }
    const evidence = new Map<number, any>();
    const decisions = await reviewAll(proposed, (ref, review) => evidence.set(ref, review), (ref, review) => evidence.set(ref, review), 'openai',
      { riskReview: false });   // C-1207-08: the translations were accepted already; only the highlights change
    for (const input of proposed) {
      const review = evidence.get(input.ref);
      const fixed = fixedHighlights(input, decisions.get(input.ref), review);
      if (fixed) {
        accepted.set(input.ref, { answer: input.answer, review: fixed });
      } else note(input.ref, 'model', { proposed_nb: input.answer?.example_highlights_nb ?? null,
        proposed_uk: input.answer?.example_highlights_uk ?? null, ...reviewNote(decisions.get(input.ref), review) });
    }
  } catch (error) { throwIfSourceDeferred();
    // C-1217-14: not started for lack of time is not a failed repair - the card waits with its saved verdict
    if (isBudgetStop(error)) for (const input of inputs) if (!accepted.has(input.ref)) note(input.ref, 'not_started', true);
    console.warn('highlight repair remains pending', error instanceof Error ? error.message : String(error));
    for (const input of inputs) if (!accepted.has(input.ref))
      note(input.ref, 'error', error instanceof Error ? error.message.slice(0, 300) : String(error).slice(0, 300));
  }
  if (failures) for (const [ref, t] of trace) if (!accepted.has(ref)) failures.set(ref, t);
  return accepted;
}
// C-1217-14: the repair of reviewed content whose verdict is kept (own). A repair finished in an earlier call is used again, a
// finished one is saved with the verdict at once; one that was not started for lack of time is reported in later.
async function repairKeptHighlights(inputs: ReviewInput[], own: (ref: number) => KeptReview | undefined, ctx: { store: ContinuationStore; claimToken: string } | undefined,
  failures: Map<number, Record<string, unknown>>, reviewOf: (ref: number) => unknown): Promise<{ repaired: Map<number, { answer: any; review: any }>; later: Set<number> }> {
  const repaired = new Map<number, { answer: any; review: any }>(), later = new Set<number>();
  const open = inputs.filter(({ ref }) => {
    const r = own(ref)?.repair;
    if (r?.answer) repaired.set(ref, { answer: r.answer, review: r.review }); else if (r?.trace) failures.set(ref, r.trace);
    return !r;
  });
  const traces = new Map<number, Record<string, unknown>>();
  const done = await repairAcceptedHighlights(open, traces, reviewOf);
  for (const { ref } of open) {
    const fixed = done.get(ref), trace = traces.get(ref), k = own(ref);
    if (!fixed && trace?.not_started && k) { later.add(ref); continue; }
    if (fixed) repaired.set(ref, fixed); else if (trace) failures.set(ref, trace);
    // a failed call (error) is no result; it is tried again when the publication has to be repeated
    if (k && ctx && (fixed || (trace && !trace.error))) await saveRepair(ctx.store, ctx.claimToken, k, reviewOf(ref), fixed ?? { trace });
  }
  return { repaired, later };
}
const repairLater = () => deferredDecision('budget', 'the highlight repair was not started, too little time left in this call; the verdict is kept');
// C-1123-16: the repair trace goes into the kept review (read only by reviewedHighlights -> pending_reason)
function withRepairTrace(review: any, trace: Record<string, unknown> | undefined) {
  if (!trace || !review?.highlight_review) return review;
  return { ...review, highlight_review: { ...review.highlight_review, repair: trace } };
}
import { norwegianExample, translatedNorwegianExample, createAiExampleBinding } from '../_shared/example-evidence.ts';
import { QUALITY_VERSION, REVIEW_POLICY_VERSION, loadSelectedContext, buildEnrichmentEvidence,
  noArticleBlocker, noArticleContext, isNoArticleContext, selectedArticle,
  ARTICLE_WITHOUT_EXPLANATION, answerSenseRefs, twoTranslationsAllowed, secondTranslationPossible,
  blockingUndecidedLabels, previousMainSenseSkip, senseDiagnosticLine, normalizeSenseAnswer, singleAddressedExplanation, basisSenses,
  noTranslationReturned } from './pos-sense-guard.ts';
import { planKeptPairs, mainSenseRecord, selectOldPairs, singleReviewCandidate } from './main-sense-plan.ts';
import { exampleNeed, cardSenseCheck, isVerdict, oldAiExamplePair, type ExampleNeed } from './card-example-need.ts';
// C-1117-19: the sentence no longer chooses the card's main sense (flag + prompt rule)
import { MAIN_SENSE_RULE_WORD, MAIN_SENSE_BY_SENTENCE_ENABLED, HIGHLIGHT_RULE, APPROXIMATE_PATH_RULE } from './main-sense-rules.ts';
// D10 26.10.2026: source cascade for an article without an explanation
import { basePos as sharedBasePos } from '../_shared/part-of-speech.ts';
import { NORWEGIAN_POS, lexinPosExcerpt, selectNaobSenses, wiktionaryPosExcerpt,
  chooseFallbackSource, type FallbackChoice, type CascadeStep } from './source-cascade.ts';
import { loadNaobArticles } from '../naob-forms-worker/index.ts';
// D10 27.10.2026 (agreed): homograph cards must not share an AI translation
import { HOMOGRAPH_SAME_TRANSLATION, homographConstraint, mergeSiblings, sameAsSibling,
  withHomographConstraint, hasClarification, homographRetryFeedback, type SiblingCard } from './homograph-translation-guard.ts';
import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { aiContextReviewCode } from '../_shared/d10-review-decisions.ts';
import { withNaobNodeExamples } from './naob-node-examples.ts';   // C-1216-16
import { retireReasonOf, G7_DOUBLE_REFUSAL, basisContinuityOf, basisFactRequests, basisLossText, senseNotProven, wordSenseMoved, type BasisContinuity, type NaobBasisFacts } from './retire-policy.ts';   // C-1201-07, C-1207-11..13
import { naobIdentityOf } from '../_shared/naob-article-identity.ts';   // C-1207-14
// D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1): Russian Lexin hint for "≈" translations.
import { cardPosForLexin, lexinNodes, lexinUrl, russianHint, LEXIN_RU_LANG } from '../_shared/d10-lexin-ru.ts';
// D10 27.10.2026 (agreed): two-gender nouns in AI examples
import { applyGenderAlternatives, genderHighlights, genderAlternativeLabels, genderRuleFromForms,
  type GenderRule, type V2FormRow } from '../_shared/d10-example-gender.ts';

// ============================================================================
// ai-enrichment-worker (v6 — + per-kind MAX_TRANSLATION_VARIANTS)
//
// ФИКС (onConflict, 15.07.2026): entity_translations_unique был удалён в
// сессии 11.07.2026 (замена на entity_translations_unique_with_entry, см.
// session_handoff п.12.2.3) — новый индекс включает source_entry_id (7
// колонок), старый onConflict в этом воркере указывал 6 колонок без него.
// Postgres требует ТОЧНОГО совпадения набора колонок с существующим
// уникальным индексом — при несовпадении upsert падает с 42P10 "there is
// no unique or exclusion constraint matching the ON CONFLICT specification".
//
// Последствие было хуже, чем "не пишет": writeTranslations сначала
// удаляет старые AI-строки (delete), и только потом пытается вставить
// новые (upsert). Delete проходил, upsert падал — то есть КАЖДЫЙ вызов
// этого воркера с 11.07.2026 удалял существующие AI-переводы и не мог
// записать новые взамен. Ошибка не терялась молча (writeErrors
// записывается в write_errors), но job-enrichment-batch-worker считает
// успех по processed_count и внутрь write_errors не заглядывает — то
// есть цепочка выше видела "success", хотя данные были потеряны.
//
// Подтверждено: entity_translations_unique_with_entry имеет
// NULLS NOT DISTINCT — это и делает исправленный onConflict рабочим для
// AI-записей, у которых source_entry_id всегда null (AI не относится к
// конкретной словарной статье): без NULLS NOT DISTINCT такие строки
// никогда бы не считались конфликтующими друг с другом.
//
// ФИКС (ref integrity, 15.07.2026): сопоставление ответа батч-запроса
// Gemini с исходными кандидатами шло по числовому полю "ref", которое
// ДОЛЖНА была дословно скопировать модель. Ничем, кроме этого числа, оно
// не подтверждалось — в выходной JSON-схеме не было леммы, и сверить
// "ai" с "p.candidate" было невозможно. Один сдвиг нумерации у модели на
// одном элементе батча — и весь хвост записывается на чужие лексемы.
// Ровно та же архитектурная ошибка ("доверие внешнему источнику в
// вопросе идентичности без проверки"), которая привела к порче
// Lexin-переводов через fuzzy-подмес (см. lexin-enrichment-worker v4).
//
// Фикс: "lemma" добавлена в выходную JSON-схему батча; перед записью
// ответ сверяется с леммой исходного кандидата (normalizeKey). При
// несовпадении — элемент НЕ записывается, идёт в errors с явной причиной
// "ref_lemma_mismatch"; повторный батч-запрос не делается, элемент
// просто теряется на этом проходе и будет подхвачен следующим
// job-completion-auditor.heal (как и любой другой "not fully processed"
// кандидат). Также убрана фраза промпта "return your best guess, even if
// uncertain" — она поощряла модель заполнять все слоты вместо честного
// null/[], что косвенно повышало риск скрытого сдвига нумерации.
//
// ФИКС (NAOB-context + POS-mismatch guard, 15.08.2026): найдено на живых
// данных (batch job 13ae6d23, 15.08.2026) — AI-переводчик получал только
// голое "POS: noun/verb/..." в промпте, без самого текста словарной
// статьи, хотя для большинства кандидатов эта статья УЖЕ была добыта и
// закеширована на более ранней стадии (verification_evidence.NAOB.
// evidence.raw_preview). Модель, не имея доступа к этому кешу, либо (а)
// дословно копировала перевод соседнего POS того же слова ("blande" noun
// → "змішувати", хотя это перевод глагола), либо (б) выдавала
// грамматически невозможный ответ (EN "to mix" как перевод
// существительного), либо (в) в редких случаях путала лемму с другим
// словом целиком ("hende" adjective → "almost", хотя NAOB даёт "sjelden"/
// "рідкісний"). Пример blande/noun: NAOB реально даёт отдельное
// substantiv-значение ("blandingsdrikk... sur melk eller myse blandet
// med vann"), но AI его не увидел и вместо этого продублировал глагол.
//
// Фикс двухчастный:
// (1) extractNaobRawPreview() достаёт закешированный NAOB-текст из
//     verification_evidence и прокидывается в промпт как
//     authoritative_dictionary_context — модели больше не нужно
//     "гадать с нуля", когда ответ уже есть в её собственном контексте.
// (2) looksLikeWrongPos() — грубый пост-фильтр перед записью: для
//     pos IN (noun, adjective, adverb) отклоняет перевод, который
//     грамматически выглядит как глагол (EN начинается на "to ", UA
//     заканчивается на характерный глагольный суффикс без пробела внутри
//     фразы). При срабатывании перевод НЕ пишется в entity_translations,
//     кандидат помечается needs_review с причиной pos_mismatch, и это
//     видно в processed/errors ответа воркера без необходимости искать
//     проблему вручную через SQL.
//
// Оба фикса — эвристики, не гарантия: (1) снижает вероятность ошибки на
// входе, (2) ловит часть оставшихся случаев на выходе. Ни один не ловит
// смысловую (не грамматическую) ошибку внутри правильного POS — за это
// по-прежнему отвечает выборочная ручная/NAOB-проверка.
//
// ФИКС (Lexin-context, 15.08.2026): та же логика из фикса выше расширена
// на Lexin — verification_evidence хранит Lexin.evidence.raw_preview рядом
// с NAOB.evidence.raw_preview под тем же корневым объектом (проверено на
// живых данных: blande/doble/fryse/hakke/hende/koke — у всех оба ключа
// присутствуют одновременно). Раньше воркер читал только NAOB, хотя Lexin
// часто даёт более прямой сигнал: JSON с явными типами узлов ("E-def" =
// definition, "E-lem" = отдельная словарная статья — разные "id" на одну
// лемму означают явную POS-омонимию, без необходимости парсить
// человекочитаемый норвежский текст, как у NAOB). Пример: для "koke"(noun)
// Lexin дал "et kar til å koke mat i" (посудина для варіння) — значение,
// которое NAOB тоже упоминает, но менее чётко ("porsjon som kokes på én
// gang"). extractLexinRawPreview()/buildDictionaryContext() добавлены
// симметрично NAOB-версии; оба источника, если есть, передаются в промпт
// одним блоком с явными заголовками [NAOB]/[Lexin], чтобы модель не путала
// формат (связный текст vs сырой JSON). ИЗВЕСТНОЕ ОГРАНИЧЕНИЕ: raw_preview
// Lexin в source_lookup_cache обрублен ДО того, как попадает в
// verification_evidence — для лемм с 3+ омонимичными статьями (напр.
// "hakke") в обрезанном тексте может не остаться данных по третьей статье.
// Не устраняется этим патчем — требует либо увеличения лимита сохраняемого
// текста в исходном lexical-worker, либо отдельного повторного запроса к
// Lexin API при необходимости полного текста.
//
// ФИКС (per-kind MAX_TRANSLATION_VARIANTS, 15.08.2026): найдено при
// разборе стоимости (job 13ae6d23, 15.08.2026) — expression_ai_fallback
// даёт ~84% всех AI-вызовов на переводы выражений (Lexin почти не
// покрывает идиомы), и это основная статья расхода на весь пайплайн.
// В отличие от многозначных отдельных слов, идиомы почти всегда имеют
// ОДНО естественное значение — второй вариант перевода редко несёт
// реальную пользу учащемуся, но всё равно генерируется и оплачивается.
// AI fallback: exactly one equivalent per missing language for every entity (see
// maxVariantsFor()) — короче ответ на самой массовой категории вызовов,
// без потери реальной пользы. cleanList() и промпты (single+batch)
// теперь принимают лимит параметром/полем, а не берут из общей константы.
// ============================================================================

const AI_SOURCE = 'ai_fallback';
const AI_PROVIDER = 'gemini';

const NON_AUTHORITATIVE_SOURCES = ['ai_fallback', 'ai_candidate', 'ai analyzer'];
const ELIGIBLE_VERIFICATION_STATUSES = ['authoritative', 'usage_verified', 'multi_source', 'candidate'];

// Максимальная длина NAOB raw_preview, которую вставляем в промпт — сам
// raw_preview может доходить до ~1500 символов HTML-подобного текста с
// футером сайта в конце (копирайт, cookies и т.п.), это не несёт
// смысловой ценности и просто раздувает промпт/costs. Обрезаем по
// разумной границе, оставляя начало (там всегда сама словарная статья).
const NAOB_CONTEXT_MAX_CHARS = 600;
// C-1116-12: senses with their examples need more room than the joined definitions
const NAOB_SENSES_MAX_CHARS = 1500;

// Сколько кандидатов уходит в ОДИН запрос к Gemini. Компромисс: больше —
// меньше оверхеда на слово, но крупнее единая точка отказа (если весь
// batch-запрос упадёт или вернёт невалидный JSON — теряется весь пакет,
// а не одно слово) и длиннее сам промпт/ответ.
//
// ФИКС (07.08.2026): было 10 — поднято до 20, синхронно с
// AI_FALLBACK_BATCH_LIMIT в pipeline-supervisor (оба числа должны
// двигаться вместе — поднятие только одного не даёт эффекта, см.
// комментарий там). Компромисс тот же, просто сдвинутый на один шаг:
// больше items на один Gemini-вызов = дешевле на больших объёмах, но
// крупнее единая точка отказа при сбое всего batch-запроса. 20 — разумный
// следующий шаг, не выше (30-50+), чтобы не рисковать обрезанием
// JSON-массива в ответе Gemini на большом количестве items одновременно.
const BATCH_SIZE = 20;

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json; charset=utf-8' },
  });
}

function safeStringify(value: unknown): string {
  try {
    if (value instanceof Error) return value.message;
    if (typeof value === 'string') return value;
    return JSON.stringify(value, null, 2);
  } catch { throwIfSourceDeferred();
    return String(value);
  }
}

function normalizeKey(value: string): string {
  return value.toLowerCase().trim().replace(/\s+/g, ' ');
}

function cleanList(value: unknown, maxVariants: number): string[] {
  if (!Array.isArray(value)) return [];

  const seen = new Set<string>();
  const out: string[] = [];

  for (const item of value) {
    const text = String(item ?? '').trim();
    const key = normalizeKey(text);
    if (!text || seen.has(key)) continue;
    seen.add(key);
    out.push(text);
  }

  return out.slice(0, maxVariants);
}

// ФИКС (15.08.2026): достаёт закешированный текст статьи NAOB из
// verification_evidence, добытый на более ранней стадии пайплайна
// (authoritative / authoritative_ai_fallback), чтобы передать его AI
// как ground truth вместо перевода "с нуля". Формат verification_evidence
// — { NAOB: { evidence: { raw_preview: string, ... } }, Lexin: {...}, ... }
// (см. lexemes.verification_evidence / expression_catalog.verification_evidence).
// Namespace нечувствителен к регистру не проверяется намеренно — поле
// заполняется только текущим пайплайном, ключи стабильны.
function extractNaobRawPreview(verificationEvidence: unknown): string | null {
  try {
    let raw = (verificationEvidence as any)?.NAOB?.evidence?.raw_preview;
    let maxChars = NAOB_CONTEXT_MAX_CHARS;
    // C-1116-02: since C-1115-06 the NAOB check of a word stores an object: the confirmed articles with their own
    // explanations (naob_articles[].definitions) - those are the context; an older check keeps the page text
    if (raw && typeof raw === 'object') {
      const articles = Array.isArray(raw.naob_articles) ? raw.naob_articles : [];
      const parts = articles
        .filter((a: any) => Array.isArray(a?.definitions) && a.definitions.length)
        .map((a: any) => {
          let slug = String(a.slug ?? '');
          try { slug = decodeURIComponent(slug); } catch { throwIfSourceDeferred(); /* as is */ }
          // C-1116-12: senses with their examples when stored, else the joined definitions
          return `NAOB ${slug}${a.pos ? ` (${a.pos})` : ''}: ${naobSensesText(a.senses) ?? naobDefinitionsText(a.definitions)}`;
        });
      if (articles.some((a: any) => Array.isArray(a?.senses) && a.senses.length)) maxChars = NAOB_SENSES_MAX_CHARS;
      raw = parts.length ? parts.join(' | ') : (typeof raw.preview === 'string' ? raw.preview : null);
    }
    if (typeof raw !== 'string') return null;
    const trimmed = raw.trim();
    if (!trimmed) return null;
    return trimmed.length > maxChars
      ? trimmed.slice(0, maxChars) + '…'
      : trimmed;
  } catch { throwIfSourceDeferred();
    return null;
  }
}

// ФИКС (15.08.2026): симметричный аналог extractNaobRawPreview для Lexin —
// verification_evidence хранит Lexin рядом с NAOB под тем же корнем
// ({ NAOB: {...}, Lexin: {...}, Ordbokene: {...}, ... }). Lexin.evidence.
// raw_preview — это ЧАСТИЧНЫЙ (обрезанный при сохранении в кеш,
// см. source_lookup_cache) сырой JSON ответа Lexin API: массив узлов вида
// {"type":"E-lem"/"E-def"/"E-eks"/"N-eks", "text":"...", "id":..., ...}.
// В отличие от NAOB, тип узла явно размечен машиночитаемо (E-def =
// definition, E-lem = lemma entry — разные "id" на одну лемму означают
// разные словарные статьи, т.е. Lexin тоже фиксирует POS-омонимию, просто
// в структурированном виде, не текстом). ИЗВЕСТНОЕ ОГРАНИЧЕНИЕ: raw_preview
// в кеше обрублен на фиксированной длине ДО того, как это поле сюда
// попадает (лимит стоит в воркере, который наполняет source_lookup_cache,
// не здесь) — для лемм с 2+ омонимичными статьями (напр. "hakke": 3
// разных id) в обрезанном тексте может не остаться данных по второй/
// третьей статье вообще. Не устраняется на этом уровне; если понадобится
// полный текст — нужен отдельный запрос к Lexin API или увеличение лимита
// сохраняемого raw_preview в исходном воркере, не здесь.
function extractLexinRawPreview(verificationEvidence: unknown): string | null {
  try {
    const raw = (verificationEvidence as any)?.Lexin?.evidence?.raw_preview;
    if (typeof raw !== 'string') return null;
    const trimmed = raw.trim();
    if (!trimmed) return null;
    return trimmed.length > NAOB_CONTEXT_MAX_CHARS
      ? trimmed.slice(0, NAOB_CONTEXT_MAX_CHARS) + '…'
      : trimmed;
  } catch { throwIfSourceDeferred();
    return null;
  }
}

// D10 15.10.2026: Wiktionary excerpt for the no-article path (same shape and
// length limit as NAOB / Lexin above).
function extractWiktionaryRawPreview(verificationEvidence: unknown): string | null {
  try {
    const raw = (verificationEvidence as any)?.Wiktionary?.evidence?.raw_preview;
    const text = typeof raw === 'string' ? raw : raw && typeof raw === 'object' ? JSON.stringify(raw) : null;
    if (!text) return null;
    const trimmed = text.trim();
    if (!trimmed) return null;
    return trimmed.length > NAOB_CONTEXT_MAX_CHARS
      ? trimmed.slice(0, NAOB_CONTEXT_MAX_CHARS) + '…'
      : trimmed;
  } catch { throwIfSourceDeferred();
    return null;
  }
}

// D10 15.10.2026 (agreed, rule R12): the context of a lexeme for AI.
//   1. its own Ordbøkene article (unchanged path);
//   2. only when Ordbøkene answered "no article" for this POS: part of
//      speech + NAOB / Lexin / Wiktionary excerpts, translations only
//      (no example, no notes), low reliability. See noArticleBlocker().
// Returns the fields that may be requested from AI.
// D10 25.10.2026 (agreed, point 4): no unique article of the part of speech
// (SELECTED_BM_ARTICLE_REQUIRED) or an article without an explanation
// (SELECTED_ARTICLE_DEFINITION_MISSING) is a decision about this word: it gets
// the same "for review" mark as a translation rejected by the review (table of
// 15.10.2026), so it does not stop the job. The error itself is unchanged.
// C-1207-18: the basis of a card = its source context as the loaders build it from the database now
async function basisShaOf(context: string | null | undefined): Promise<string | null> {
  if (!context) return null;
  return await sha256Hex(canonicalJson(JSON.parse(context)));
}
async function rememberBasis(candidate: EntityCandidate, missing: string[]): Promise<void> {
  candidate.basisMissing = [...missing];
  try { candidate.basisSha = await basisShaOf(candidate.selectedContext); } catch { candidate.basisSha = null; }
}
// rebuilds the source context of the card from the database (read only; the same loaders) and compares fingerprints
export async function basisUnchanged(supabase: ReturnType<typeof createEnrichmentClient>, c: EntityCandidate): Promise<boolean> {
  if (!c.basisSha) return false;   // no remembered basis: never confirmed
  const clone: EntityCandidate = { ...c, selectedContext: undefined };
  if (c.kind === 'expression') {
    await loadExpressionContext(supabase, clone);
  } else {
    const { data, error } = await supabase.from('lexemes').select('id, lemma, pos, verification_evidence').eq('id', c.id).single();
    if (error || !data) throw new Error(`BASIS_RECHECK_READ_FAILED: ${error?.message ?? 'no row'}`);
    if (data.lemma !== c.lemma) return false;
    clone.pos = data.pos ?? null;
    clone.verificationEvidence = data.verification_evidence;
    clone.naobContext = extractNaobRawPreview(data.verification_evidence);
    clone.lexinContext = extractLexinRawPreview(data.verification_evidence);
    await loadLexemeContext(supabase, clone, [...(c.basisMissing ?? [])]);
  }
  return (await basisShaOf(clone.selectedContext)) === c.basisSha;
}

// C-1215-02: before the publication of a kept verdict. A word's basis is rechecked by its publication itself, in the same
// transaction (d10_publish_word_guarded_v1: every read of the manifest), so it is not rebuilt here a second time.
const basisStillReviewed = (supabase: ReturnType<typeof createEnrichmentClient>, c: EntityCandidate): Promise<boolean> =>
  c.kind === 'lexeme' ? Promise.resolve(Boolean(c.basisManifest?.length)) : basisUnchanged(supabase, c);

// ---------------------------------------------------------------- C-1207-19 stage B: the reads of a word basis
// Every read of the word basis goes through d10_basis_read_v1 of the card's manifest (rows + fingerprint from one query);
// the guarded writes recheck them in their transaction. Source pages come from the database caches (decided 10.12.2026,
// variant a): fetched within this analysis (D15: from the start of the job) -> used; else fetched once, saved, read again.
function cardReader(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate) {
  if (!candidate.basisManifest) candidate.basisManifest = [];
  return basisReaderFull((name, args) => supabase.rpc(name, args), candidate.basisManifest);
}
const jobStarts = new Map<string, Promise<string | null>>();
function jobStartedAtOf(supabase: ReturnType<typeof createEnrichmentClient>, jobId: string | null | undefined): Promise<string | null> {
  if (!jobId) return Promise.resolve(null);
  if (!jobStarts.has(jobId)) {
    jobStarts.set(jobId, (async () => {
      const { data, error } = await supabase.from('lexeme_processing_jobs').select('created_at').eq('id', jobId).maybeSingle();
      if (error) { jobStarts.delete(jobId); throw new Error(`JOB_START_READ_FAILED: ${error.message}`); }
      return typeof (data as any)?.created_at === 'string' ? (data as any).created_at : null;
    })());
    if (jobStarts.size > 50) jobStarts.delete(jobStarts.keys().next().value!);
  }
  return jobStarts.get(jobId)!;
}
const freshSince = (fetchedAt: unknown, since: string | null) =>
  !!since && Number.isFinite(Date.parse(String(fetchedAt ?? ''))) && Date.parse(String(fetchedAt)) >= Date.parse(since);
/** a failure to get a source (fetch, cache, read): technical (D73), never a verdict about the word */
function isSourceReadFailure(error: unknown): boolean {
  const text = error instanceof Error ? error.message : String(error ?? '');
  const name = error instanceof Error ? error.name : '';
  return /^(SELECTED_ARTICLE_HTTP_|ORDBOKENE_ARTICLE_|WORD_BASIS_READ_FAILED|NAOB_BINDING_READ_FAILED|SIBLING_READ_FAILED|SOURCE_CHECK_INCOMPLETE)/.test(text) ||
    name === 'TypeError' || name === 'AbortError' || name === 'TimeoutError';
}
// C-1211-01: a technical failure of a publication (transport, timeout, 5xx, a database that did not answer) - retried
function technicalWriteFailure(error: unknown): boolean {
  const name = error instanceof Error ? error.name : '';
  if (name === 'TypeError' || name === 'AbortError' || name === 'TimeoutError') return true;
  return technicalAiFailure(error) || isResidueRetryable(200, { error: error instanceof Error ? error.message : String(error ?? '') });
}
// C-1215-02: the error entry of a failed publication: a technical cause is a deferral (the verdict is kept and published by
// the next call), any other cause is the item's own error, as before
function writeFailureError(c: EntityCandidate, error: unknown, code?: string): Record<string, unknown> {
  const text = `${code ? code + ': ' : ''}${safeStringify(error)}`;
  return technicalWriteFailure(error)
    ? deferredItemError(c, deferredDecision('error', `the publication failed for a technical reason - nothing written: ${text.slice(0, 300)}`))
    : { kind: c.kind, id: c.id, lemma: c.lemma, error: text };
}
class SourceCheckIncomplete extends Error {
  constructor(message: string) { super(`SOURCE_CHECK_INCOMPLETE: ${message}`); this.name = 'SourceCheckIncomplete'; }
}
/** the Ordbøkene article for loadSelectedContext: from ordbokene_article_cache, fetched once per analysis when missing */
function ordbokeneArticleSource(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate) {
  return async (articleId: string): Promise<any> => {
    const read = cardReader(supabase, candidate);
    const args = { dictionary_code: 'bm', article_id: Number(articleId) };
    let r = await read('ordbokene_article', args, 'ORDBOKENE_ARTICLE_READ_FAILED', false);
    const since = await jobStartedAtOf(supabase, candidate.jobId);
    if (!r.rows.length || !r.meta?.payload || !freshSince(r.meta?.fetched_at, since)) {
      const response = await fetch(`https://ord.uib.no/bm/article/${articleId}.json`, { signal: AbortSignal.timeout(8000) });
      if (!response.ok) throw new Error(`SELECTED_ARTICLE_HTTP_${response.status}`);
      const payload = await response.json();
      const { error } = await supabase.rpc('save_ordbokene_article_cache', { p_article_id: Number(articleId), p_dictionary_code: 'bm',
        p_lemma: payload?.lemmas?.[0]?.lemma ?? null, p_word_class: payload?.word_class ?? null, p_payload: payload });
      if (error) throw new Error(`ORDBOKENE_ARTICLE_CACHE_SAVE_FAILED: ${error.message}`);
      r = await read('ordbokene_article', args, 'ORDBOKENE_ARTICLE_READ_FAILED', false);
      if (!r.rows.length || !r.meta?.payload) throw new Error('ORDBOKENE_ARTICLE_READ_FAILED: not in the cache after the fetch');
    }
    recordRead(candidate.basisManifest!, r.entry);
    const snapshot = { provider: 'Ordbokene' as const, dictionary: 'bm', article_id: String(articleId),
      json_sha256: await sha256Hex(JSON.stringify(r.meta.payload)), fetched_at: r.meta.fetched_at ?? null };
    candidate.ordbokeneSnapshots = [...(candidate.ordbokeneSnapshots ?? []).filter((x) => x.article_id !== snapshot.article_id), snapshot];
    return r.meta.payload;
  };
}
/** the key of a NAOB search: the path and every parameter that changes the listing, the query normalized */
export function naobSearchKey(url: string): string {
  const u = new URL(url);
  const params = [...u.searchParams.entries()].map(([k, v]) => [k, k === 'q'
    ? v.normalize('NFC').trim().toLocaleLowerCase('nb-NO').replace(/\s+/g, ' ') : v] as [string, string])
    .sort((a, b) => (a[0] + '=' + a[1]).localeCompare(b[0] + '=' + b[1]));
  return decodeURIComponent(u.pathname) + '?' + params.map(([k, v]) => `${k}=${v}`).join('&');
}
/** a NAOB page (search listing or article) for loadNaobArticles: from the database snapshots, fetched once per analysis.
 *  The code parses exactly the stored page whose fingerprint goes into the manifest. A successful search with no hit is a
 *  snapshot too (a later hit changes the basis). A network error, an HTTP error or a page that is not a NAOB page is a
 *  technical outcome (D73: SOURCE_CHECK_INCOMPLETE, retried) and never replaces the last good snapshot. */
export function cachedNaobFetch(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate) {
  return async (url: string, init?: RequestInit): Promise<Response> => {
    const read = cardReader(supabase, candidate);
    const since = await jobStartedAtOf(supabase, candidate.jobId);
    const u = new URL(url);
    const article = u.pathname.startsWith('/ordbok/');
    const kind = article ? 'naob_page' : 'naob_search';
    const slug = article ? decodeURIComponent(u.pathname.slice('/ordbok/'.length)).toLowerCase() : '';
    const args = article ? { slug } : { query: naobSearchKey(url) };
    const recognized = (html: unknown) => typeof html === 'string' && (article ? naobArticlePage(html) : naobSearchPage(html)) !== null;
    let r = await read(kind, args, 'NAOB_PAGE_READ_FAILED', false);
    // a stored page that is not a recognized NAOB answer (e.g. a service page saved earlier) is no snapshot: fetched again
    if (!r.rows.length || !recognized(r.meta?.html) || !freshSince(r.meta?.fetched_at, since)) {
      let html: string;
      try {
        const response = await fetch(url, init);
        if (!response.ok) throw new Error(`NAOB returned HTTP ${response.status} for ${url}`);
        html = await response.text();
      } catch (error) { throwIfSourceDeferred();
        throw new SourceCheckIncomplete(`NAOB page not read (${error instanceof Error ? error.message : String(error)})`.slice(0, 300));
      }
      // C-1207-19 fix (review 10.12): saved only when recognized - an article, a listing with candidates or NAOB's normal
      // "no hit"; a service / error page with HTTP 200 is technical and leaves the last good snapshot in place
      if (!recognized(html)) throw new SourceCheckIncomplete(`NAOB answer not recognized as ${article ? 'an article' : 'a search listing'}: ${url}`);
      if (article) {
        const now = new Date().toISOString();
        const { error } = await supabase.from('naob_article_cache').upsert(
          { lemma: slug, normalized_key: slug, url: `https://naob.no/ordbok/${encodeURIComponent(slug)}`, html, fetched_at: now, updated_at: now },
          { onConflict: 'normalized_key' });
        if (error) throw new Error(`NAOB_PAGE_CACHE_SAVE_FAILED: ${error.message}`);
      } else {
        const { error } = await supabase.rpc('d10_naob_search_cache_put_v1', { p_query: (args as any).query, p_url: url, p_html: html });
        if (error) throw new Error(`NAOB_SEARCH_CACHE_SAVE_FAILED: ${error.message}`);
      }
      r = await read(kind, args, 'NAOB_PAGE_READ_FAILED', false);
      if (!r.rows.length || !recognized(r.meta?.html)) throw new Error('NAOB_PAGE_READ_FAILED: not in the cache after the fetch');
    }
    recordRead(candidate.basisManifest!, r.entry);
    return new Response(r.meta.html, { status: 200 });
  };
}
async function wordSiblings(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<any[]> {
  if (candidate.siblingRows) return candidate.siblingRows;
  const r = await cardReader(supabase, candidate)('word_siblings', { id: candidate.id, lemma: candidate.lemma, pos: candidate.pos ?? '' },
    'SIBLING_READ_FAILED');
  return (candidate.siblingRows = r.rows);
}
async function wordCard(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate) {
  if (candidate.wordCardRows) return candidate.wordCardRows;
  const r = await cardReader(supabase, candidate)('word_card', { lexeme_id: candidate.id }, 'WORD_BASIS_READ_FAILED');
  return (candidate.wordCardRows = { translations: r.rows[0]?.translations ?? [], examples: r.rows[0]?.examples ?? [] });
}
/** the AI content of the card as the review sees it (also the version a refusal / retirement concerns) */
async function cardAiContent(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<BasisReadResult> {
  return await cardReader(supabase, candidate)('card_ai_content',
    candidate.kind === 'expression' ? { expression_id: candidate.id } : { lexeme_id: candidate.id }, 'CARD_AI_CONTENT_READ_FAILED');
}
/** the card row: lemma, part of speech, homograph key, notes, source evidence - and a fresh manifest for this card */
async function readWordBasis(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<void> {
  candidate.basisManifest = [];
  candidate.siblingRows = undefined; candidate.wordCardRows = undefined; candidate.ordbokeneSnapshots = undefined;
  candidate.lexinRuHint = undefined; candidate.lexinRuOutcome = undefined; candidate.lexinRuEntry = undefined;
  candidate.naobBinding = undefined; candidate.lexinOwnEntries = undefined; candidate.homographSiblings = undefined;
  const read = cardReader(supabase, candidate);
  const w = await read('word_row', { id: candidate.id }, 'WORD_BASIS_READ_FAILED');
  const row = w.rows[0];
  if (!row) throw new Error('WORD_BASIS_READ_FAILED: no row');
  if (row.lemma !== candidate.lemma) throw new Error('AI_WORD_IDENTITY_MISMATCH');
  candidate.pos = row.pos ?? null;
  candidate.verificationEvidence = row.verification_evidence;
  candidate.naobContext = extractNaobRawPreview(row.verification_evidence);
  candidate.lexinContext = extractLexinRawPreview(row.verification_evidence);
  candidate.wiktionaryContext = extractWiktionaryRawPreview(row.verification_evidence);
  candidate.homographKey = row.homograph_key ?? '';
  candidate.wordRowNotes = row.notes ?? null;
  candidate.reviewMark = w.meta?.review_mark ?? null;
  await cardAiContent(supabase, candidate);
  await wordCard(supabase, candidate);
}

async function loadLexemeContextOrMark(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  missing: string[],
): Promise<string[]> {
  try {
    return await loadLexemeContext(supabase, candidate, missing);
  } catch (error) { throwIfSourceDeferred();
    const message = error instanceof Error ? error.message : String(error);
    const code = aiContextReviewCode(message);
    if (code && !candidate.diagnoseOnly) {
      const { error: markError } = await supabase.rpc('d10_record_ai_review_rejection_v1', {
        p_job_id: candidate.jobId ?? null, p_lexeme_id: candidate.id, p_reason: code, p_detail: { message: message.slice(0, 500) },
      });
      if (markError) console.error('ai-enrichment-worker: review mark failed', candidate.id, safeStringify(markError));
    }
    throw error;
  }
}

export async function loadLexemeContext(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  missing: string[],
): Promise<string[]> {
  await readWordBasis(supabase, candidate);   // C-1207-19 stage B
  try {
    candidate.selectedContext = await loadSelectedContext(candidate.verificationEvidence, candidate.lemma, candidate.pos,
      ordbokeneArticleSource(supabase, candidate));
    return missing;
  } catch (error) { throwIfSourceDeferred();
    const message = error instanceof Error ? error.message : String(error);
    // D10 26.10.2026 (agreed): own article without an explanation -> cascade
    if (message.startsWith('SELECTED_ARTICLE_DEFINITION_MISSING')) {
      // C-1130 T-2: the sub-articles' own explanations / examples travel with the error
      return await definitionMissingContext(supabase, candidate, missing, message, (error as any)?.subArticleUsage);
    }
    if (!message.startsWith('SELECTED_BM_ARTICLE_REQUIRED')) throw error;
    // C-1207-19: no unique article in the evidence - it was not fetched; the paths below read only the database
    // D10 15.10.2026: the Ordbøkene check saw several articles (styr I/II),
    // but the card is already bound to ONE of them (homograph step
    // "main_article" / September binding). The bound article is used.
    const boundContext = await boundArticleContext(supabase, candidate);
    if (boundContext) {
      candidate.selectedContext = boundContext;
      return missing;
    }
    // D10 24.10.2026: a card bound to its own NAOB article (noun without an
    // Ordbøkene article, divided by NAOB): ONLY that article's explanation is
    // the context, so "ved til brensel" never mixes with "avsvidd skoggrunn".
    // The homograph-group blockers do not apply: the article tells the cards
    // apart. Translations only (no example, no notes), as for any no-article word.
    const naob = await naobBindingOf(supabase, candidate);
    // C-1117-27 (agreed 17.11.2026): a card bound to its own NAOB article but without that article's explanation is
    // not translated from other NAOB articles or sources: it goes for review (never another article of the group)
    let naobSource: string | null;
    try { naobSource = boundNaobSource(naob, candidate.lemma, candidate.pos); }
    catch (error) { throwIfSourceDeferred(); throw new Error(`${message}; NAOB-bound path: ${String(error)}`); }
    if (naobSource) {
      const naobBlocker = noArticleBlocker(candidate.verificationEvidence, candidate.pos, null, false);
      if (naobBlocker) throw new Error(`${message}; NAOB-bound path: ${naobBlocker}`);
      // D10 11.11.2026 (agreed): every "≈" card gets translation + example (+ its translation), low reliability
      const requestedNaob = missing.filter((field) => field === 'translation_ua' || field === 'translation_en' || field === 'example');
      if (!requestedNaob.length) throw new Error(`${message}; NAOB-bound path: NO_ARTICLE_NOTHING_TO_TRANSLATE`);
      candidate.selectedContext = noArticleContext(candidate.lemma, candidate.pos, {
        NAOB: naobSource,
      });
      return requestedNaob;
    }
    let hasSibling = false;
    if (!candidate.homographKey) hasSibling = (await wordSiblings(supabase, candidate)).length > 0;   // C-1207-19
    const blocker = noArticleBlocker(candidate.verificationEvidence, candidate.pos,
      candidate.homographKey ?? null, hasSibling);
    // C-1116-03 (decided 16.11.2026): Ordbøkene has no article of THIS part of speech but has articles of other ones
    // (lyse: noun / verb, the card is the adverb) or only a search suggestion. A source of the card's own part of
    // speech (NAOB confirmed article, Lexin / Wiktionary entry of this word class) describes this meaning only, so it
    // is used; without one the word stays refused (for review), as before. Homograph blockers stay as they are.
    // C-1116-06: NOT when Ordbøkene has several articles of THIS part of speech (R8 / R9 without a binding): those
    // articles are the card's own meanings - the word stays for review instead of being translated from other sources
    const obRaw = (candidate.verificationEvidence as any)?.Ordbokene?.evidence?.raw_preview;
    const obIds = [...(Array.isArray(obRaw?.article_ids) ? obRaw.article_ids : []),
      ...(Array.isArray(obRaw?.candidate_article_ids) ? obRaw.candidate_article_ids : [])];
    const samePosArticles = obIds.length > 0 && obRaw?.pos === candidate.pos;
    const posBypass = (blocker === 'NO_ARTICLE_ARTICLE_EXISTS' || blocker === 'NO_ARTICLE_AMBIGUOUS_ARTICLES') && !samePosArticles;
    if (blocker && !posBypass) throw new Error(`${message}; no-article path: ${blocker}`);
    // D10 11.11.2026 (agreed): every "≈" card gets translation + example (+ its translation), low reliability
    const requested = missing.filter((field) => field === 'translation_ua' || field === 'translation_en' || field === 'example');
    if (!requested.length) throw new Error(`${message}; no-article path: NO_ARTICLE_NOTHING_TO_TRANSLATE`);
    try {
      // D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1): + the Russian Lexin
      // entry of this headword and POS as a hint (Lexin_ru); "≈" stays.
      // C-1117-26: the Lexin entries bound to this card (R8/R9) before any source text is read; with a homograph card
      // the Russian Lexin hint is not used (its entries cannot be bound to one lexeme_id)
      await loadLexinOwnEntries(supabase, candidate);
      const lexinRu = candidate.lexinOwnEntries ? null : await lexinRuHintOf(supabase, candidate);
      // C-1116-03 (decided 16.11.2026): only sources of the card's own part of speech; a page that merely mentions
      // the word (search hit, mention) is no basis - such a word gets no translation and goes for review
      const own = posScopedSources(candidate);
      const sources: Record<string, string | null> = { ...own, ...(lexinRu ? { Lexin_ru: lexinRu } : {}) };
      const publications = publicationProofs(candidate.verificationEvidence, candidate.lemma, candidate.pos);
      // C-1207-19 (decided 10.12.2026): without an own source of the part of speech (and without a publication proof)
      // the Lexin_ru hint decides the admission here, so on this path it is part of the basis; a Lexin that did not
      // answer is a technical outcome (D73), never a refusal of the word
      const ownPresent = Object.values(own).some((v) => typeof v === 'string' && v.trim());
      if (!ownPresent && !(publications.length && !posBypass) && !candidate.lexinOwnEntries) {
        if (candidate.lexinRuOutcome?.outcome === 'source_unavailable') throw new SourceCheckIncomplete('Lexin_ru did not answer and decides the admission');
        // the recognized answer decides - a hint or a confirmed absence: either way it is the basis of this decision
        if (candidate.lexinRuEntry) { recordRead(candidate.basisManifest!, candidate.lexinRuEntry); candidate.lexinRuOutcome!.basis = true; }
      }
      if (posBypass && !Object.values(own).some((v) => typeof v === 'string' && v.trim()) && !lexinRu) {
        throw new Error(`${message}; no-article path: ${blocker}; POS_SCOPED_SOURCE_MISSING`);
      }
      // C-1116-18/19: several NAOB articles or several Lexin homonyms of the part of speech -> a sense must be named
      const choice = naobRecordCount(candidate) > 1 || (sourceSensesText(candidate, 'Lexin')?.homonyms ?? 0) > 1
        ? { senseChoiceRequired: true } : {};
      // C-1117-05: the card's one basis - NAOB, else Lexin; Wiktionary and the Russian Lexin hint stay hints
      const basisSource = typeof own.NAOB === 'string' && own.NAOB.trim() ? 'NAOB'
        : typeof own.Lexin === 'string' && own.Lexin.trim() ? 'Lexin'
        : sourceSensesText(candidate, 'Wiktionary')?.text && own.Wiktionary ? 'Wiktionary' : null;
      if (basisSource) (choice as any).basisSource = basisSource;
      // C-1117-03: a cut list is recorded in the context (kept with the review, listed in the problem report)
      const cut = sensesTruncatedOf(candidate);
      if (cut) (choice as any).sensesTruncated = cut;
      const published = publications.length && !posBypass ? { allowEmpty: true, note: PUBLISHED_WITHOUT_EXPLANATION, publications } : {};
      candidate.selectedContext = noArticleContext(candidate.lemma, candidate.pos, sources,
        Object.keys(choice).length || Object.keys(published).length ? { ...published, ...choice } : undefined);
    } catch (contextError) { throwIfSourceDeferred();
      if (contextError instanceof SourceCheckIncomplete || isSourceReadFailure(contextError)) throw contextError;   // C-1207-19 (D73)
      throw new Error(`${message}; no-article path: ${contextError instanceof Error ? contextError.message : String(contextError)}`);
    }
    return requested;
  }
}

// C-1116-03 (decided 16.11.2026): sources of the card's OWN part of speech for a word without an Ordbøkene article
// of that part of speech:
//   NAOB       - the articles the verification opened and confirmed for this part of speech (registered_entry,
//                pos_match = match): their own explanations; several articles of the same part of speech -> the one
//                with the lowest number (the existing rule, as for "bare"); an older check (page text) only when it
//                was registered with the part of speech confirmed;
//   Lexin      - only the entries of this word class;
//   Wiktionary - only a Norwegian section with this part of speech alone.
// A part of speech that is not confirmed gives nothing (decided: such words are not passed).
function posScopedSources(candidate: EntityCandidate): Record<string, string | null> {
  const out: Record<string, string | null> = {};
  const naob = (candidate.verificationEvidence as any)?.NAOB;
  const ev = naob?.evidence;
  const confirmed = naob?.status === 'done' && (naob?.registered_entry === true || ev?.registered_entry === true)
    && ev?.pos_match === 'match';
  if (confirmed) {
    const raw = ev?.raw_preview;
    if (raw && typeof raw === 'object' && Array.isArray(raw.naob_articles)) {
      const articles = naobScopedArticles(raw);
      // C-1116-18 (G4, decided 16.11.2026 variant b): several NAOB articles of the card's part of speech are given
      // ALL, each as its own record (never the lowest number); the AI names the one it used (sense_ref), the
      // review checks it; none justified -> AI_SENSE_AMBIGUOUS (problem list)
      const parts = articles.map((a: any) => {
        let slug = String(a.slug ?? '');
        try { slug = decodeURIComponent(slug); } catch { throwIfSourceDeferred(); /* as is */ }
        // C-1116-12 (step 3a): the article's senses as records when the verification stored them
        const senses = naobSensesText(a.senses);
        return senses
          ? `NAOB ${slug}${a.pos ? ` (${a.pos})` : ''}: ${senses}`
          : `NAOB ${slug}${a.pos ? ` (${a.pos})` : ''}: ${naobDefinitionsText(a.definitions)}`;
      });
      if (parts.length) {
        out.NAOB = parts.join(' || ').slice(0, articles.length > 1 ? NAOB_SENSES_MAX_CHARS * 2 : NAOB_SENSES_MAX_CHARS);
      }
    } else if (typeof raw === 'string' && raw.trim()) {
      out.NAOB = candidate.naobContext;
    }
  }
  // C-1116-19 (step 4): the sense records of the verification when it stored them; otherwise the old excerpts
  // C-1117-26 (R8/R9): with a homograph card only sources bound to the card: Wiktionary (one section for both words)
  // and the raw Lexin excerpt (all entries) are not used
  const homographScoped = !!candidate.lexinOwnEntries;
  const wiki = homographScoped ? null : sourceSensesText(candidate, 'Wiktionary')?.text ?? wiktionaryPosExcerpt(candidate.wiktionaryContext ?? null, candidate.pos);
  if (wiki) out.Wiktionary = wiki;
  const lexin = sourceSensesText(candidate, 'Lexin')?.text ?? (homographScoped ? null : lexinPosExcerpt(candidate.lexinContext, candidate.pos));
  if (lexin) out.Lexin = lexin;
  return out;
}

// C-1116-19 (translation basis, step 4): Lexin / Wiktionary sense records of the card's part of speech, each with
// its address: "sense lexin:<entry id>" (Lexin entry = one sense; pol-/hom- mark shown), "sense wiktionary:<pos>:<n>"
// (number under the heading; no permanent id). homonyms = Lexin entries marked hom- (different words of one
// spelling): more than one -> the AI must name the one it used.
// C-1117-03: { Lexin: {offered, total}, Wiktionary: {...} } of the sources whose list of senses was cut
function sensesTruncatedOf(candidate: EntityCandidate): Record<string, { offered: number; total: number }> | null {
  const out: Record<string, { offered: number; total: number }> = {};
  for (const source of ['Lexin', 'Wiktionary'] as const) {
    const cut = sourceSensesText(candidate, source)?.truncated;
    if (cut) out[source] = cut;
  }
  return Object.keys(out).length ? out : null;
}

// C-1117-03: up to 10 records of the part of speech (was 6); a cut is returned (truncated) for the context
const WORD_SENSES_MAX = 10;
function sourceSensesText(candidate: EntityCandidate, source: 'Lexin' | 'Wiktionary'):
  { text: string; homonyms: number; truncated: { offered: number; total: number } | null } | null {
  const ev = (candidate.verificationEvidence as any)?.[source];
  const senses = ev?.evidence?.senses;
  const pos = sharedBasePos(candidate.pos);
  if (!Array.isArray(senses) || !pos) return null;
  // C-1117-02: only a confirmed check of the card's part of speech (and for Wiktionary the Norwegian domain)
  if (ev?.status !== 'done' || ev?.found !== true || ev?.evidence?.pos_match !== 'match') return null;
  if (source === 'Wiktionary' && !/\((?:no|en)\. domain\)/.test(String(ev?.evidence?.evidence_label ?? ''))) return null;
  const posMatching = senses.filter((s: any) => s?.kind === 'entry' && s?.pos === pos && s?.entry_id &&
    (String(s?.definition ?? '').trim() || String(s?.definition_uk ?? '').trim()));
  // C-1117-26 (R8/R9): with a homograph card, only the Lexin entries bound to THIS card; the other card's and the
  // unbound ones are left out of the context (never a basis, never a hint)
  const matching = source === 'Lexin' ? ownLexinEntries(posMatching, candidate.lexinOwnEntries ?? null) : posMatching;
  // Multiple same-POS Wiktionary sections can be homonyms; no section binding exists yet.
  if (source === 'Wiktionary' && new Set(matching.map((s: any) => s.entry_id)).size > 1) return null;
  const own = matching.slice(0, WORD_SENSES_MAX);
  if (!own.length) return null;
  const parts = own.map((s: any) => {
    const ref = source === 'Lexin' ? `lexin:${s.sense_id ?? s.entry_id}` : `wiktionary:${pos}:${s.sense_no}`;
    const examples = Array.isArray(s.examples) && s.examples.length ? `; examples: ${s.examples.map((e: string) => `«${e}»`).join(' ')}` : '';
    return `sense ${ref}${source === 'Lexin' && s.sense_no ? ` (${s.sense_no})` : ''}: ${String(s.definition ?? '').trim()}` +
      `${s.definition_uk ? `; uk: ${s.definition_uk}` : ''}${s.translation_uk ? `; Lexin uk translation: ${s.translation_uk}` : ''}${examples}`;
  });
  const label = NORWEGIAN_POS[pos] ?? pos;
  // C-1117-02: the limit is said in the context (and kept in the evidence), never a silent cut
  const more = matching.length > own.length ? ` | (${matching.length - own.length} more ${source} senses not shown)` : '';
  return { text: `${source} (${label}): ${parts.join(' | ')}`.slice(0, NAOB_SENSES_MAX_CHARS - more.length) + more,
    homonyms: source === 'Lexin' ? own.filter((s: any) => /^hom-/.test(String(s.sense_no ?? ''))).length : 0,
    truncated: matching.length > own.length ? { offered: own.length, total: matching.length } : null };
}

// C-1116-12: "sense 52978891 [muntlig, især gjentatt og forsterkende]: lyst; helt; quotes: «en lyse lyse blond pusling»"
// (NAOB's own sense id; examples are the editorial ones, quotes only when a sense has none)
// C-1216-10: the explanations of a NAOB article without its cross-references («| jf. X»)
function naobDefinitionsText(definitions: unknown[]): string {
  return definitions.map(naobOwnText).filter(Boolean).join('; ');
}
function naobSensesText(senses: unknown): string | null {
  if (!Array.isArray(senses) || !senses.length) return null;
  const parts = senses.map((s: any) => {
    const head = `sense ${s?.sense_id ?? '?'}${s?.sense_no ? ` (${s.sense_no})` : ''}${s?.usage ? ` [${s.usage}]` : ''}`;
    const ex = Array.isArray(s?.examples) && s.examples.length ? `; examples: ${s.examples.map((e: string) => `«${e}»`).join(' ')}`
      : Array.isArray(s?.quotes) && s.quotes.length ? `; quotes: ${s.quotes.map((e: string) => `«${e}»`).join(' ')}` : '';
    return `${head}: ${naobOwnText(s?.definition)}${ex}`;
  });
  return parts.length ? parts.join(' | ') : null;
}

// C-1116-18: the confirmed NAOB articles of the card's part of speech that have their own explanations
function naobScopedArticles(raw: any): any[] {
  return (Array.isArray(raw?.naob_articles) ? raw.naob_articles : [])
    .filter((a: any) => Array.isArray(a?.definitions) && a.definitions.length)
    .sort((a: any, b: any) => slugNumberOf(a.slug) - slugNumberOf(b.slug));
}

// C-1116-18: several NAOB records of the card's part of speech -> the AI must choose one (sense_choice_required)
function naobRecordCount(candidate: EntityCandidate): number {
  const naob = (candidate.verificationEvidence as any)?.NAOB;
  const ev = naob?.evidence;
  const confirmed = naob?.status === 'done' && (naob?.registered_entry === true || ev?.registered_entry === true)
    && ev?.pos_match === 'match';
  return confirmed && ev?.raw_preview && typeof ev.raw_preview === 'object' ? naobScopedArticles(ev.raw_preview).length : 0;
}

// C-1117-04: the usage of this occurrence in the context the AI and the review see. A missing sentence is explicit.
// C-1117-05: the sense the card's main translation renders, from its saved review (expressions: sense_ref on the row)
function oldSenseRef(row: any): string | null {
  const e = row?.enrichment_evidence ?? {};
  const answer = e?.review?.approved_proposal?.answer ?? {};
  const ref = e?.sense_ref ?? (Array.isArray(answer.sense_refs) ? answer.sense_refs[0] : null) ?? answer.sense_ref ?? null;
  return typeof ref === 'string' && ref.trim() ? ref.trim() : null;
}

// C-1117-19: the saved answer of this translation named its main sense by a fragment of the sentence
function chosenBySentence(row: any): boolean {
  const answer = row?.enrichment_evidence?.review?.approved_proposal?.answer ?? {};
  return typeof answer.main_sense_evidence === 'string' && answer.main_sense_evidence.trim().length >= 2;
}

// C-1117-25: kept only if valid for today's basis (previousMainSenseSkip in pos-sense-guard.ts)
// C-1117-05: the main sense chosen before (rank-1 Ukrainian AI translation of this card) goes into the context: it is
// kept unless the sentence of this occurrence gives a concrete reason to change it
// C-1117-19: with the sentence path off, a choice that was made BY a sentence (its saved answer quotes a fragment in
// main_sense_evidence) is not kept: the card's own main sense is decided again
export async function withPreviousMainSense(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<void> {
  if (!candidate.selectedContext) return;
  let parsed: any;
  try { parsed = JSON.parse(candidate.selectedContext); } catch { throwIfSourceDeferred(); return; }
  if (!parsed || typeof parsed !== 'object' || parsed.previous_main_sense !== undefined) return;
  // C-1207-19 stage B: the earlier main sense comes from the AI content read with the basis (stage A read it outside the
  // manifest): a change of that evidence before the publication stops it
  let data: any[];
  try {
    const content = await cardAiContent(supabase, candidate);
    data = ((content.rows[0]?.translations ?? []) as any[]).filter((t) => t.language_code === 'uk')
      .sort((a, b) => Number(a.translation_rank ?? 999) - Number(b.translation_rank ?? 999)).slice(0, 1);
  } catch { throwIfSourceDeferred(); return; }
  if (!data?.length) return;
  const ref = oldSenseRef(data[0]);
  if (!ref) return;
  if (!MAIN_SENSE_BY_SENTENCE_ENABLED && chosenBySentence(data[0])) return;
  // R2 (27.11.2026): an ordered basis (Ordbokene/NAOB numbered senses, Lexin entry order) decides the main sense by
  // itself - its first ordinary sense; an old choice is never a fallback there (nå, hekk, grunnfjell)
  if (basisSenses(parsed).kind === 'ordered') {
    parsed.previous_main_sense_skipped = { ref, reason: 'ordered_basis_first_sense' };
    candidate.selectedContext = JSON.stringify(parsed);
    return;
  }
  // C-1117-25: kept only when that sense is valid for today's basis and was a real choice; otherwise not used (the
  // reason goes into the context and into a refusal's diagnostic; the old translation itself is not touched)
  const skip = previousMainSenseSkip(parsed, ref, data[0]?.enrichment_evidence);
  if (skip) {
    parsed.previous_main_sense_skipped = { ref, reason: skip };
    candidate.selectedContext = JSON.stringify(parsed);
    return;
  }
  parsed.previous_main_sense = ref;
  candidate.selectedContext = JSON.stringify(parsed);
}

export function withUsageContext(context: string | undefined, usage: unknown): string | undefined {
  if (!context) return context;
  let parsed: any;
  try { parsed = JSON.parse(context); } catch { throwIfSourceDeferred(); return context; }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed) || parsed.usage) return context;
  parsed.usage = usage && typeof usage === 'object' ? usage : { status: 'no_sentence', reason: 'not_sent_by_caller' };
  return JSON.stringify(parsed);
}

function slugNumberOf(slug: unknown): number {
  const m = String(slug ?? '').match(/_(\d+)$/);
  return m ? Number(m[1]) : 1;
}

// D10 26.10.2026 (agreed): the card has its own Ordbøkene article of its part
// of speech, but the article has no explanation (bare verb, spille noun).
// Translations only (no example), marked "≈" like R12, from the first step of
// the source cascade that gives something for the SAME part of speech:
// NAOB -> Wiktionary -> Lexin -> nothing (AI from lemma + POS). Not for a
// second homograph card or a word with a sibling card of the same POS (the
// sources would describe another meaning). A refusal keeps the original
// message first, so the word gets the same "for review" mark as before.
// Returns [] when no translation is missing (nothing to ask AI).
async function definitionMissingContext(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  missing: string[],
  message: string,
  subArticleUsage?: SubArticleUsage[],
): Promise<string[]> {
  const refuse = (reason: string) => new Error(`${message}; definition-missing path: ${reason}`);
  if (!candidate.pos || !NORWEGIAN_POS[candidate.pos]) throw refuse('NO_ARTICLE_POS_REQUIRED');
  if (candidate.homographKey) throw refuse('NO_ARTICLE_NOT_FOR_SECOND_CARD');
  if ((await wordSiblings(supabase, candidate)).length > 0) throw refuse('NO_ARTICLE_NOT_FOR_HOMOGRAPH_GROUP');   // C-1207-19
  // D10 27.10.2026 (agreed, a2): in the Audit (audit_rewrite_ai) the example is
  // written again together with the translation, in the same meaning (one
  // NAOB article, see below), marked like the translation ("≈", low
  // reliability). Outside the Audit: translations only, as before.
  // D10 11.11.2026 (agreed): the example is made on every run now, not only in the Audit (one rule for all "≈")
  const requested = missing.filter((field) => field === 'translation_ua' || field === 'translation_en' ||
    field === 'example');
  if (!requested.length) return [];
  const subArticles = (() => {
    const m = message.match(/sub_articles=(\[.*\])/);
    if (!m) return [] as string[];
    try { const list = JSON.parse(m[1]); return Array.isArray(list) ? list.map(String) : []; } catch { throwIfSourceDeferred(); return []; }
  })();
  let naobChoice: { slug: string; reason: string; all_slugs: string[] } | undefined;
  let senseChoiceRequired = false;

  let step: CascadeStep = 'none';
  const sources: Record<string, string | null> = {};
  // C-1117-26 (R8/R9): the Lexin entries bound to this card, before the Lexin step reads them
  await loadLexinOwnEntries(supabase, candidate);
  // C-1117-26: a card bound to its own NAOB article gets ONLY that article (never another article of the group)
  const boundNaob = await naobBindingOf(supabase, candidate);
  // C-1117-27: bound but without the article's explanation -> review, no choice from the group of NAOB articles
  let boundSource: string | null;
  try { boundSource = boundNaobSource(boundNaob, candidate.lemma, candidate.pos); }
  catch (error) { throwIfSourceDeferred(); throw refuse(String(error)); }
  if (boundSource) {
    sources.NAOB = boundSource;
    step = 'naob';
  }
  // 2. NAOB, the articles of the same part of speech (read from naob.no)
  const naobPos = NORWEGIAN_POS[candidate.pos];
  if (step === 'none') try {
    // C-1207-19: the search listing and the articles come from the database snapshots (fetched once per analysis)
    const loaded = await loadNaobArticles(String(candidate.lemma ?? '').toLowerCase(), naobPos, cachedNaobFetch(supabase, candidate));
    if (loaded.status === 'ok') {
      // D10 27.10.2026 (agreed, variant B): an R8 group gives ONE article,
      // the same every run (sub-article word, else the lowest number)
      const senses = selectNaobSenses(candidate.lemma, candidate.pos, loaded.parsed,
        { chooseOne: true, subArticles });
      if (senses.status === 'several') throw refuse(`NAOB_SEVERAL_MEANINGS ${senses.slugs.join(',')}`);
      if (senses.status === 'one' || senses.status === 'r8') {
        sources.NAOB = senses.text;
        step = senses.status === 'one' ? 'naob' : 'naob_r8';
        if (senses.status === 'r8' && senses.choice) naobChoice = senses.choice;
        // C-1116-18 (G4): the lowest number is no binding - all articles of the group, the AI names the one used
        if (senses.status === 'r8' && senses.choice?.reason === 'lowest_number') {
          const all = selectNaobSenses(candidate.lemma, candidate.pos, loaded.parsed);
          if (all.status === 'r8') { sources.NAOB = all.text; naobChoice = undefined; senseChoiceRequired = true; }
        }
      }
    }
  } catch (naobError) { throwIfSourceDeferred();
    const text = naobError instanceof Error ? naobError.message : String(naobError);
    if (text.includes('NAOB_SEVERAL_MEANINGS')) throw naobError;
    // C-1207-19 (decided 10.12.2026, D73): NAOB that did not answer is a technical outcome (retried), not "skip NAOB"
    if (naobError instanceof SourceCheckIncomplete || isSourceReadFailure(naobError)) throw naobError;
    // NAOB not reachable: the next steps decide (never a wrong source)
    console.warn('ai-enrichment-worker: NAOB step skipped', candidate.id, text.slice(0, 200));
  }
  // 3./4. Wiktionary or Lexin (only this part of speech). R7: chosen by what they give (chooseFallbackSource): a
  // structured record beats a page excerpt; Lexin records with Lexin's Ukrainian translation first
  // C-1117-26 (R8/R9): with a homograph card no Wiktionary section (it describes both words) and no Lexin excerpt
  let fallback: FallbackChoice | null = null;
  let wikiStructured = false;
  if (step === 'none') {
    const lexinSenses = sourceSensesText(candidate, 'Lexin');
    const wikiSenses = candidate.lexinOwnEntries ? null : sourceSensesText(candidate, 'Wiktionary')?.text ?? null;
    fallback = chooseFallbackSource({ wiktionarySenses: wikiSenses,
      wiktionaryExcerpt: candidate.lexinOwnEntries ? null : wiktionaryPosExcerpt(candidate.wiktionaryContext ?? null, candidate.pos),
      lexinSenses: lexinSenses?.text ?? null,
      lexinExcerpt: candidate.lexinOwnEntries ? null : lexinPosExcerpt(candidate.lexinContext, candidate.pos) });
    if (fallback.step === 'wiktionary' && fallback.text) { sources.Wiktionary = fallback.text; step = 'wiktionary'; wikiStructured = fallback.structured; }
    if (fallback.step === 'lexin' && fallback.text) {
      sources.Lexin = fallback.text; step = 'lexin';
      if (fallback.structured && (lexinSenses?.homonyms ?? 0) > 1) senseChoiceRequired = true;
    }
  }
  // D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1): the Russian Lexin entry
  // of this headword and POS is added as a hint whatever step gave the sources
  // (step 'lexin_ru' when it is the only one); "≈" stays.
  // C-1117-26: not for a homograph card (the Russian entries cannot be bound to one lexeme_id)
  const lexinRu = candidate.lexinOwnEntries ? null : await lexinRuHintOf(supabase, candidate);
  if (lexinRu) sources.Lexin_ru = lexinRu;
  const evidenceStep: string = step === 'none' && lexinRu ? 'lexin_ru' : step;
  // 5. the sentence of the text: not used yet. 6. nothing: AI from lemma + POS.
  // D10 27.10.2026 (agreed): the card's own article that has no explanation
  // (the one loadSelectedContext chose); recorded so the completion check
  // accepts this translation while the card has only this article. When it
  // cannot be read, nothing is recorded (the old behaviour).
  let articleIds: string[] | undefined;
  try { articleIds = [selectedArticle(candidate.verificationEvidence, candidate.pos)]; } catch { throwIfSourceDeferred(); articleIds = undefined; }
  candidate.selectedContext = noArticleContext(candidate.lemma, candidate.pos, sources,
    { allowEmpty: true, step: evidenceStep, note: ARTICLE_WITHOUT_EXPLANATION, naobChoice, articleIds, subArticles, subArticleUsage,
      ...(fallback && fallback.available.length > 1 ? { cascadeChoice: { chosen: fallback.reason, offered: fallback.available } } : {}),
      ...(senseChoiceRequired ? { senseChoiceRequired: true } : {}),
      // C-1117-05: the step that gave the sources is the basis (NAOB / Lexin); Wiktionary only is no basis
      ...(step === 'naob' || step === 'naob_r8' ? { basisSource: 'NAOB' } : step === 'lexin' ? { basisSource: 'Lexin' } : step === 'wiktionary' && wikiStructured ? { basisSource: 'Wiktionary' } : {}),
      ...(sensesTruncatedOf(candidate) ? { sensesTruncated: sensesTruncatedOf(candidate)! } : {}) });
  return requested;
}

// D10 07.11.2026 (agreed, D10_lexin_ru_fallback_v1): the Lexin bokmål-russisk
// entry of this headword and POS (Russian + English) as a hint text for AI.
// Read once per candidate; Lexin not reachable or nothing found = no hint
// (the old behaviour). Only used on the "≈" paths.
const LEXIN_FINDWORDS_URL = 'https://editorportal.oslomet.no/api/v1/findwords';
export async function lexinRuHintOf(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<string | null> {
  if (candidate.lexinRuHint !== undefined) return candidate.lexinRuHint;
  candidate.lexinRuHint = null;
  const lemma = String(candidate.lemma ?? '').toLowerCase().trim().replace(/\s+/g, ' ');
  if (!lemma) { candidate.lexinRuOutcome = { outcome: 'no_result', sha256: null, basis: false }; return null; }
  // C-1207-19 stage B: the answer is kept in d10_lexin_response_cache_v1 (fetched once per analysis) and read back with its
  // content SHA; the outcome is recorded: received / no_result (Lexin answered without an entry) / source_unavailable
  const args = { query: lemma, lang: 'ru_hint:' + LEXIN_RU_LANG, include_eng: false };
  try {
    const read = cardReader(supabase, candidate);
    let r = await read('lexin_response', args, 'LEXIN_RU_READ_FAILED', false);
    const since = await jobStartedAtOf(supabase, candidate.jobId);
    // a stored answer that is not a recognized Lexin answer (e.g. an empty body saved earlier) is no snapshot: asked again
    if (!r.rows.length || !lexinValue(r.meta?.response?.findwords) || !freshSince(r.meta?.fetched_at, since)) {
      const response = await sourceFetch(lexinUrl(LEXIN_FINDWORDS_URL, lemma, LEXIN_RU_LANG, false), {
        headers: { Accept: 'application/json, text/plain, */*', Origin: 'https://lexin.oslomet.no',
          Referer: 'https://lexin.oslomet.no/', 'Cache-Control': 'no-cache',
          'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36' },
        signal: AbortSignal.timeout(8000),
      });
      if (!response.ok) throw new Error(`LEXIN_RU_HTTP_${response.status}`);
      // C-1207-19 fix (review 10.12): only a recognized Lexin answer is saved - sections with nodes, or a well-formed
      // answer without sections (no_result); an empty body, broken JSON or an unknown structure is source_unavailable
      const answer = lexinAnswer(await response.text());
      if (!answer) throw new Error('LEXIN_RU_ANSWER_NOT_RECOGNIZED');
      const { error } = await supabase.rpc('d10_lexin_cache_put_v1', { p_query: lemma, p_lang: args.lang, p_include_eng: false,
        p_response: { findwords: answer.value } });
      if (error) throw new Error(`LEXIN_RU_CACHE_SAVE_FAILED: ${error.message}`);
      r = await read('lexin_response', args, 'LEXIN_RU_READ_FAILED', false);
      if (!r.rows.length || !lexinValue(r.meta?.response?.findwords)) throw new Error('LEXIN_RU_CACHE_SAVE_FAILED: not in the cache after the fetch');
    }
    candidate.lexinRuEntry = r.entry;
    const known = lexinValue(r.meta?.response?.findwords)!;
    candidate.lexinRuHint = known.kind === 'answer' ? russianHint(lexinNodes(known.value), lemma, cardPosForLexin(candidate.pos)) : null;
    candidate.lexinRuOutcome = { outcome: candidate.lexinRuHint ? 'received' : 'no_result',
      sha256: candidate.lexinRuHint ? await sha256Hex(candidate.lexinRuHint) : null, basis: false };
  } catch (error) { throwIfSourceDeferred();
    candidate.lexinRuHint = null;
    candidate.lexinRuOutcome = { outcome: 'source_unavailable', sha256: null, basis: false };
    console.warn('ai-enrichment-worker: Lexin ru hint skipped', candidate.id,
      (error instanceof Error ? error.message : String(error)).slice(0, 200));
  }
  return candidate.lexinRuHint;
}

// C-1117-26 (R8/R9, agreed 17.11.2026): the Lexin entries bound to this card when the word has a homograph card of the
// same part of speech (second card key, or another lexeme of the same lemma and POS). Read once per candidate. A read
// error leaves an empty set: then no Lexin entry is used (never one of the other card).
async function loadLexinOwnEntries(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<void> {
  if (candidate.lexinOwnEntries !== undefined) return;
  candidate.lexinOwnEntries = null;
  if (candidate.kind !== 'lexeme') return;
  // C-1207-19: the siblings and the card's Lexin rows from the reads of the word basis (a read failure is technical)
  const homograph = !!candidate.homographKey || (await wordSiblings(supabase, candidate)).length > 0;
  if (!homograph) return;
  const card = await wordCard(supabase, candidate);
  candidate.lexinOwnEntries = new Set(card.translations.filter((r: any) => r.source === 'lexin' && r.translation_type === 'primary' &&
    r.source_entry_id != null).slice(0, 200).map((r: any) => String(r.source_entry_id)));
}

// D10 24.10.2026: the NAOB article a card is bound to (division of a noun
// without an Ordbøkene article). Read once per candidate; a missing function
// (migration not applied) or an error = no binding, the old behaviour.
async function naobBindingOf(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
): Promise<{ slug: string; definition: string | null } | null> {
  if (candidate.kind !== 'lexeme') return null;
  if (candidate.naobBinding !== undefined) return candidate.naobBinding;
  // C-1119-11 (W25): a read error throws (retry), it is never cached as "no binding"; C-1207-19: read with the basis
  let rows: any[];
  try { rows = (await cardReader(supabase, candidate)('naob_binding', { lexeme_id: candidate.id }, 'NAOB_BINDING_READ_FAILED')).rows; }
  catch (error) { throwIfSourceDeferred(); return (candidate.naobBinding = naobBindingFromRpc(null, error)); }
  candidate.naobBinding = naobBindingFromRpc(rows, null);
  return candidate.naobBinding;
}

// D10 15.10.2026: evidence of a card whose check found several articles,
// narrowed to the ONE article the card is bound to. Only when that article
// is one of the articles the check found (or the check listed none) and the
// binding is unique for the card's part of speech. Otherwise null.
export function evidenceWithBoundArticle(evidence: any, pos: string | null,
  boundIds: Array<number | string>): any | null {
  const ids = [...new Set(boundIds.map(String))].filter((id) => /^[1-9][0-9]*$/.test(id));
  if (!pos || ids.length !== 1) return null;
  const source = evidence?.Ordbokene;
  if (!source || (source.status !== 'done' && source.status !== 'partial')) return null;
  const raw = source.evidence?.raw_preview ?? {};
  const seen = [...(Array.isArray(raw.article_ids) ? raw.article_ids : []),
    ...(Array.isArray(raw.candidate_article_ids) ? raw.candidate_article_ids : [])].map(String);
  if (seen.length > 0 && !seen.includes(ids[0])) return null;
  return {
    ...evidence,
    Ordbokene: {
      ...source,
      status: 'done',
      evidence: { ...(source.evidence ?? {}), raw_preview: { ...raw, dictionary_code: 'bm', pos,
        article_ids: [ids[0]], article_selection: 'bound_card_article' } },
    },
  };
}

async function boundArticleContext(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
): Promise<string | null> {
  if (candidate.kind !== 'lexeme') return null;
  // C-1207-19: the bindings and the bound article are read with the basis; a failure to get them is technical (D73),
  // never a reason to take another path (was: any error -> null -> the no-article path)
  const data = (await cardReader(supabase, candidate)('morph_bindings', { lexeme_id: candidate.id }, 'WORD_BASIS_READ_FAILED')).rows;
  const ids = (data as any[]).filter((row) => row?.lexeme_id === candidate.id &&
    row?.dictionary_code === 'bm' && row?.pos === candidate.pos).map((row) => row.article_id);
  const evidence = evidenceWithBoundArticle(candidate.verificationEvidence, candidate.pos, ids);
  if (!evidence) return null;
  try {
    return await loadSelectedContext(evidence, candidate.lemma, candidate.pos, ordbokeneArticleSource(supabase, candidate));
  } catch (error) { throwIfSourceDeferred();
    if (isSourceReadFailure(error)) throw error;
    return null;
  }
}

// D10 15.10.2026 (rule R12, agreed): a word without its own Ordbøkene
// article gets AI translations only. Example and notes cannot be made for it,
// so they are not "missing" (otherwise the job auditor heals them forever and
// the chain fails with NO_ARTICLE_NOTHING_TO_TRANSLATE). Words with an
// article, expressions and words the no-article rule does not admit
// (second card, homograph group, Ordbøkene not answered) are unchanged.
export function noArticleFieldScope(missing: string[], evidence: unknown, pos: string | null,
  homographKey: string | null, hasSibling: boolean): string[] {
  try {
    selectedArticle(evidence, pos);
    return missing; // own article: unchanged
  } catch { throwIfSourceDeferred();
    // no unique article id: the no-article rule decides below
  }
  if (noArticleBlocker(evidence, pos, homographKey, hasSibling)) return missing;
  // D10 11.11.2026 (agreed): translation + example for every "≈" word (notes stay out)
  return missing.filter((field) => field === 'translation_ua' || field === 'translation_en' || field === 'example');
}

async function scopeMissingForNoArticle(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  missing: string[],
): Promise<string[]> {
  if (candidate.kind !== 'lexeme' || missing.length === 0) return missing;
  if (missing.every((field) => field === 'translation_ua' || field === 'translation_en')) return missing;
  // D10 24.10.2026: a card bound to its own NAOB article is scoped like a
  // single no-article word (its siblings are told apart by the article).
  const naob = await naobBindingOf(supabase, candidate);
  if (naob?.definition) {
    return noArticleFieldScope(missing, candidate.verificationEvidence, candidate.pos, null, false);
  }
  let hasSibling = false;
  if (!candidate.homographKey) {
    try { hasSibling = (await wordSiblings(supabase, candidate)).length > 0; }
    catch { throwIfSourceDeferred(); return missing; } // cannot decide: unchanged behaviour
  }
  return noArticleFieldScope(missing, candidate.verificationEvidence, candidate.pos,
    candidate.homographKey ?? null, hasSibling);
}

// Собирает единый текстовый блок из обоих источников для промпта — если
// оба присутствуют, они помечены заголовками, чтобы модель не путала их
// (NAOB — связный текст на норвежском, Lexin — сырой JSON с типами узлов).
function buildDictionaryContext(naob: string | null, lexin: string | null): string | null {
  const parts: string[] = [];
  if (naob) parts.push(`[NAOB]\n${naob}`);
  if (lexin) parts.push(`[Lexin, raw JSON — may be truncated, "E-def"/"N-eks" fields hold definitions/examples]\n${lexin}`);
  return parts.length > 0 ? parts.join('\n\n') : null;
}

// ФИКС (15.08.2026): грубый пост-фильтр на грамматическое согласование
// перевода с заявленным POS. Не претендует на лингвистическую строгость
// (могут быть ложные срабатывания на многословных фразах с "to" внутри,
// например "used to X") — задача не отфильтровать 100% ошибок, а поймать
// самый частый и самый дешёвый в обнаружении класс: глагольный инфинитив,
// записанный как перевод noun/adjective/adverb (см. кейсы blande/koke/
// doble/fryse в job 13ae6d23, 15.08.2026).
function looksLikeWrongPos(pos: string | null, translationsEn: string[], translationsUa: string[]): boolean {
  if (pos !== 'noun' && pos !== 'adjective' && pos !== 'adverb') return false;

  const enLooksLikeVerb = translationsEn.some((t) => /^to\s+\w/i.test(t.trim()));
  const uaLooksLikeVerb = translationsUa.some((t) => {
    const trimmed = t.trim();
    if (trimmed.includes(' ')) return false; // многословные фразы не проверяем этой эвристикой
    return /(ти|тись|тися)$/i.test(trimmed);
  });

  return enLooksLikeVerb || uaLooksLikeVerb;
}

function extractGeminiText(data: any): string {
  return (
    data?.candidates?.[0]?.content?.parts
      ?.map((p: any) => p.text ?? '')
      .join('') ?? ''
  );
}

function parseJsonFromText(text: string): any {
  const cleaned = text
    .replace(/^```json\s*/i, '')
    .replace(/^```\s*/i, '')
    .replace(/```$/i, '')
    .trim();

  const arrStart = cleaned.indexOf('[');
  const arrEnd = cleaned.lastIndexOf(']');
  const objStart = cleaned.indexOf('{');
  const objEnd = cleaned.lastIndexOf('}');

  if (arrStart !== -1 && arrEnd !== -1 && (objStart === -1 || arrStart < objStart)) {
    return parseAnswerJson(cleaned.slice(arrStart, arrEnd + 1));   // C-1217-03
  }

  if (objStart === -1 || objEnd === -1) {
    throw new Error(`AI returned non-JSON: ${text.slice(0, 500)}`);
  }

  return parseAnswerJson(cleaned.slice(objStart, objEnd + 1));
}

// D10 15.10.2026: AI evidence written by the current review policy
// (with or without an Ordbøkene article). Anything else is an old artifact.
function hasCurrentAiEvidence(row: any): boolean {
  const evidence = row?.enrichment_evidence;
  const review = evidence?.review;
  if (evidence?.version !== QUALITY_VERSION || review?.status !== 'accepted' ||
      review.version !== QUALITY_VERSION || review.policy_version !== REVIEW_POLICY_VERSION ||
      !['ai_reviewed', 'ai_reviewed_no_article'].includes(evidence.status)) return false;
  const proposal = review.approved_proposal;
  if (!Array.isArray(proposal?.missing) || !proposal?.answer) return false;
  if (typeof row.translation === 'string') {
    const field = row.language_code === 'uk' ? 'translation_ua' : row.language_code === 'en' ? 'translation_en' : null;
    return field !== null && proposal.missing.includes(field) && Array.isArray(proposal.answer[field]) &&
      proposal.answer[field].some((value: unknown) => typeof value === 'string' && value.trim() === row.translation.trim());
  }
  return proposal.missing.includes('example') &&
    typeof row.example_text === 'string' && typeof row.translation_uk === 'string' &&
    proposal.answer.example_nb?.trim() === row.example_text.trim() &&
    proposal.answer.example_translation_ua?.trim() === row.translation_uk.trim();
}

function isAuthoritative(translationRow: any): boolean {
  const source = String(translationRow?.source ?? '').toLowerCase();
  return source.length > 0 && !NON_AUTHORITATIVE_SOURCES.includes(source);
}

function isUsableForCompleteness(row: any): boolean {
  const value = String(row?.translation ?? row?.value ?? '').trim();
  return value.length > 0;
}

function pickBestTranslation(translations: any[] | null, languageCode: 'uk' | 'en'): string | null {
  const rows = (translations ?? [])
    .filter((t: any) => t.language_code === languageCode && t.translation?.trim())
    .sort((a: any, b: any) => {
      const priority = (s: string) => {
        const src = String(s ?? '').toLowerCase();
        if (src === 'manual_verified') return 1;
        if (src === 'lexin') return 2;
        if (src === 'ai_fallback') return 3;
        return 9;
      };

      const ap = priority(a.source);
      const bp = priority(b.source);
      if (ap !== bp) return ap - bp;

      return Number(a.translation_rank ?? 999) - Number(b.translation_rank ?? 999);
    });

  return rows[0]?.translation?.trim() ?? null;
}

function aiResponseSchema(batch: boolean) {
  const properties: Record<string, unknown> = {
    // C-1117-06: up to two (main sense + a second sense); the count is checked by the code (twoTranslationsAllowed)
    translation_ua: { type: 'ARRAY', nullable: true, maxItems: 2, items: { type: 'STRING' } },
    translation_en: { type: 'ARRAY', nullable: true, maxItems: 2, items: { type: 'STRING' } },
    example_nb: { type: 'STRING', nullable: true },
    example_translation_ua: { type: 'STRING', nullable: true },
    example_highlights_nb: { type: 'ARRAY', items: { type: 'STRING' } },
    example_highlights_uk: { type: 'ARRAY', items: { type: 'STRING' } },
    notes_ua: { type: 'STRING', nullable: true },
    // C-1116-18: which sense / source record the translation renders (proposal; the review checks it)
    sense_ref: { type: 'STRING', nullable: true },
    // C-1117-05: one sense id per translation (sense_refs[0] = main sense) and the sentence fragment that decided it
    sense_refs: { type: 'ARRAY', items: { type: 'STRING' } },
    main_sense_evidence: { type: 'STRING', nullable: true },
    // C-1130 T-1: an honest refusal from the closed list (APPROXIMATE_PATH_RULE) with its reason; empty otherwise
    refusal_code: { type: 'STRING', nullable: true },
    refusal_reason: { type: 'STRING', nullable: true },
  };
  if (batch) { properties.ref = { type: 'INTEGER' }; properties.lemma = { type: 'STRING' }; }
  const object = { type: 'OBJECT', properties, required: Object.keys(properties) };
  return batch ? { type: 'ARRAY', items: object } : object;
}

async function callGeminiSingle(input: {
  lemma: string;
  display_form: string | null;
  pos: string | null;
  missing: string[];
  existing_english_translation: string | null;
  authoritative_dictionary_context: string | null;
  max_variants: number;
}) {
  const apiKey = Deno.env.get('GEMINI_API_KEY');
  // ФИКС (12.08.2026): дефолт-fallback обновлён на дешёвую модель —
  // gemini-2.5-flash ($0.30/$2.50 за 1M токенов) заметно дороже
  // gemini-2.5-flash-lite ($0.10/$0.40) при сопоставимой пригодности для
  // этой задачи (генерация переводов/примеров, не сложные рассуждения).
  // Реальная модель обычно берётся из переменной окружения GEMINI_MODEL
  // (сейчас выставлена в 'gemini-2.5-flash-lite') — это именно fallback
  // на случай, если секрет почему-то не применится, чтобы откат по
  // умолчанию тоже был на дешёвую модель, а не на дорогую (и тем более
  // не на модель, отключающуюся 16.10.2026).
  const model = Deno.env.get('GEMINI_MODEL') ?? 'gemini-2.5-flash-lite';

  if (!apiKey) throw new Error('Missing GEMINI_API_KEY');

  const ukrainianInstruction = input.existing_english_translation
    ? `
For Ukrainian translation:
- Translate the selected main sense of the Norwegian own basis. English is a hint, never a replacement for that basis:
  "${input.existing_english_translation}"
- Prefer natural learner-dictionary Ukrainian, not literal wording.
- ${SHORT_EQUIVALENT_RULE}
- ${EXPLANATION_READING_RULE}- ${EXAMPLE_SENTENCE_RULE}- ${GENERATE_WORDING_RULE}- An equivalent of an expression cited with an infinitive verb is an infinitive too («вийти з-під контролю», never «вийшов …» / «вийшло …»).
- Return AT MOST ${input.max_variants} meanings, ordered from most to least common.
`
    : `
For Ukrainian translation:
- No English meaning is available.
- Translate from the selected own Norwegian basis; use the lemma and POS only under the documented approximate fallback policy.
- Prefer natural learner-dictionary Ukrainian, not literal wording.
- ${SHORT_EQUIVALENT_RULE}
- ${EXPLANATION_READING_RULE}- ${EXAMPLE_SENTENCE_RULE}- ${GENERATE_WORDING_RULE}- An equivalent of an expression cited with an infinitive verb is an infinitive too («вийти з-під контролю», never «вийшов …» / «вийшло …»).
- Return AT MOST ${input.max_variants} meanings, ordered from most to least common.
`;

  const dictionaryContextBlock = input.authoritative_dictionary_context
    ? `
Dictionary context for this lemma (selected Bokmål article, or expression search
results, each labeled), use this as ground truth over your own knowledge.
It may list several senses mixed together for different parts of speech of
the same lemma — extract and translate ONLY the sense that matches POS
"${input.pos ?? 'unknown'}", ignore senses belonging to a different part of
speech. Lexin entries are raw JSON and may be truncated mid-entry:
"""
${input.authoritative_dictionary_context}
"""
`
    : `
No authoritative dictionary context is available for this lemma — rely on
your own knowledge, but stay conservative (see accuracy note above).
`;

  const prompt = `For each requested example also return example_highlights_nb and example_highlights_uk: arrays of exact unique substrings of the respective sentences that realize the target word/expression. Include its inflected forms and pronoun slot realizations. ${HIGHLIGHT_RULE} For a discontinuous expression use separate fragments, excluding unrelated intervening words. Each fragment must start/end at word boundaries and occur exactly once. A target word repeated right next to itself (an intensifying «lyse lyse») is ONE fragment covering the whole repetition; the same in Ukrainian. Do not highlight the whole sentence unless the target itself is the whole sentence. Return [] when no example requested. SENSES (C-1116-18): when the context lists senses (ids such as «sense 36320:2» or «sense 52978891») or several dictionary articles, every translation must render exactly ONE of them; return its id (the text after «sense », or the NAOB article slug when that article has no sense ids) in sense_ref. When the context has sense_choice_required and no single record can be justified for this card, return sense_ref empty and the translations empty instead of guessing. Otherwise sense_ref may be empty. Also return sense_refs (the same ids, one per translation, in order). ${MAIN_SENSE_RULE_WORD} SECOND TRANSLATION (C-1117-06): normally exactly one translation per language; never add a second one just to have two. Only when the card's own basis has ANOTHER ordinary sense (no label such as dated, dialectal, rare or specialist) that is clearly different from the main sense and a standard use worth learning, you may add a second translation in each language (same order in Ukrainian and English) that renders it, with its id as sense_refs[1]. Never two translations of one sense, never a sense of another source. In Ukrainian also use [] if the natural translation has no overt counterpart, such as an omitted copula; never alter a correct translation merely to create a highlight.

You are enriching a Norwegian learning dictionary. Accuracy matters more than
coverage: it is better to return one confident meaning than two where the
second is a guess or a rare/literary sense.

Fill ONLY missing fields. If accepted_example is supplied, translate the source sense illustrated by that fixed pair; do not generate or rewrite an example.
Do not replace existing authoritative data.
Do not invent source claims.
Return ONLY valid JSON.

Norwegian lemma: ${input.lemma}
Display form: ${input.display_form ?? input.lemma}
POS: ${input.pos ?? 'unknown'}
Missing fields: ${input.missing.join(', ')}
Existing English translation, if available: ${input.existing_english_translation ?? 'null'}
${dictionaryContextBlock}
${ukrainianInstruction}

CRITICAL: translation_ua and translation_en MUST be grammatically the same
part of speech as POS "${input.pos ?? 'unknown'}". A noun translation must be
a noun phrase (never an infinitive verb like "to mix"). An adjective/adverb
translation must be an adjective/adverb, not a verb. If you are only
confident about a different sense than the one matching this POS, return
null/[] instead of guessing.

Return JSON:
{
  "translation_ua": ["..."],
  "translation_en": ["..."],
  "example_nb": "...",
  "example_translation_ua": "...",
  "example_highlights_nb": ["exact target fragment in example_nb"],
  "example_highlights_uk": ["..."],
  "notes_ua": "..."
}

Rules:
- Ukrainian translations: natural learner-dictionary meanings, MAX ${input.max_variants}, most common sense first.
- English translations: natural learner-dictionary meanings, MAX ${input.max_variants}, most common sense first.
- AI fallback must return exactly ONE equivalent for each requested language. Never add a second synonym or sense. Return [] only when you cannot give a meaning honestly, and then fill refusal_code and refusal_reason.
- ${APPROXIMATE_PATH_RULE}
- Preserve the exact definition: a period/phase is not a moment; a process is not a result.
- When source context includes translation_constraints, obey them for translations AND example translation.
For each requested example also return example_highlights_nb and example_highlights_uk: arrays of exact unique substrings of the respective sentences that realize the target word/expression. Include its inflected forms and pronoun slot realizations. ${HIGHLIGHT_RULE} For a discontinuous expression use separate fragments, excluding unrelated intervening words. Each fragment must start/end at word boundaries and occur exactly once. A target word repeated right next to itself (an intensifying «lyse lyse») is ONE fragment covering the whole repetition; the same in Ukrainian. Do not highlight the whole sentence unless the target itself is the whole sentence. Return [] when no example requested. SENSES (C-1116-18): when the context lists senses (ids such as «sense 36320:2» or «sense 52978891») or several dictionary articles, every translation must render exactly ONE of them; return its id (the text after «sense », or the NAOB article slug when that article has no sense ids) in sense_ref. When the context has sense_choice_required and no single record can be justified for this card, return sense_ref empty and the translations empty instead of guessing. Otherwise sense_ref may be empty. Also return sense_refs (the same ids, one per translation, in order). ${MAIN_SENSE_RULE_WORD} SECOND TRANSLATION (C-1117-06): normally exactly one translation per language; never add a second one just to have two. Only when the card's own basis has ANOTHER ordinary sense (no label such as dated, dialectal, rare or specialist) that is clearly different from the main sense and a standard use worth learning, you may add a second translation in each language (same order in Ukrainian and English) that renders it, with its id as sense_refs[1]. Never two translations of one sense, never a sense of another source. In Ukrainian also use [] if the natural translation has no overt counterpart, such as an omitted copula; never alter a correct translation merely to create a highlight.
- Norwegian example: simple, correct Bokmål.
- Notes in Ukrainian: one short practical sentence.
- If a field is not missing, still include it as null or [].
`.trim();

  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`;

  const aiAt = Date.now();   // C-1207-09: the cost row of this generation
  const usageMeta = { stage: 'generation_single', items: 1, provider: 'gemini' as const, model };
  const res = await sourceFetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'x-goog-api-key': apiKey },
    body: JSON.stringify({
      contents: [{ role: 'user', parts: [{ text: prompt }] }],
      generationConfig: { temperature: 0.2, responseMimeType: 'application/json', responseSchema: aiResponseSchema(false) },
    }),
  });

  if (!res.ok) {
    recordAiUsage(usageMeta, aiAt, 'http_error');
    const text = await res.text().catch(() => '');
    throw new Error(`Gemini HTTP ${res.status}: ${text.slice(0, 500)}`);
  }

  const data = await res.json();
  recordAiUsage(usageMeta, aiAt, 'ok', data);
  return parseJsonFromText(extractGeminiText(data));
}

type BatchInputItem = {
  ref: number;
  lemma: string;
  display_form: string | null;
  pos: string | null;
  missing: string[];
  existing_english_translation: string | null;
  authoritative_dictionary_context: string | null;
  max_variants: number;
  // D10 10.11.2026: reason of the review that rejected the first answer (retry only)
  previous_rejection?: string | null;
  retained_retry_translation?: RetainedRetryTranslation;
  accepted_example?: ReturnType<typeof acceptedExampleFields>;
};

type BatchOutputItem = {
  ref: number;
  lemma?: string | null;
  translation_ua?: string[] | null;
  translation_en?: string[] | null;
  example_nb?: string | null;
  example_translation_ua?: string | null;
  example_highlights_nb?: string[];
  example_highlights_uk?: string[];
  notes_ua?: string | null;
};

// D10 10.11.2026: the review's reason as a short text for the retry prompt
function rejectionReason(diagnostic: unknown): string {
  const d: any = diagnostic;
  // C-1201-05: a code-check rejection carries its rule in words (detail); the reviewer's reason otherwise
  const reason = d?.detail ?? d?.reason ?? d?.review?.reason ?? null;
  return String(reason ?? safeStringify(diagnostic)).slice(0, 500);
}

// C-1207-12: exported for the handler-level test of what the generation request carries
export async function callGeminiBatch(items: BatchInputItem[]): Promise<Map<number, BatchOutputItem>> {
  const apiKey = Deno.env.get('GEMINI_API_KEY');
  // ФИКС (12.08.2026): тот же fallback-дефолт на дешёвую модель, что и в
  // callGeminiSingle выше — см. комментарий там.
  const model = Deno.env.get('GEMINI_MODEL') ?? 'gemini-2.5-flash-lite';

  if (!apiKey) throw new Error('Missing GEMINI_API_KEY');
  requireCallTime(GEMINI_MIN_START_MS, 'generation_batch');   // C-1217-14

  const inputJson = JSON.stringify(
    items.map((it) => ({
      ref: it.ref,
      lemma: it.lemma,
      display_form: it.display_form ?? it.lemma,
      pos: it.pos ?? 'unknown',
      missing: it.missing,
      existing_english_translation: it.existing_english_translation,
      authoritative_dictionary_context: it.authoritative_dictionary_context,
      max_variants: it.max_variants,
      ...(it.accepted_example ? { accepted_example: it.accepted_example } : {}),
      ...(it.previous_rejection ? { previous_rejection: it.previous_rejection } : {}),
    })),
    null,
    2,
  );

  const prompt = `
You are enriching a Norwegian learning dictionary. Accuracy matters more than
coverage: it is better to return one confident meaning than two where the
second is a guess or a rare/literary sense.

Below is a JSON array of Norwegian words/expressions. For EACH item, fill
ONLY the fields listed in its "missing" array. If accepted_example is supplied, translate the exact source sense illustrated by that fixed pair and do not rewrite it. Do not replace existing
authoritative data. Do not invent source claims.

Each item may include "authoritative_dictionary_context" — NAOB and/or Lexin
selected article context for a lexeme, or expression search results. Treat it as
ground truth over your own knowledge when present. It may list several
senses mixed together for different parts of speech of the same lemma —
extract and translate ONLY the sense matching that item's own "pos" field,
ignore senses belonging to a different part of speech. Lexin entries are raw
JSON and may be truncated mid-entry. If "authoritative_dictionary_context"
is null, rely on your own knowledge but stay conservative.

Translate ONLY the meaning given in the item's own dictionary context. A list of
translations of OTHER homograph cards (HOMOGRAPH_CARDS) is there only so you do not
repeat them: those are OTHER meanings and are never a source of meaning for this item.
If an item has "previous_rejection", a reviewer rejected your earlier answer for that
reason: do not repeat the rejected translation; translate the meaning of the context.

CRITICAL: each item's translation_ua/translation_en MUST be grammatically
the same part of speech as that item's own "pos". A noun translation must be
a noun phrase (never an infinitive verb like "to mix"). An adjective/adverb
translation must be an adjective/adverb, not a verb. If you are only
confident about a different sense than the one matching that item's POS,
return null/[] for that item instead of guessing, with refusal_code ONLY_OTHER_POS_KNOWN.

For Ukrainian translation of each item:
- Translate the selected main sense of the own Norwegian basis. If "existing_english_translation" is present, it is a hint to check against that basis, never a replacement for it.
- A retained other-language translation in the context must express the same main sense. If they conflict, return an honest refusal rather than borrowing its sense - EXCEPT when only translation_ua is requested and the context has kept_english_translation: that English comes from a dictionary and may belong to ANOTHER sense. Then translate the main sense of the own basis, never choose the sense by that English and never refuse because of it.
- Without a usable definition, use lemma and POS only under the documented approximate fallback policy.
- Prefer natural learner-dictionary Ukrainian, not literal wording.
- ${SHORT_EQUIVALENT_RULE}
- ${EXPLANATION_READING_RULE}- ${EXAMPLE_SENTENCE_RULE}- ${GENERATE_WORDING_RULE}- An equivalent of an expression cited with an infinitive verb is an infinitive too («вийти з-під контролю», never «вийшов …» / «вийшло …»).
- Each item has its own "max_variants" field — return AT MOST that many
  meanings for THAT item specifically, most common first. Different items
  may have different limits (e.g. expressions typically allow fewer
  variants than single words) — respect each item's own value, do not use
  one limit for the whole batch.

Input items:
${inputJson}

Return ONLY a valid JSON array, one object per input item. Each output
object MUST include BOTH "ref" and "lemma" copied EXACTLY, unchanged, from
the matching input item — these are used to verify your answers were not
mismatched to the wrong word, so copy them verbatim, do not translate or
normalize "lemma".

If you are not confident about a field, return null or [] for that field
rather than guessing — a missing field is fine, a wrong "ref"/"lemma" pairing
is not.

[
  {
    "ref": <same ref as input>,
    "lemma": "<same lemma as input, verbatim>",
    "translation_ua": ["..."],
    "translation_en": ["..."],
    "example_nb": "...",
    "example_translation_ua": "...",
  "example_highlights_nb": ["exact target fragment in example_nb"],
  "example_highlights_uk": ["..."],
    "notes_ua": "..."
  }
]

Rules:
- Ukrainian/English translations: natural learner-dictionary meanings, respect each item's own "max_variants" cap, most common sense first.
- AI fallback must return exactly ONE equivalent for each requested language. Never add a second synonym or sense. Return [] only when you cannot give a meaning honestly, and then fill refusal_code and refusal_reason.
- ${APPROXIMATE_PATH_RULE}
- Preserve the exact definition: a period/phase is not a moment; a process is not a result.
- When source context includes translation_constraints, obey them for translations AND example translation.
For each requested example also return example_highlights_nb and example_highlights_uk: arrays of exact unique substrings of the respective sentences that realize the target word/expression. Include its inflected forms and pronoun slot realizations. ${HIGHLIGHT_RULE} For a discontinuous expression use separate fragments, excluding unrelated intervening words. Each fragment must start/end at word boundaries and occur exactly once. A target word repeated right next to itself (an intensifying «lyse lyse») is ONE fragment covering the whole repetition; the same in Ukrainian. Do not highlight the whole sentence unless the target itself is the whole sentence. Return [] when no example requested. SENSES (C-1116-18): when the context lists senses (ids such as «sense 36320:2» or «sense 52978891») or several dictionary articles, every translation must render exactly ONE of them; return its id (the text after «sense », or the NAOB article slug when that article has no sense ids) in sense_ref. When the context has sense_choice_required and no single record can be justified for this card, return sense_ref empty and the translations empty instead of guessing. Otherwise sense_ref may be empty. Also return sense_refs (the same ids, one per translation, in order). ${MAIN_SENSE_RULE_WORD} SECOND TRANSLATION (C-1117-06): normally exactly one translation per language; never add a second one just to have two. Only when the card's own basis has ANOTHER ordinary sense (no label such as dated, dialectal, rare or specialist) that is clearly different from the main sense and a standard use worth learning, you may add a second translation in each language (same order in Ukrainian and English) that renders it, with its id as sense_refs[1]. Never two translations of one sense, never a sense of another source. In Ukrainian also use [] if the natural translation has no overt counterpart, such as an omitted copula; never alter a correct translation merely to create a highlight.
- Norwegian example: simple, correct Bokmål.
- Notes in Ukrainian: one short practical sentence.
- If a field was not in that item's "missing" list, still include it as null or [].
`.trim();

  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`;

  const aiAt = Date.now();   // C-1207-09: the cost row of this generation
  const usageMeta = { stage: 'generation_batch', items: items.length, provider: 'gemini' as const, model };
  const res = await sourceFetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'x-goog-api-key': apiKey },
    body: JSON.stringify({
      contents: [{ role: 'user', parts: [{ text: prompt }] }],
      generationConfig: { temperature: 0.2, responseMimeType: 'application/json', responseSchema: aiResponseSchema(true) },
    }),
  });

  if (!res.ok) {
    recordAiUsage(usageMeta, aiAt, 'http_error');
    const text = await res.text().catch(() => '');
    throw new Error(`Gemini batch HTTP ${res.status}: ${text.slice(0, 500)}`);
  }

  const data = await res.json();
  recordAiUsage(usageMeta, aiAt, 'ok', data);
  const parsed = parseJsonFromText(extractGeminiText(data));

  if (!Array.isArray(parsed)) {
    throw new Error(`Gemini batch response is not a JSON array: ${JSON.stringify(parsed).slice(0, 300)}`);
  }

  const byRef = new Map<number, BatchOutputItem>();
  for (const entry of parsed) {
    if (entry && typeof entry.ref === 'number') {
      if (byRef.has(entry.ref)) {
        console.warn(`ai-enrichment-worker: duplicate ref ${entry.ref} in batch response, keeping last`);
      }
      byRef.set(entry.ref, entry as BatchOutputItem);
    }
  }

  return byRef;
}

type EntityKind = 'lexeme' | 'expression';

// ФИКС (15.08.2026): per-kind лимит вариантов перевода — выражения почти
// всегда переводятся однозначно, в отличие от многозначных слов. См.
// комментарий в шапке файла.
const DEFAULT_MAX_TRANSLATION_VARIANTS = 1;
const EXPRESSION_MAX_TRANSLATION_VARIANTS = 1;

// C-1117-08: with a main-sense refusal, the unknown / unclassified Ordbokene labels of the basis ('' = none)
function labelBlockOf(candidate: { selectedContext?: string | null }, rejection: unknown): string {
  if (rejection !== 'AI_MAIN_SENSE_UNDETERMINED' || !candidate.selectedContext) return '';
  try { return blockingUndecidedLabels(JSON.parse(candidate.selectedContext)); } catch { throwIfSourceDeferred(); return ''; }
}

function maxVariantsFor(kind: EntityKind): number {
  return kind === 'expression' ? EXPRESSION_MAX_TRANSLATION_VARIANTS : DEFAULT_MAX_TRANSLATION_VARIANTS;
}

// C-1117-06: the cap given to the AI for a word: 2 when its own basis offers a second sense, otherwise as before
function maxVariantsForCandidate(candidate: { kind: EntityKind; selectedContext?: string | null }): number {
  if (candidate.kind !== 'lexeme' || !candidate.selectedContext) return maxVariantsFor(candidate.kind);
  try {
    const context = JSON.parse(candidate.selectedContext);
    if (context.kept_english_translation || context.kept_ukrainian_translation || context.one_translation_only) return 1;
    return secondTranslationPossible(context) ? 2 : maxVariantsFor(candidate.kind);
  }
  catch { throwIfSourceDeferred(); return maxVariantsFor(candidate.kind); }
}

type EntityCandidate = {
  kind: EntityKind;
  id: string;
  jobId?: string | null;
  // C-1117-04: where this card's word stood in the analysed text (or why there is no sentence)
  usageContext?: unknown;
  lexemeId: string | null;
  lemma: string;
  displayForm: string | null;
  pos: string | null;
  notes: string | null;
  verificationStatus: string | null;
  naobContext: string | null;
  lexinContext: string | null;
  verificationEvidence?: unknown;
  // D10 15.10.2026: second homograph card key ('' = main card) and the
  // Wiktionary excerpt, used only by the no-article path.
  homographKey?: string | null;
  wiktionaryContext?: string | null;
  // D10 24.10.2026: own NAOB article (undefined = not read yet)
  naobBinding?: { slug: string; definition: string | null } | null;
  // C-1117-26: the Lexin entry ids bound to THIS card (its own rows) when it has a homograph card; null = no such card
  lexinOwnEntries?: Set<string> | null;
  // D10 07.11.2026: Lexin bokmål-russisk hint (undefined = not read yet)
  lexinRuHint?: string | null;
  selectedContext?: string;
  // C-1207-18: the fingerprint of the source context as built from the database (before the per-call layers) and the
  // fields it was built for; compared with a fresh rebuild right before a kept review verdict is published
  basisSha?: string | null;
  basisMissing?: string[];
  // C-1207-19: the reads of the expression basis with their fingerprints, and the continuation a kept verdict is
  // published from (the guarded publication rechecks the reads and closes the continuation in its transaction)
  basisManifest?: BasisRead[];
  publishContinuation?: PublishContinuation | null;
  // C-1207-19 stage B: what the word basis read gave (memo for this call; reset by the loader and by the recheck)
  wordRowNotes?: string | null;
  reviewMark?: { reason: string; recorded_at: string } | null;
  siblingRows?: any[];
  wordCardRows?: { translations: any[]; examples: any[] };
  // the source snapshots given to the model (Ordbøkene article: dictionary, article_id, json_sha256 of the payload) and
  // the Lexin_ru outcome (received / no_result / source_unavailable with the SHA of the hint actually passed)
  ordbokeneSnapshots?: Array<{ provider: 'Ordbokene'; dictionary: string; article_id: string; json_sha256: string; fetched_at: string | null }>;
  lexinRuOutcome?: { outcome: 'received' | 'no_result' | 'source_unavailable'; sha256: string | null; basis: boolean };
  lexinRuEntry?: BasisRead;
  revalidateAi?: boolean;
  // D10 27.10.2026: two-gender noun rule for its AI example (undefined = not read)
  genderRule?: GenderRule | null;
  // D10 27.10.2026: other cards of the same lemma and part of speech
  // (undefined = not read; [] = none)
  homographSiblings?: SiblingCard[];
  qualityReview?: Record<string, unknown>;
  qualityDiagnostic?: Record<string, unknown>;
  // D10 10.11.2026: reason of the first review rejection of a word, kept for its retry
  retryReason?: string;
  // C-1206-07: every generation request of this card in this call, as sent (one per attempt)
  generationRequests?: GenerationRequestRecord[];
  // C-1216-18: the job gives this item no further attempt after this call
  finalAttempt?: boolean;
  // C-1116-09 (G7): the translation that was there before this rewrite and the review that refused it
  g7Old?: { rows: Array<{ id: string; language_code: string; evidence: any; translation?: string; updated_at?: string | null;
    translation_rank?: number | null }>; reason: string; code?: string; retoldOnly?: boolean };
  // C-1207-13: the NAOB article identities used for the basis comparison, and the proven continuity of the old basis
  basisFacts?: NaobBasisFacts;
  basisContinuity?: BasisContinuity;
  // C-1116-09: true while the kept translation is written again (its example is made right after, not removed)
  g7KeepingNow?: boolean;
  // C-1123-35: the card's own translation an example must illustrate (kept AI translation or a dictionary one);
  // set once - the generation context and the review answer carry it
  keptTranslation?: { uk: string[]; en: string[]; senseRefs: string[] };
  // R8: what G7 did with the old AI translation (kept / reordered / regenerated:<why>); unset = a new translation
  g7Outcome?: string;
  // C-1127: translated dictionary examples of unknown sense, reviewed against the card's translation before an AI
  // example is made (checkExampleCandidates)
  exampleCandidates?: Array<{ id: string; example_nb: string; translation_uk: string; evidence: Record<string, unknown> }>;
  diagnoseOnly?: boolean;
  // C-1207-08: the G7 review of this card was deferred (time budget / timeout / claimed): no generation in this call
  reviewDeferred?: boolean;
  lexinEnglish?: { accepted: string[] };   // C-1216-05: the Lexin entries proven to be of the selected sense
};

function getOwnKeyColumn(candidate: EntityCandidate): 'lexeme_id' | 'expression_id' {
  return candidate.kind === 'expression' ? 'expression_id' : 'lexeme_id';
}

export async function loadExpressionContext(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate): Promise<void> {
  // C-1207-19: every read of the basis returns its rows with their fingerprint (one query); the manifest of this call
  const manifest: BasisRead[] = [];
  candidate.basisManifest = manifest;
  const read = basisReader((name, args) => supabase.rpc(name, args), manifest);
  const data = (await read('expression_row', { id: candidate.id }, 'AI_EXPRESSION_CONTEXT_READ_FAILED'))[0];
  if (!data) throw new Error('AI_EXPRESSION_CONTEXT_READ_FAILED: no row');
  if (data.lemma !== candidate.lemma) throw new Error('AI_EXPRESSION_IDENTITY_MISMATCH');
  // Source-check evidence owns the fresh article snapshot; catalog promotion may retain legacy evidence.
  const checkRows = await read('latest_check', { expression_id: data.id }, 'AI_EXPRESSION_SOURCE_CHECK_READ_FAILED');
  if (checkRows[0]?.history_limit === true) throw new Error('AI_EXPRESSION_SOURCE_HISTORY_LIMIT: explicit job scope required');
  const current = checkRows[0];
  if (current) {
    if (!usableExpressionCheck(current)) throw new Error('AI_EXPRESSION_SOURCE_CHECK_INCOMPLETE');
    const ids = current.evidence?.raw_preview?.article_ids;
    data.verification_evidence = { ...(data.verification_evidence ?? {}), Ordbokene: {
      status: current.status === 'partial' && current.found === false ? 'done' : current.status, found: current.found, quality: current.quality,
      registered_entry: current.registered_entry, whole_unit_match: current.whole_unit_match,
      component_match: current.component_match, usage_match: current.usage_match,
      evidence: current.evidence,
      ...(Array.isArray(ids) && ids.length === 1 ? { article_id: String(ids[0]) } : {}),
    } };
  }

  // C-1207-04 (decided 07.12.2026, review of the chain): the published NAOB glosses of the catalog row (raw_sources)
  // are a generation basis only while the latest publication of their address still has them (address + anchor +
  // expression); the current text is used. The others stay in the card (published content is not changed) but are no
  // basis or hint - and with no current own explanation the current reads below run (needsNaobReferenceGlosses).
  if (data.raw_sources?.source === 'NAOB' && Array.isArray(data.raw_sources?.glosses) && data.raw_sources.glosses.length) {
    const raw = data.raw_sources.glosses as any[];
    const rawSlugs = [...new Set(raw.map((g) => g?.slug).filter((s: unknown) => typeof s === 'string' && s))].slice(0, 10) as string[];
    const rawForms = [...new Set(raw.map((g) => g?.naob_form).filter((s: unknown) => typeof s === 'string' && s))].slice(0, 10) as string[];
    let currentRows: any[] = [];
    if (rawSlugs.length && rawForms.length) {
      currentRows = await read('naob_glosses', { lemmas: rawForms, slugs: rawSlugs, gloss_type: null, with_link: false, limit: 100 },
        'AI_EXPRESSION_NAOB_REFERENCE_READ_FAILED');
    }
    data.raw_sources = currentNaobRawSources(data.raw_sources, currentRows).raw_sources;
  }

  // D10 11.11.2026 (agreed): words NAOB names this expression a synonym of (synonym_candidate_queue: root word,
  // NAOB gloss of the root's sense) - the support for "≈" when the expression has no definition of its own
  let naobSynonymRoots: Array<{ lemma: string; pos: string | null; gloss: string | null }> = [];
  // the database escapes the lemma for ILIKE (as likeLemma did) and orders the hints (the first ten, always the same)
  const syn = await read('synonym_hints', { lemma: String(data.lemma) }, 'AI_EXPRESSION_SYNONYM_READ_FAILED');
  // C-1207-01b: a synonym hint whose NAOB row a later snapshot of its address no longer reproduces (renumbered /
  // replaced article) is not a hint for a new generation; hints without a NAOB row stay as before
  const synGlossIds = [...new Set((syn ?? []).map((r: any) => r.gloss_id).filter((v: unknown) => v != null).map(String))];
  let currentSynGloss = new Set<string>();
  if (synGlossIds.length) {
    const ids = await read('naob_gloss_ids', { ids: synGlossIds }, 'AI_EXPRESSION_SYNONYM_READ_FAILED');
    currentSynGloss = new Set(ids.filter((x: any) => x.current === true).map((x: any) => String(x.id)));
  }
  const synCurrent = (syn ?? []).filter((r: any) => r.gloss_id == null || currentSynGloss.has(String(r.gloss_id)));
  const rootIds = [...new Set(synCurrent.map((r: any) => String(r.source_entity_id)).filter(Boolean))];
  if (rootIds.length) {
    const roots = await read('lexeme_rows', { ids: rootIds }, 'AI_EXPRESSION_SYNONYM_READ_FAILED');
    naobSynonymRoots = (roots ?? []).map((r: any) => ({ lemma: String(r.lemma), pos: r.pos ?? null,
      gloss: (synCurrent.find((x: any) => String(x.source_entity_id) === String(r.id))?.naob_gloss ?? null) }))
      .sort((a, b) => (a.lemma + (a.pos ?? '')).localeCompare(b.lemma + (b.pos ?? '')));
  }
  // C-1119-03: no own explanation in the record (only «se X») -> NAOB's explanation of the same expression elsewhere
  // C-1207-01b (decided 07.12.2026): every gloss read here goes through d10_naob_current_glosses_v1 - only rows of the
  // latest publication of their address (rows a later snapshot no longer reproduces stay in the history and in the
  // published card, but are no basis or hint for a new generation; before: stale_at is null only, no snapshot check).
  let naobReferenceGlosses: unknown[] = [];
  if (needsNaobReferenceGlosses(data)) {
    const currentGlosses = async (lemmas: string[] | null, slugs: string[] | null, type: string,
      withLink = false, limit = 100, anchors: string[] | null = null): Promise<any[]> => {
      return await read('naob_glosses', { lemmas, slugs, gloss_type: type, with_link: withLink, limit, ...(anchors ? { anchors } : {}) },
        'AI_EXPRESSION_NAOB_REFERENCE_READ_FAILED');
    };
    // The infinitive marker may be present in the catalog and absent in the source.
    const bareLemma = String(data.lemma).trim().replace(/^å\s+/i, '');
    const alternateLemma = bareLemma === String(data.lemma).trim() ? 'å ' + bareLemma : bareLemma;
    naobReferenceGlosses = await currentGlosses([String(data.lemma).trim(), alternateLemma], null, 'direct', false, 40);
    // A reference can name another complete expression, e.g. en sterk en -> en sterk/skarp en.
    // Resolve only explicit references of this unit, one hop, against exact cached target headings.
    const expressionReferences = naobExpressionReferences({ ...data, naob_reference_glosses: naobReferenceGlosses });
    if (expressionReferences.length) {
      const targets = await currentGlosses(expressionReferences.map(ref => ref.target_form), null, 'direct', false, 40);
      for (const target of targets) {
        const reference = expressionReferences.find(ref => ref.target_form.trim().toLowerCase() ===
          String(target.expression_lemma ?? '').trim().toLowerCase());
        if (reference) naobReferenceGlosses.push({ ...target, resolved_reference: reference });
      }
    }
    // Follow only explicit local references; the context builder still checks the whole expression.
    const slugs = [...new Set((Array.isArray(data.raw_sources?.glosses) ? data.raw_sources.glosses : [])
      .filter((g: any) => g.type === 'reference')
      .map((g: any) => String(g.gloss ?? '').match(/^se\s+([\p{L}\p{N}_-]+)\s*$/u)?.[1])
      .filter(Boolean))].slice(0, 4) as string[];
    if (slugs.length) naobReferenceGlosses.push(...await currentGlosses(null, slugs, 'direct', false, 100));
    const compared = comparedArticleSlugs({ ...data, naob_reference_glosses: naobReferenceGlosses });   // C-1216-11
    if (compared.length) naobReferenceGlosses.push(...(await currentGlosses(null, compared, 'direct', false, 300))
      .filter((g: any) => sameNaobExpression(g.expression_lemma, data.lemma)));
    // C-1207-01 (decided 07.12.2026): a «se X» reference names its target only by its link - the text «se blå» has no
    // homograph number (query 1013: 0 of 4281 reference texts), so the address above ("blå") does not exist for a word
    // with homographs. The extractor keeps the link (reference_slug = the numbered article, reference_anchor_id = the
    // expression there). Only the row under that anchor, or a row of exactly this expression in that article, is taken;
    // naobReferenceDefinitions still accepts only exactly this expression. Rows without a link keep the path above.
    const links = (await currentGlosses([String(data.lemma).trim(), alternateLemma], null, 'reference', true, 20))
      .filter((l: any) => typeof l.reference_slug === 'string' && l.reference_slug);
    if (links.length) {
      const targets = await currentGlosses(null, [...new Set(links.map((l: any) => String(l.reference_slug)))].slice(0, 4),
        'direct', false, 200);
      const forms = new Set([String(data.lemma).trim().toLowerCase(), alternateLemma.toLowerCase()]);
      for (const target of targets) {
        const link = links.find((l: any) => l.reference_slug === target.naob_slug);
        if (!link) continue;
        const anchored = link.reference_anchor_id && target.anchor_id === link.reference_anchor_id;
        // C-1207-01c: the same expression by its spellings (NAOB writes «være/bli blå for» for «være blå for"; query 1022:
        // the link anchor 52840791 is not the anchor of the target row 52840811, the exact text did not match either)
        if (anchored || forms.has(String(target.expression_lemma ?? '').trim().toLowerCase()) ||
            sameNaobExpression(target.expression_lemma, data.lemma)) {
          naobReferenceGlosses.push({ ...target, via_link: { slug: link.reference_slug, anchor_id: link.reference_anchor_id ?? null } });
        }
      }
      // C-1216-16 (audit 08ac6ffb, sette seg noe fore -> AI_BASIS_LOST): NAOB renumbered its homographs, the link still says
      // fore_3 while its node 52884511 stands in fore_1 (271 links). The node is the identity of the target, the number is
      // only its address: a node not found under the address is read by itself. naobReferenceDefinitions still takes only
      // exactly this expression.
      const lost = [...new Set(links.filter((l: any) => l.reference_anchor_id &&
        !targets.some((t: any) => t.anchor_id === l.reference_anchor_id)).map((l: any) => String(l.reference_anchor_id)))] as string[];
      const byNode = lost.length ? await currentGlosses(null, null, 'direct', false, 40, lost.slice(0, 8)) : [];
      for (const target of byNode) {
        const link = links.find((l: any) => String(l.reference_anchor_id) === String(target.anchor_id));
        // one node under two addresses (1941 of 8440) is one record; two addresses with different explanations prove none
        const at = (slug: string) => JSON.stringify(byNode.filter((t: any) => t.anchor_id === target.anchor_id && t.naob_slug === slug).map((t: any) => t.gloss_text).sort());
        const agreed = byNode.every((t: any) => t.anchor_id !== target.anchor_id || at(t.naob_slug) === at(target.naob_slug));
        if (link && agreed) naobReferenceGlosses.push({ ...target, via_link: { slug: link.reference_slug, anchor_id: link.reference_anchor_id, by_node: true } });
      }
    }
    // C-1207-01c (query 1022): the articles that confirmed this expression in its own NAOB verification (records of
    // the fresh proof: være_1, blå_1) hold its explanation under another spelling («være/bli blå for» in blå_1); the
    // reads by text above compare the text exactly and missed it. Only current rows of those articles, only the same
    // expression by its spellings (naobReferenceDefinitions checks again).
    const naobProof = data.verification_evidence?.NAOB;
    const proofSlugs = naobProof?.status === 'done' && naobProof?.whole_unit_match === true
      ? [...new Set([...(Array.isArray(naobProof?.evidence?.raw_preview?.naob_slugs) ? naobProof.evidence.raw_preview.naob_slugs : []),
          ...(Array.isArray(naobProof?.evidence?.raw_preview?.records) ? naobProof.evidence.raw_preview.records.map((r: any) => r?.slug) : [])]
          .filter((s: unknown) => typeof s === 'string' && s))].slice(0, 4) as string[]
      : [];
    if (proofSlugs.length) {
      const seen = new Set((naobReferenceGlosses as any[]).map((g) => `${g.naob_slug}|${g.anchor_id}`));
      for (const g of await currentGlosses(null, proofSlugs, 'direct', false, 300)) {
        if (!seen.has(`${g.naob_slug}|${g.anchor_id}`) && sameNaobExpression(g.expression_lemma, data.lemma)) {
          naobReferenceGlosses.push({ ...g, via_proof: true });
        }
      }
    }
  }
  let ordbokeneOwnRecords: unknown[] = [];
  let ordbokeneSnapshot: any = null;
  const ob = data.verification_evidence?.Ordbokene;
  const articleId = String(ob?.article_id ?? ob?.evidence?.article_id ?? ob?.evidence?.raw_preview?.article_id ?? '');
  if (ob?.status === 'done' && ob?.whole_unit_match === true && /^\d+$/.test(articleId)) {
    const expected = ob?.evidence?.raw_preview?.snapshot ?? ob?.raw_preview?.snapshot;
    if (expected) {
      const cached = (await read('ordbokene_cache', { article_id: Number(articleId), dictionary_code: 'bm' },
        'ORDBOKENE_EXPRESSION_SNAPSHOT_MISSING'))[0];
      if (!cached) throw new Error('ORDBOKENE_EXPRESSION_SNAPSHOT_MISSING');
      ordbokeneSnapshot = await ownExpressionSnapshot(cached.payload, articleId, data.lemma, cached.fetched_at, expected);
    } else if (ob.quality === 'structured_entry_match' &&
        String(ob.evidence?.dictionary_code ?? '').toLowerCase() === 'bm' &&
        String(ob.evidence?.article_id) === articleId && /^\d+$/.test(String(ob.evidence?.parent_article_id))) {
      const cached = await read('ordbokene_cache', { article_id: Number(articleId), dictionary_code: 'bm' },
        'ORDBOKENE_EXPRESSION_SNAPSHOT_READ_FAILED');
      if (cached.length === 1) ordbokeneSnapshot = await unpinnedExpressionSnapshot(cached[0], articleId, data.lemma);
    }

    const own = await read('ordbokene_candidates', { expression_id: data.id, article_id: Number(articleId) },
      'AI_EXPRESSION_ORDBOKENE_CONTEXT_READ_FAILED');
    if ((own ?? []).length >= 100) throw new Error('AI_EXPRESSION_ORDBOKENE_CONTEXT_TRUNCATED');
    ordbokeneOwnRecords = ordbokeneSnapshot ? [] : own ?? [];
  }
  // the AI content of the card as the review sees it (G7 keeps old values - they must not overwrite a newer write)
  await read('card_content', { expression_id: data.id }, 'AI_EXPRESSION_CONTEXT_READ_FAILED');
  // C-1207-19 stage B: the AI content with its evidence (the earlier main sense, the version a retirement concerns)
  await read('card_ai_content', { expression_id: data.id }, 'AI_EXPRESSION_CONTEXT_READ_FAILED');
  candidate.selectedContext = expressionContext({ ...data, pos: candidate.pos,
    ordbokene_own_records: ordbokeneOwnRecords, ordbokene_snapshot: ordbokeneSnapshot, naob_synonym_roots: naobSynonymRoots,
    naob_reference_glosses: naobReferenceGlosses });
  // C-1216-16: NAOB's own examples at the node of each explanation (read with the basis, only the node of the page)
  const own = JSON.parse(candidate.selectedContext);
  const addresses = [...(own.senses ?? []).map((s: any) => s.address), ...(own.senses ? [] : own.sources ?? [])]
    .filter((a: any) => a?.provider === 'NAOB' && typeof a.slug === 'string' && /^\d+$/.test(String(a.anchor_id ?? '')));
  const nodes = new Map<string, string>();
  for (const id of [...new Set(addresses.map((a: any) => `${a.slug}#${a.anchor_id}`))].slice(0, 4) as string[]) {
    const [slug, anchor_id] = id.split('#');
    const row = (await read('naob_node', { slug, anchor_id }, 'AI_EXPRESSION_NAOB_NODE_READ_FAILED'))[0];
    if (typeof row?.node === 'string') nodes.set(id, row.node);
  }
  candidate.selectedContext = withNaobNodeExamples(candidate.selectedContext, nodes);
}

function buildEntityOrFilter(candidate: EntityCandidate): string {
  const ownKeyColumn = getOwnKeyColumn(candidate);
  const parts = [`${ownKeyColumn}.eq.${candidate.id}`];

  if (candidate.kind === 'expression' && candidate.lexemeId) {
    parts.push(`lexeme_id.eq.${candidate.lexemeId}`);
  }

  return parts.join(',');
}

function applyOwnKeyEq<T extends { eq: (col: string, val: string) => T }>(
  query: T,
  candidate: EntityCandidate,
): T {
  return query.eq(getOwnKeyColumn(candidate), candidate.id);
}

function translationRows(
  candidate: EntityCandidate,
  params: {
    languageCode: 'uk' | 'en';
    list: string[];
    senseRefs?: string[];
    translationType: 'primary' | 'expression_primary';
    writeLexemeId: string | null;
    writeExpressionId: string | null;
    existingEnglishTranslation: string | null;
  },
): Record<string, unknown>[] {
  // Validate ALL row bindings before anything is written (the rows go to d10_publish_word_translations_v1).
  // C-1117-06: each word row also records the sense it renders (sense_ref, in the order of the answer)
  // R8: every row records the expected main sense of today's basis, the sense accepted and what G7 did
  let senseSource: any = null;
  try { senseSource = JSON.parse(candidate.selectedContext!); } catch { throwIfSourceDeferred(); }
  const mainSense = mainSenseRecord(senseSource, params.senseRefs?.[0] ?? null, candidate.g7Outcome ?? null);
  const boundEvidence = (candidate.kind === 'lexeme' ? params.list.map((value, i) => ({
    ...buildEnrichmentEvidence(candidate.selectedContext!, candidate.qualityReview, {
      lexemeId: candidate.id, languageCode: params.languageCode, value }),
    ...(params.senseRefs?.[i] ? { sense_ref: params.senseRefs[i] } : {}) })) : params.list.map(value =>
        expressionEvidence(candidate.selectedContext!, candidate.qualityReview, candidate.id,
          { language_code: params.languageCode, translation: value }))).map((e: any) => ({ ...e, main_sense: mainSense }));
  const noArticle = candidate.kind === 'lexeme' && isNoArticleContext(candidate.selectedContext);
  return params.list.map((translation, i) => {
    const rank = i + 1;
    const isUk = params.languageCode === 'uk';
    return (
      {
        lexeme_id: params.writeLexemeId,
        expression_id: params.writeExpressionId,
        language_code: params.languageCode,
        translation,
        translation_type: params.translationType,
        translation_rank: rank,
        source: AI_SOURCE,
        source_pos: candidate.pos,
        enrichment_evidence: boundEvidence[rank - 1],
        confidence: noArticle ? 'low' : isUk ? (params.existingEnglishTranslation ? 'medium' : 'low') : 'medium',
        notes: noArticle
          ? 'AI fallback without an Ordbøkene article: from part of speech and NAOB/Lexin/Wiktionary context (low reliability, review suggested)'
          : isUk
          ? params.existingEnglishTranslation
            ? 'AI fallback: own-basis Ukrainian translation with English hint'
            : 'AI fallback: translated Ukrainian directly from Norwegian'
          : 'AI fallback: no authoritative English primary translation found',
        updated_at: new Date().toISOString(),
      }
    );
  });

}

// C-1207-19 stage B: the AI example row of a word (published by d10_publish_word_guarded_v1 with the translations)
function buildWordExampleRow(
  candidate: EntityCandidate,
  params: {
    exampleNb: string;
    exampleTranslationUa: string | null;
    writeLexemeId: string | null;
    writeExpressionId: string | null;
  },
): Record<string, any> {
  // D10 27.10.2026 (a2): an example made without an Ordbøkene explanation has
  // no article to bind to; it carries the same low-reliability evidence as
  // its translation ("≈") and no example_binding (example audit: needs review)
  assertCurrentExampleReview(candidate.selectedContext!, {example_nb:params.exampleNb,
    example_translation_ua:params.exampleTranslationUa}, candidate.qualityReview);
  const noArticleExample = candidate.kind === 'lexeme' && isNoArticleContext(candidate.selectedContext);
  const enrichmentEvidence = candidate.kind === 'lexeme'
    ? noArticleExample
      ? { ...buildEnrichmentEvidence(candidate.selectedContext!, candidate.qualityReview), example_basis: 'no_article' }
      : { ...buildEnrichmentEvidence(candidate.selectedContext!, candidate.qualityReview),
        example_binding: createAiExampleBinding(candidate.selectedContext!,candidate.qualityReview,
          {lexemeId:candidate.id,exampleNb:params.exampleNb,translationUk:params.exampleTranslationUa}) }
    : expressionEvidence(candidate.selectedContext!, candidate.qualityReview, candidate.id,
      { example_text: params.exampleNb, translation_uk: params.exampleTranslationUa });
  return {
    lexeme_id: params.writeLexemeId,
    expression_id: params.writeExpressionId,
    language_code: 'nb',
    example_text: params.exampleNb.trim(),
    translation_uk: params.exampleTranslationUa?.trim() ?? null,
    source: AI_SOURCE,
    source_type: 'ai_example',
    enrichment_evidence: { ...enrichmentEvidence,
      example_highlights: reviewedHighlights(candidate.qualityReview, params.exampleNb, params.exampleTranslationUa) },
  };
}

// C-1207-19 stage B: the source snapshots the model got (Ordbøkene article: dictionary, article_id, json_sha256) and the
// Lexin_ru outcome (received / no_result / source_unavailable, the SHA of the hint actually passed, whether it was basis)
function wordSourceRecord(candidate: EntityCandidate): Record<string, unknown> | null {
  if (candidate.kind !== 'lexeme') return null;
  const out: Record<string, unknown> = {};
  if (candidate.ordbokeneSnapshots?.length) out.basis_snapshots = candidate.ordbokeneSnapshots;
  if (candidate.lexinRuOutcome) out.lexin_ru = candidate.lexinRuOutcome;
  return Object.keys(out).length ? out : null;
}

// C-1215-02: the AI translations of this card that an earlier call of the same job reviewed, accepted and published and that
// are still shown on an unchanged basis (words and expressions, one language or the pair). A basis that cannot be read now
// is a technical failure: the item waits, nothing is reviewed or generated.
async function publishedThisJob(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate,
  rows: any[], known: ReadonlySet<string>): Promise<string[]> {
  const jobId = candidate.jobId;
  if (!candidate.revalidateAi || candidate.diagnoseOnly || !jobId) return [];
  const marked = rows.filter((t) => !known.has(t.id) && t.enrichment_evidence?.job_publication?.job_id === jobId &&
    (candidate.kind === 'expression' ? currentExpressionEvidence(t, candidate.id) : hasCurrentAiEvidence(t)));
  if (!marked.length) return [];
  try {
    const displayed = await currentTranslationBasis(supabase, { ...candidate, basisManifest: [] });
    const mine = marked.filter((t) => publishedInJob(t, jobId, displayed));
    const bases = new Map<string, Promise<boolean>>();
    const out: string[] = [];
    for (const t of mine) {
      const mark = t.enrichment_evidence.job_publication;
      const key = `${mark.basis_sha}|${mark.basis_missing.join()}`;
      if (!bases.has(key)) bases.set(key, basisUnchanged(supabase, { ...candidate, basisManifest: [],
        basisSha: mark.basis_sha, basisMissing: mark.basis_missing }));
      if (await bases.get(key)) out.push(t.id);
    }
    return out;
  } catch (e) { throwIfSourceDeferred();
    throw new Error(deferredDecision('error', `the publication of this job could not be verified: ${safeStringify(e).slice(0, 200)}`));
  }
}

// C-1217-09 (control run 17.12: foreta seg, spørre ut, spørre seg for): the call was cut at 40 s after everything was published;
// the next call found the translation of this job and paid a second review of its example. The same proof as for a translation:
// published in this job, bound to its accepted review, still shown next to the same translation, the basis unchanged.
async function examplePublishedThisJob(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate,
  rows: any[], states: any[]): Promise<boolean> {
  const jobId = candidate.jobId;
  if (!candidate.revalidateAi || candidate.diagnoseOnly || !jobId) return false;
  const row = rows.find((x) => x.source === AI_SOURCE && x.enrichment_evidence?.job_publication?.job_id === jobId && translatedNorwegianExample(x) &&
    ['own', 'checked'].includes(states.find((s) => String(s.id) === String(x.id))?.sense_class) &&
    (candidate.kind === 'expression' ? currentExpressionEvidence(x, candidate.id) : hasCurrentAiEvidence(x)));
  if (!row) return false;
  const mark = row.enrichment_evidence.job_publication;
  try {
    const shown = (await currentTranslationBasis(supabase, { ...candidate, basisManifest: [] })).find((t: any) => t?.language_code === 'uk');
    return !!mark.basis_sha && Array.isArray(mark.basis_missing) && String(shown?.value ?? '').trim() === mark.card_translation &&
      await basisUnchanged(supabase, { ...candidate, basisManifest: [], basisSha: mark.basis_sha, basisMissing: mark.basis_missing });
  } catch (e) { throwIfSourceDeferred();
    throw new Error(deferredDecision('error', `the example of this job could not be verified: ${safeStringify(e).slice(0, 200)}`));
  }
}

export async function checkCandidateMissing(   // exported for tests (C-1218-53/54)
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
): Promise<{
  missing: string[];
  needsReview: string[];
  existingEnglishTranslation: string | null;
  aiCoveredByLexin?: ('uk' | 'en')[];
  aiCoveredIds?: string[];
}> {
  const readFilter = buildEntityOrFilter(candidate);
  // D10 09.11.2026: the expression's current context decides whether an earlier "≈" result is redone
  if (candidate.kind === 'expression' && !candidate.revalidateAi && !candidate.selectedContext) {
    try { await loadExpressionContext(supabase, candidate); } catch { throwIfSourceDeferred(); /* reported by the generation step */ }
  }
  // C-1118-03 (18.11.2026, agreed): an expression is counted like a word. A language that has a Lexin / manual row
  // gets no AI translation (translation-paths E5; user rule of 13.11: Lexin present -> AI not needed, Lexin comes ->
  // the AI row goes). In the analysis (revalidateAi) earlier AI rows still do not count as present (full rewrite).
  // Was (10.11, 36faadf): every expression of the analysis asked uk + en + example and Lexin was ignored, so
  // «sitte med hendene i fanget» got the Lexin «сидіти склавши руки» and the same text from AI a minute later.

  const { data: allTranslations, error: translationsReadError } = await supabase
    .from('entity_translations')
    .select('id, language_code, translation, translation_type, source, translation_rank, enrichment_evidence')
    .or(readFilter)
    .in('translation_type', ['primary', 'expression_primary']);

  if (translationsReadError) throw new Error(`TRANSLATION_READ_FAILED: ${translationsReadError.message}`);

  // C-1218-55 (B1-B5): "the card has a translation" is decided on the rows the card SHOWS (every position, the same rows as
  // the screen: private.d10_card_display_rows_v1). Was: any stored row - a Lexin English of another sense, hidden on the card
  // (C-1216-05), counted as present: no English was made (krøtter, rangle), it was the hint for the Ukrainian, it exempted the
  // AI English from review and removed it from an expression. Kept apart: whether a row is current (staleAi, revalidateAi,
  // G7) and whether it was published in this job (reused) - a shown row can still be asked again in a full audit.
  // A failed read is technical: nothing is decided, generated or removed. A catalog entry without a card: as before.
  const shownCard = candidate.kind === 'expression' ? candidate.lexemeId : candidate.id;
  let shownIds: Set<string> | null = null;
  if (shownCard) {
    const { data: shownRows, error: shownError } = await supabase.rpc('d10_card_shown_rows_v1', { p_lexeme_ids: [shownCard] });
    if (shownError) throw new Error(`SHOWN_ROWS_READ_FAILED: ${shownError.message}`);
    shownIds = new Set(((shownRows ?? []) as any[]).map((r) => String(r.translation_id)));
  }
  const onCard = (t: any) => shownIds === null || shownIds.has(String(t.id));

  // D10 15.10.2026 (agreed: audit rewrites everything): an AI translation or
  // example of a lexeme WITHOUT current review evidence (left from earlier
  // iterations) does not count as present, so AI writes it again. AI rows
  // with current evidence are kept (no repeated cost). Lexin / manual rows
  // are not affected. Expressions now require their own content-bound review.
  const staleAi = (row: any) => String(row?.source).toLowerCase() === AI_SOURCE &&
    !(candidate.kind === 'expression' ? currentExpressionEvidence(row, candidate.id, candidate.selectedContext)
      : hasCurrentAiEvidence(row));
  const sameJobRows = candidate.kind === 'expression' && candidate.revalidateAi && !candidate.diagnoseOnly &&
    candidate.jobId
    ? (allTranslations ?? []).filter(t => (t.enrichment_evidence as any)?.g7_publication?.job_id === candidate.jobId)
    : [];
  const reused = new Set<string>();
  if (sameJobRows.length && candidate.lexemeId) {
    // Full audit normally loads expression context after the missing-field check.
    // A same-job retry needs today's basis before deciding whether G7 is needed.
    if (!candidate.selectedContext) await loadExpressionContext(supabase, candidate);
    const context = withUsageContext(candidate.selectedContext, candidate.usageContext);
    if (context) {
      const displayed = await currentTranslationBasis(supabase, candidate);
      for (const row of sameJobRows) {
        if (currentJobG7Translation(row, candidate.id, candidate.jobId!, context, displayed)) reused.add(row.id);
      }
    }
  }
  for (const id of await publishedThisJob(supabase, candidate, allTranslations ?? [], reused)) reused.add(id);   // C-1215-02
  const eligibleTranslations = (allTranslations ?? []).filter((t: any) =>
    reused.has(t.id) || ((!candidate.revalidateAi || String(t.source).toLowerCase() !== AI_SOURCE) && !staleAi(t)));
  const usableTranslations = eligibleTranslations.filter(isUsableForCompleteness).filter((t: any) => reused.has(t.id) || onCard(t));
  const hasUsableUk = usableTranslations.some((t: any) => t.language_code === 'uk');
  const hasUsableEn = usableTranslations.some((t: any) => t.language_code === 'en');

  const authoritativeTranslations = (allTranslations ?? []).filter(isAuthoritative).filter(isUsableForCompleteness).filter(onCard);
  const hasAuthoritativeUk = authoritativeTranslations.some((t: any) => t.language_code === 'uk');
  const hasAuthoritativeEn = authoritativeTranslations.some((t: any) => t.language_code === 'en');

  // Never propagate an unchecked AI English meaning to Ukrainian.
  const existingEnglishTranslation = pickBestTranslation(authoritativeTranslations, 'en');

  const allExamples:any[]=[];
  for(let offset=0;;offset+=500){
    const {data,error}=await supabase.from('entity_examples')
      .select('id, source, language_code, example_text, translation_uk, enrichment_evidence, updated_at')
      .or(readFilter).eq('language_code','nb').order('id').range(offset,offset+499);
    if(error) throw new Error(`EXAMPLE_READ_FAILED: ${error.message}`);
    allExamples.push(...(data??[]));
    if((data??[]).length<500)break;
  }

  // C-1127 card example rule (27.11.2026): "the card has its example" by the same rule the card SHOWS it (SQL
  // d10_card_example_state_v1): an example of the card's sense, or a pair checked against the card's translation.
  // A translated example of unknown sense is a candidate for the review (checkExampleCandidates), never "present";
  // a Lexin sentence of the card's sense without its Ukrainian sentence is translated by step 12 (no AI example).
  // A catalog entry without a card yet: the earlier rule (any translated example).
  const cardId = candidate.kind === 'expression' ? candidate.lexemeId : candidate.id;
  let need: ExampleNeed | null = null, states: any[] = [];
  if (cardId) {
    const { data: stateRows, error: stateError } = await supabase.rpc('d10_card_example_state_v1', { p_lexeme_ids: [cardId] });
    if (stateError) throw new Error(`EXAMPLE_STATE_READ_FAILED: ${stateError.message}`);
    states = (stateRows ?? []) as any[];
    need = exampleNeed(allExamples as any[], states, { revalidateAi: candidate.revalidateAi === true,
      stale: staleAi, translated: translatedNorwegianExample, norwegian: norwegianExample, cardIsWord: candidate.kind === 'lexeme', jobId: candidate.jobId ?? null });
  }
  const hasUsableExample = need ? (need.usable || need.waitForLexinTranslation || await examplePublishedThisJob(supabase, candidate, allExamples, states)) : (allExamples ?? []).some(
    (e: any) => (!candidate.revalidateAi || String(e.source).toLowerCase() !== AI_SOURCE) && !staleAi(e) && translatedNorwegianExample(e),
  );
  const hasAuthoritativeExample = need ? need.authoritative : (allExamples ?? []).some(
    (e: any) =>
      String(e?.source ?? '').toLowerCase() !== AI_SOURCE &&
      norwegianExample(e),
  );
  candidate.exampleCandidates = need && !hasUsableExample ? need.candidates : [];

  const missing: string[] = [];
  if (!hasUsableUk) missing.push('translation_ua');
  if (!hasUsableEn) missing.push('translation_en');
  if (!hasUsableExample) missing.push('example');
  // D10 15.10.2026 (agreed): notes are no longer generated. They were not
  // shown in the app (too long or noise); existing notes stay in the database
  // unused. A missing note no longer makes a word incomplete or costs an AI call.
  // Was: if (candidate.kind === 'lexeme' && !candidate.notes) missing.push('notes');

  const needsReview: string[] = [];
  if (!hasAuthoritativeUk) needsReview.push('translation_ua');
  if (!hasAuthoritativeEn) needsReview.push('translation_en');
  if (!hasAuthoritativeExample) needsReview.push('example');

  // C-1118-03: was "any field missing -> all three" for expressions (the publish function took both languages only;
  // d10_publish_expression_enrichment_v5 takes one). The AI rows of a language that a Lexin / manual row covers are
  // reported, and the caller removes them (never in a dry run or a diagnosis).
  // C-1218-55 (B4, scenario 18): only a dictionary row the card shows covers a language, and only an AI row without a sense of
  // its own is removed - an AI row that names its sense (sense_ref) may be another own sense of the expression (D124) and stays.
  // Removed by id, not by language.
  const named = (t: any) => !!String(t?.enrichment_evidence?.sense_ref ?? '').trim();
  const aiCoveredIds = candidate.kind === 'expression'
    ? (allTranslations ?? []).filter((t: any) => String(t.source).toLowerCase() === AI_SOURCE && !named(t) &&
      (allTranslations ?? []).some((d: any) => d.language_code === t.language_code && String(d.source).toLowerCase() !== AI_SOURCE &&
        isUsableForCompleteness(d) && onCard(d))).map((t: any) => String(t.id))
    : [];
  const aiCoveredByLexin = (['uk', 'en'] as const).filter((lang) =>
    (allTranslations ?? []).some((t: any) => t.language_code === lang && aiCoveredIds.includes(String(t.id))));
  return { missing, needsReview, existingEnglishTranslation, aiCoveredByLexin, aiCoveredIds };
}

// C-1118-03: the AI translations of an expression in the languages that Lexin / manual rows cover are removed
// (rule of 13.11). Returns an error text or null.
export async function dropAiTranslationsCoveredByLexin(   // exported for tests (C-1218-55)
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  ids: readonly string[],
): Promise<string | null> {
  // C-1218-55: the rows checkCandidateMissing found covered, by id (was: every AI row of the language)
  if (!ids.length || candidate.diagnoseOnly) return null;
  const { error } = await applyOwnKeyEq(
    supabase.from('entity_translations').delete().eq('source', AI_SOURCE).in('id', [...ids])
      .in('translation_type', ['primary', 'expression_primary']),
    candidate,
  );
  return error ? `AI_COVERED_BY_LEXIN_DELETE_FAILED: ${error.message}` : null;
}

// C-1207-19 stage A: every publication of an expression (translations, example, or both) goes through the guarded
// wrapper: it rechecks the reads of the basis (manifest) after taking their keys and rows, checks the continuation a
// kept verdict comes from, calls the variant function and closes the continuation - one transaction. No manifest -> no
// publication (the basis was not read through d10_basis_read_v1).
export async function publishExpressionGuarded(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate,
  variant: PublishVariant, translations: unknown, example: unknown): Promise<{ data: any; error: any }> {
  if (!candidate.basisManifest?.length) {
    return { data: null, error: { message: 'AI_BASIS_MANIFEST_REQUIRED: the basis of this expression was not read through the manifest' } };
  }
  const result = await supabase.rpc('d10_publish_expression_guarded_v1', { p_expression_id: candidate.id, p_variant: variant,
    p_translations: translations ?? null, p_example: example ?? null, p_manifest: candidate.basisManifest,
    p_continuation: candidate.publishContinuation ?? null });
  // C-1207-19 stage B: a later write of this call compares with the result of this one
  if (!result.error) applyRefreshed(candidate.basisManifest, (result.data as any)?.refreshed);
  return result;
}

async function writeAiResult(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  missing: string[],
  needsReview: string[],
  existingEnglishTranslation: string | null,
  aiProposed: { translation_ua?: unknown; translation_en?: unknown; example_nb?: unknown; example_translation_ua?: unknown; notes_ua?: unknown },
): Promise<Record<string, unknown>> {
  if (candidate.diagnoseOnly) throw new Error('DIAGNOSTIC_MODE_WRITE_BLOCKED');
  // C-1207-06 (A): a pair the review dropped is never written (the evidence check would refuse it as well)
  const ai = acceptedTranslations(aiProposed as Record<string, any>, candidate.qualityReview);
  if (missing.includes('example')) assertCurrentExampleReview(candidate.selectedContext!, ai, candidate.qualityReview);
  if (missing.includes('example')) reviewedHighlights(candidate.qualityReview, String(ai.example_nb ?? ''), typeof ai.example_translation_ua === 'string' ? ai.example_translation_ua : null);
  // C-1116-20 (G2): an expression with two own senses may carry two reviewed translations per language
  // C-1117-06: a word too, for a second ordinary sense of its own basis (twoTranslationsAllowed)
  let twoAllowed = false;
  try { twoAllowed = twoTranslationsAllowed(JSON.parse(candidate.selectedContext!), ai); } catch { throwIfSourceDeferred(); twoAllowed = false; }
  for (const field of ['translation_ua', 'translation_en'] as const) {
    if (missing.includes(field)) {
      const list = ai[field];
      // C-1130 T-3: an empty answer has its own code (not a count problem)
      if (noTranslationReturned(list)) throw new Error(`AI_NO_TRANSLATION_RETURNED: ${field}`);
      if (!Array.isArray(list) || list.length < 1 || list.length > (twoAllowed ? 2 : 1) ||
          list.some((x: unknown) => typeof x !== 'string' || !x.trim())) {
        throw new Error(`AI_SINGLE_TRANSLATION_REQUIRED: ${field}`);
      }
    }
  }
  if (candidate.kind === 'lexeme') {
    buildEnrichmentEvidence(candidate.selectedContext!, candidate.qualityReview);
    for (const [field, languageCode] of [['translation_ua','uk'],['translation_en','en']] as const) {
      if (missing.includes(field)) for (const value of ai[field] as string[]) {
        buildEnrichmentEvidence(candidate.selectedContext!, candidate.qualityReview, {lexemeId: candidate.id, languageCode, value});
      }
    }
    if (missing.includes('example') && !isNoArticleContext(candidate.selectedContext)) createAiExampleBinding(candidate.selectedContext!,candidate.qualityReview,
      {lexemeId:candidate.id,exampleNb:ai.example_nb as string,translationUk:ai.example_translation_ua as string});
    const checks = await Promise.all(['entity_translations', 'entity_examples'].map(table =>
      supabase.from(table).select('enrichment_evidence').limit(0)));
    for (const check of checks) {
      if (check.error) throw new Error(`ENRICHMENT_EVIDENCE_SCHEMA_REQUIRED: ${check.error.message}`);
    }
  }
  const publication = jobPublicationOf(candidate);   // C-1215-02: stored with the rows, in their transaction
  // C-1217-09: the example too, with the translation it was approved for
  const exampleFor = missing.includes('translation_ua') ? (ai.translation_ua as string[])?.[0] : candidate.keptTranslation?.uk?.[0];
  const exampleMark = publication && typeof exampleFor === 'string' && exampleFor.trim() ? { ...publication, card_translation: exampleFor.trim() } : null;
  if (candidate.kind === 'expression') {
    // C-1117-29 (agreed 17.11.2026): the translations were kept by the review of old translations (G7) and only the
    // example was asked: the example is published ALONE (d10_publish_expression_example_v1), bound to its review; the
    // kept translations are not touched. Before, the answer's translation fields were published too and refused
    // (AI_EXPRESSION_TRANSLATION_NOT_REVIEWED: that review did not cover translations), so no example was written.
    if (!missing.includes('translation_ua') && !missing.includes('translation_en')) {
      if (!missing.includes('example')) throw new Error('AI_EXPRESSION_NOTHING_TO_PUBLISH');
      const example_text = String(ai.example_nb ?? '').trim();
      const translation_uk = String(ai.example_translation_ua ?? '').trim();
      const enrichment_evidence = { ...expressionEvidence(candidate.selectedContext!, candidate.qualityReview,
        candidate.id, { example_text, translation_uk }), example_highlights: reviewedHighlights(candidate.qualityReview, example_text, translation_uk) };
      const { error } = await publishExpressionGuarded(supabase, candidate, 'example_v1', null,
        withJobPublication({ example_text, translation_uk, enrichment_evidence }, exampleMark));   // C-1207-19
      if (error) throw new Error('EXPRESSION_EXAMPLE_PUBLISH_FAILED: ' + error.message);
      return {kind:candidate.kind,id:candidate.id,lexeme_id:candidate.lexemeId,lemma:candidate.lemma,
        translations_written:0,example_written:true,translations_kept:true,quality_version:QUALITY_VERSION,
        quality_reviewer:reviewerLabel(candidate.qualityReview),updated_expression_fields:['example']};
    }
    // C-1118-03 (18.11.2026): ONE language asked (the other is covered by a Lexin / manual row): its rows (and the
    // example, if asked) go to d10_publish_expression_enrichment_v5, which replaces only this language's AI rows.
    if (missing.includes('translation_ua') !== missing.includes('translation_en')) {
      const language_code = missing.includes('translation_ua') ? 'uk' : 'en';
      const oneLanguage = withMainSenseRecord(candidate, answerSenseRefs(ai), expressionOneLanguagePayload(candidate.selectedContext!, candidate.qualityReview, candidate.id,
        language_code, ai as any));
      // Guarded publication stores this marker with the translation and closes the owned continuation atomically.
      const continuation = candidate.publishContinuation;
      const jobId = candidate.jobId;
      const payload = (candidate.g7KeepingNow && jobId && continuation && oneLanguage.length === 1
        ? oneLanguage.map(row => ({ ...row, enrichment_evidence: { ...row.enrichment_evidence,
          g7_publication: { job_id: jobId, continuation_id: continuation.id } } }))
        : oneLanguage).map(row => withJobPublication(row, publication));
      const example = missing.includes('example') ? (() => {
        const example_text = String(ai.example_nb ?? '').trim();
        const translation_uk = String(ai.example_translation_ua ?? '').trim();
        return withJobPublication({ example_text, translation_uk, enrichment_evidence: { ...expressionEvidence(candidate.selectedContext!,
          candidate.qualityReview, candidate.id, { example_text, translation_uk }),
          example_highlights: reviewedHighlights(candidate.qualityReview, example_text, translation_uk) } }, exampleMark);
      })() : null;
      const { error } = await publishExpressionGuarded(supabase, candidate, 'v5', payload, example);   // C-1207-19
      if (error) throw new Error('EXPRESSION_ATOMIC_PUBLISH_FAILED: ' + error.message);
      const field = language_code === 'uk' ? 'translation_ua' : 'translation_en';
      return {kind:candidate.kind,id:candidate.id,lexeme_id:candidate.lexemeId,lemma:candidate.lemma,
        translations_written:oneLanguage.length,example_written:example!==null,one_language:language_code,
        sense_refs:answerSenseRefs(ai),quality_version:QUALITY_VERSION,quality_reviewer:reviewerLabel(candidate.qualityReview),
        updated_expression_fields:example?[field,'example']:[field]};
    }
    // C-1116-20 (G2): one translation per language, or two (one per named sense, rank 1 and 2)
    // C-1117-02: built by expressionTranslationsPayload (tested): each row bound to its review and sense address
    const pairs = Math.min((ai.translation_ua as string[]).length, (ai.translation_en as string[]).length);
    const senseRefs = answerSenseRefs(ai);
    const translations = withMainSenseRecord(candidate, answerSenseRefs(ai),
      expressionTranslationsPayload(candidate.selectedContext!, candidate.qualityReview, candidate.id, ai as any))
      .map(row => withJobPublication(row, publication));
    if (pairs > 1) {
      const example = missing.includes('example') ? (() => {
        const example_text = String(ai.example_nb ?? '').trim();
        const translation_uk = String(ai.example_translation_ua ?? '').trim();
        return withJobPublication({ example_text, translation_uk, enrichment_evidence: { ...expressionEvidence(candidate.selectedContext!,
          candidate.qualityReview, candidate.id, { example_text, translation_uk }),
          example_highlights: reviewedHighlights(candidate.qualityReview, example_text, translation_uk) } }, exampleMark);
      })() : null;
      const { error } = await publishExpressionGuarded(supabase, candidate, 'v4', translations, example);   // C-1207-19
      if (error) throw new Error('EXPRESSION_ATOMIC_PUBLISH_FAILED: '+error.message);
      return {kind:candidate.kind,id:candidate.id,lexeme_id:candidate.lexemeId,lemma:candidate.lemma,
        translations_written:translations.length,example_written:example!==null,sense_refs:senseRefs,
        quality_version:QUALITY_VERSION,quality_reviewer:reviewerLabel(candidate.qualityReview),
        updated_expression_fields:example?['translation_ua','translation_en','example']:['translation_ua','translation_en']};
    }
    // C-1116-05: translation-only pass (the example was refused by the review) - the translations are published
    // alone, the existing example stays (d10_publish_expression_enrichment_v3 with no example)
    if (!missing.includes('example')) {
      const { error } = await publishExpressionGuarded(supabase, candidate, 'v3', translations, null);   // C-1207-19
      if (error) throw new Error('EXPRESSION_ATOMIC_PUBLISH_FAILED: '+error.message);
      return {kind:candidate.kind,id:candidate.id,lexeme_id:candidate.lexemeId,lemma:candidate.lemma,
        translations_written:2,example_written:false,example_left_for_review:true,quality_version:QUALITY_VERSION,
        quality_reviewer:reviewerLabel(candidate.qualityReview),updated_expression_fields:['translation_ua','translation_en']};
    }
    const example_text = String(ai.example_nb ?? '').trim();
    const translation_uk = String(ai.example_translation_ua ?? '').trim();
    const enrichment_evidence = { ...expressionEvidence(candidate.selectedContext!, candidate.qualityReview,
      candidate.id, {example_text,translation_uk}), example_highlights: reviewedHighlights(candidate.qualityReview,example_text,translation_uk) };
    const { error } = await publishExpressionGuarded(supabase, candidate, 'v2', translations,
      withJobPublication({ example_text, translation_uk, enrichment_evidence }, exampleMark));   // C-1207-19
    if (error) throw new Error('EXPRESSION_ATOMIC_PUBLISH_FAILED: '+error.message);
    return {kind:candidate.kind,id:candidate.id,lexeme_id:candidate.lexemeId,lemma:candidate.lemma,
      translations_written:2,example_written:true,quality_version:QUALITY_VERSION,
      quality_reviewer:reviewerLabel(candidate.qualityReview),updated_expression_fields:['translation_ua','translation_en','example']};
  }
  const translationType = 'primary';
  const writeLexemeId = candidate.kind === 'lexeme' ? candidate.id : null;
  const writeExpressionId = null;

  let translationsWritten = 0;
  const writeErrors: string[] = [];
  const posMismatchFields: string[] = [];

  // C-1117-06: two allowed -> both written (rank 1 = main sense, rank 2 = second sense)
  const maxVariants = twoAllowed ? 2 : maxVariantsFor(candidate.kind);
  const cleanedUa = cleanList(ai.translation_ua, maxVariants);
  const cleanedEn = cleanList(ai.translation_en, maxVariants);

  // ФИКС (15.08.2026): пост-валидация грамматического согласования с POS
  // ДО записи в базу — см. комментарий у looksLikeWrongPos() выше. Считаем
  // по обоим спискам сразу (UA+EN), потому что несоответствие в одном
  // языке обычно означает, что модель перепутала сам сенс слова, а не
  // просто ошиблась в переводе на один язык.
  const posMismatch = looksLikeWrongPos(candidate.pos, cleanedEn, cleanedUa);
  // C-1127 (27.11.2026, external review: old rows stay until a successful write): the rows of both languages are
  // published together by one database function (d10_publish_word_translations_v1: the AI rows of these languages are
  // replaced in one transaction). Was: per language delete, then upsert row by row - a failed upsert left the card
  // without that translation (and uk could be new while en stayed old).
  const translationRowsToWrite: Record<string, unknown>[] = [];

  if (missing.includes('translation_ua')) {
    if (posMismatch) {
      posMismatchFields.push('translation_ua');
    } else {
      translationRowsToWrite.push(...translationRows(candidate, {
        languageCode: 'uk',
        list: cleanedUa,
        senseRefs: answerSenseRefs(ai),
        translationType,
        writeLexemeId,
        writeExpressionId,
        existingEnglishTranslation,
      }));
    }
  }

  if (missing.includes('translation_en')) {
    if (posMismatch) {
      posMismatchFields.push('translation_en');
    } else {
      translationRowsToWrite.push(...translationRows(candidate, {
        languageCode: 'en',
        list: cleanedEn,
        senseRefs: answerSenseRefs(ai),
        translationType,
        writeLexemeId,
        writeExpressionId,
        existingEnglishTranslation,
      }));
    }
  }

  // C-1207-19 stage B (decided 10.12.2026): translations, example and notes of ONE answer are published by ONE guarded
  // transaction (d10_publish_word_guarded_v1) with explicit actions only: the basis the review saw is rechecked, any
  // failure leaves the whole card as it was. Was: translations, then delete + upsert of the example, then notes - three
  // writes (a failed example upsert left the card without its example, a new translation could stand with an old example).
  const sourceRecord = wordSourceRecord(candidate);
  const withSources = (row: Record<string, any>) => sourceRecord
    ? { ...row, enrichment_evidence: { ...(row.enrichment_evidence ?? {}), ...sourceRecord } } : row;
  const actions: Record<string, unknown> = {};
  if (translationRowsToWrite.length) actions.translations = { action: 'replace', rows: translationRowsToWrite.map(row => withJobPublication(withSources(row), publication)) };
  if (missing.includes('example') && ai.example_nb && String(ai.example_nb).trim()) {
    actions.example = { action: 'replace', row: withJobPublication(withSources(buildWordExampleRow(candidate, {
      exampleNb: String(ai.example_nb),
      exampleTranslationUa: (ai.example_translation_ua as string | null) ?? null,
      writeLexemeId,
      writeExpressionId,
    })), exampleMark) };
  }
  // D10 27.10.2026 (agreed, a2): in the Audit an AI example is rewritten with its translation. A path that makes no
  // example (no Ordbøkene article, R12 / NAOB-bound) removes the earlier AI example instead, which was made for another
  // meaning (bare "only") - now in the same transaction as the new translations (never without them).
  if (!actions.example && candidate.kind === 'lexeme' && candidate.revalidateAi === true && !missing.includes('example') &&
      !candidate.g7KeepingNow && isNoArticleContext(candidate.selectedContext) && translationRowsToWrite.length > 0) {
    actions.example = { action: 'remove_stale' };
  }
  if (candidate.kind === 'lexeme' && missing.includes('notes') && ai.notes_ua && String(ai.notes_ua).trim()) {
    // written only while the card still has the notes the call read (a late answer never overwrites a newer edit)
    actions.notes = { action: 'set', value: String(ai.notes_ua).trim(), expected_old: candidate.wordRowNotes ?? null };
  }
  // D10 15.10.2026 / C-1123-34: an accepted translation or example removes the "for review" mark - exactly the mark the
  // basis read saw (a mark recorded later by another call stays)
  if ((actions.translations || (actions.example as any)?.action === 'replace') && candidate.reviewMark?.recorded_at) {
    actions.clear_mark = { recorded_at: candidate.reviewMark.recorded_at };
  }
  let exampleWritten = false;
  let staleExampleRemoved = false;
  let markCleared = false;
  const updatedFields: string[] = [];
  if (actions.translations || actions.example || actions.notes) {
    if (!candidate.basisManifest?.length) throw new Error('AI_BASIS_MANIFEST_REQUIRED: the basis of this word was not read through the manifest');
    // C-1215-02: a kept verdict of a word is published from its continuation like one of an expression: the owner, the card
    // and the reviewed basis are checked and the continuation is closed in the transaction of the publication
    const { data, error } = candidate.publishContinuation
      ? await supabase.rpc('d10_publish_word_owned_v1', { p_lexeme_id: candidate.id, p_actions: actions,
        p_manifest: candidate.basisManifest, p_continuation: candidate.publishContinuation })
      : await supabase.rpc('d10_publish_word_guarded_v1', { p_lexeme_id: candidate.id, p_actions: actions,
        p_manifest: candidate.basisManifest });
    if (error) {
      // a refused publication (basis changed / busy) is handled by the caller like the expression one (retried later)
      if (guardFailureOf(error.message ?? error)) throw new Error(`WORD_PUBLISH_REFUSED: ${error.message}`);
      writeErrors.push(`word publish failed (card unchanged): ${error.message}`);
    } else {
      const r = data as any;
      applyRefreshed(candidate.basisManifest, r?.refreshed);
      translationsWritten = Number(r?.translations_written ?? 0);
      exampleWritten = r?.example_written === true;
      staleExampleRemoved = (actions.example as any)?.action === 'remove_stale' && Number(r?.examples_removed ?? 0) > 0;
      markCleared = r?.mark_cleared === true;
      if (r?.notes_written === true) updatedFields.push('notes');
      if (markCleared) candidate.reviewMark = null;
    }
  }

  if (translationsWritten > 0) {
    if (missing.includes('translation_ua') && !posMismatchFields.includes('translation_ua')) updatedFields.push('translation_ua');
    if (missing.includes('translation_en') && !posMismatchFields.includes('translation_en')) updatedFields.push('translation_en');
  }
  if (exampleWritten) updatedFields.push('example');

  const fieldsKey = 'updated_lexemes_fields';

  const mergedNeedsReview = posMismatchFields.length > 0
    ? Array.from(new Set([...needsReview, ...posMismatchFields]))
    : needsReview;

  return {
    kind: candidate.kind,
    id: candidate.id,
    lexeme_id: candidate.lexemeId,
    lemma: candidate.lemma,
    verification_status: candidate.verificationStatus,
    missing,
    needs_review: mergedNeedsReview.length > 0,
    needs_review_fields: mergedNeedsReview.length > 0 ? mergedNeedsReview : undefined,
    pos_mismatch_filtered: posMismatchFields.length > 0 ? posMismatchFields : undefined,
    ai_provider: AI_PROVIDER,
    quality_version: candidate.kind === 'lexeme' ? QUALITY_VERSION : undefined,
    existing_english_translation: existingEnglishTranslation,
    translations_written: translationsWritten,
    example_written: exampleWritten,
    ...(staleExampleRemoved ? { stale_ai_example_removed: true } : {}),
    ...(markCleared ? { review_mark_cleared: true } : {}),
    [fieldsKey]: updatedFields,
    write_errors: writeErrors.length ? writeErrors : undefined,
  };
}

// D10 27.10.2026 (agreed): the two-gender rule of noun cards whose example
// is requested (V2 forms of Ordbøkene). A read error only means no rule.
async function attachGenderRules(
  supabase: ReturnType<typeof createEnrichmentClient>,
  items: Array<{ candidate: EntityCandidate; missing: string[] }>,
): Promise<void> {
  const nouns = items.filter((i) => i.candidate.kind === 'lexeme' && i.candidate.pos === 'noun' &&
    i.missing.includes('example') && i.candidate.genderRule === undefined).map((i) => i.candidate);
  // Current source snapshots take precedence over an older display projection.
  for (let i=nouns.length-1;i>=0;i--) {
    const candidate=nouns[i];
    const context=JSON.parse(candidate.selectedContext ?? '{}');
    const morphology=context.example_morphology;
    if (!morphology) continue; // legacy caller only; normal audit/creation attaches source metadata
    const grouped=new Map<string,string[]>();
    if (morphology.status==='available') for (const form of morphology.forms ?? []) {
      const values=grouped.get(form.form_key) ?? [];
      if (!values.includes(form.value)) values.push(form.value);
      grouped.set(form.form_key,values);
    }
    candidate.genderRule=genderRuleFromForms([...grouped].map(([form_key,values])=>({form_key,
      primary_values:values.slice(0,1),alternative_values:values.slice(1),accepted_articles:morphology.accepted_articles ?? []})));
    nouns.splice(i,1);
  }
  if (!nouns.length) return;
  // C-1207-19 stage B: the forms of each card are read with its basis (they shape the example the review sees)
  for (const candidate of nouns) {
    let rows: V2FormRow[];
    try { rows = (await cardReader(supabase, candidate)('word_forms', { lexeme_id: candidate.id }, 'WORD_FORMS_READ_FAILED')).rows; }
    catch (error) { throwIfSourceDeferred();
      console.warn('ai-enrichment-worker: gender forms read failed', safeStringify(error));
      continue;
    }
    candidate.genderRule = genderRuleFromForms(rows);
  }
}

// The AI example with the two-gender convention (before the review).
function withGenderConvention<T extends { example_nb?: unknown }>(candidate: EntityCandidate, missing: string[], ai: T | undefined): T | undefined {
  if (!ai || !missing.includes('example') || !candidate.genderRule || typeof ai.example_nb !== 'string') return ai;
  const example_nb = applyGenderAlternatives(ai.example_nb, candidate.genderRule);
  // C-1119-02: the highlights follow the inserted parenthesis («bok» -> «bok (ei bok)»)
  const highlights = (ai as any).example_highlights_nb;
  return { ...ai, example_nb, ...(Array.isArray(highlights)
    ? { example_highlights_nb: genderHighlights(ai.example_nb, example_nb, highlights) } : {}) };
}

// D10 27.10.2026 (agreed): the other (not excluded) cards of the same lemma
// and part of speech with their rank-1 translations (any source). Read once
// per candidate. A read error stops this candidate (the job retries it).
async function loadHomographSiblings(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
): Promise<SiblingCard[]> {
  if (candidate.homographSiblings) return candidate.homographSiblings;
  if (candidate.kind !== 'lexeme' || !candidate.pos) return (candidate.homographSiblings = []);
  // C-1207-19 stage B: the sibling cards with their rank-1 translations come from one read of the basis (word_siblings)
  let cards: any[];
  try { cards = await wordSiblings(supabase, candidate); }
  catch (error) { throwIfSourceDeferred(); throw new Error(`HOMOGRAPH_SIBLINGS_READ_FAILED ${error instanceof Error ? error.message : String(error)}`); }
  const others = (cards ?? []).filter((c: any) => c.dictionary_status !== 'excluded');
  if (!others.length) return (candidate.homographSiblings = []);
  return (candidate.homographSiblings = others.map((c: any) => {
    const own = ((c.translations ?? []) as any[]).filter((r: any) => typeof r.translation === 'string' && r.translation.trim());
    const pick = (lang: string) => [...new Set(own.filter((r: any) => r.language_code === lang).map((r: any) => r.translation.trim()))];
    return { id: c.id, label: c.homograph_key ? `card ${c.homograph_key}` : 'main card', uk: pick('uk'), en: pick('en') };
  }));
}

// Adds the homograph constraint to the source context of a card with
// siblings (translations requested only). No siblings -> context unchanged.
async function applyHomographConstraint(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  missing: string[],
  written?: Map<string, { uk?: string[]; en?: string[] }>,
): Promise<void> {
  if (candidate.kind !== 'lexeme' || !candidate.selectedContext) return;
  if (!missing.includes('translation_ua') && !missing.includes('translation_en')) return;
  const siblings = await loadHomographSiblings(supabase, candidate);
  if (!siblings.length) return;
  const current = mergeSiblings(siblings, written ?? new Map());
  candidate.selectedContext = withHomographConstraint(candidate.selectedContext,
    homographConstraint(candidate.lemma, candidate.pos, current));
}

// Values of the answer that equal another card's translation ([] = none).
function homographClash(candidate: EntityCandidate, missing: string[],
  ai: { translation_ua?: unknown; translation_en?: unknown },
  written?: Map<string, { uk?: string[]; en?: string[] }>) {
  if (candidate.kind !== 'lexeme' || !candidate.homographSiblings?.length) return [];
  // C-1117-06: a second translation is checked against the sibling cards as well
  const maxVariants = Math.max(2, maxVariantsFor(candidate.kind));
  return sameAsSibling({
    uk: missing.includes('translation_ua') ? cleanList(ai.translation_ua, maxVariants) : [],
    en: missing.includes('translation_en') ? cleanList(ai.translation_en, maxVariants) : [],
  }, mergeSiblings(candidate.homographSiblings, written ?? new Map()));
}

// C-1123-13: the in-call retry starts only within this time from the start of the call (the batch worker waits 40 s)
const IN_CALL_RETRY_START_LIMIT_MS = 18000;

// C-1217-14: the whole batch runs under one deadline for every model call and under the project's limit of high reviews
export async function processCandidatesBatch(supabase: ReturnType<typeof createEnrichmentClient>, candidates: EntityCandidate[], dryRun: boolean,
  jobId: string | null = null, requestStartedAt: number = Date.now()): Promise<{ processed: Record<string, unknown>[]; errors: Record<string, unknown>[] }> {
  const deadlineAt = requestStartedAt + (currentRiskWindowMaxMs() === undefined ? CALL_REVIEW_BUDGET_MS : CONTINUATION_CALL_BUDGET_MS);
  return await withAiLeases(leaseStore((name, args) => supabase.rpc(name, args)), () =>
    withCallDeadline(deadlineAt, () => processBatch(supabase, candidates, dryRun, jobId, requestStartedAt)));
}
async function processBatch(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidates: EntityCandidate[],
  dryRun: boolean,
  jobId: string | null = null,
  // C-1207-08: the start of the request - the review budget counts from it, never anew per review
  requestStartedAt: number = Date.now(),
): Promise<{ processed: Record<string, unknown>[]; errors: Record<string, unknown>[] }> {
  const processed: Record<string, unknown>[] = [];
  const errors: Record<string, unknown>[] = [];

  type PendingItem = {
    candidate: EntityCandidate;
    missing: string[];
    needsReview: string[];
    existingEnglishTranslation: string | null;
    acceptedExample?: ReturnType<typeof acceptedExampleFields>;
    acceptedExampleReleaseRetried?: boolean;
    // C-1216-18: the last review verdict of a new proposal that waits for its second attempt (with its diagnostic)
    refused?: { verdict: string; diagnostic: unknown };
  };

  // C-1123-13: start of this call, for the time budget of the in-call retry (see runChunk)
  const callStartedAt = Date.now();
  // C-1207-08: the deadline of the risky (high) reviews of this call, the continuation store and this call's claim token
  const deadlineAt = requestStartedAt + (currentRiskWindowMaxMs() === undefined ? CALL_REVIEW_BUDGET_MS : CONTINUATION_CALL_BUDGET_MS);
  const store = continuationStore((name, args) => supabase.rpc(name, args));
  const leases = leaseStore((name, args) => supabase.rpc(name, args));
  const claimToken = crypto.randomUUID();
  const pending: PendingItem[] = [];
  const prepared: PendingItem[] = [];

  // C-1216-18: the final refusal of an item - one place for the in-call second attempt and for the last attempt of the job.
  async function recordRefused(p: PendingItem, verdict: string | null | undefined, generations: number): Promise<void> {
    // C-1201-06/07 (decided 01.12.2026): an earlier AI translation / example is kept only when it passes today's
    // review (G7 above). It is retired with a backup (never kept as "≈") when
    //  - the AI refuses with a confirmation that the card has nothing to enrich (words: NO_OWN_MEANING_FOR_POS /
    //    ONLY_OTHER_POS_KNOWN; expressions: NOT_A_FIXED_EXPRESSION)
    //  (the card then has no AI content and is a final case; every later analysis processes it again in full).
    // C-1216-13: the old content failed today's review AND the new generation failed too -> the old one stays, marked.
    // C-1216-18: only while a translation is still refused: with the example alone left, the translation was accepted or
    // replaced in this call and says nothing about the old one
    const reason = retireReasonOf(p.candidate, verdict);
    const translationOpen = p.missing.some((f) => f === 'translation_ua' || f === 'translation_en');
    const retireReason = reason === G7_DOUBLE_REFUSAL && !translationOpen ? null : reason;
    const keepMarked = retireReason === G7_DOUBLE_REFUSAL;
    if (keepMarked) await markOldTranslationUnconfirmed(supabase, p.candidate, errors);
    else if (retireReason) await retireRefusedAiContent(supabase, p.candidate, retireReason, errors);
    processed.push({ kind: p.candidate.kind, id: p.candidate.id, lemma: p.candidate.lemma,
      needs_review: true, needs_review_fields: p.missing,
      ...(keepMarked ? { old_translation_unconfirmed: true } : retireReason ? { ai_content_retired: retireReason } : {}),
      quality_version: QUALITY_VERSION, quality_reason: verdict ?? 'AI_IDENTITY_MISSING',
      ...(p.candidate.kind === 'expression' ? {quality_detail:p.candidate.qualityDiagnostic ?? null, generation_attempts: generations} : {}),
      translations_written: 0, example_written: false });
    // C-1116-04: for an expression the reviewer's reason and the rejected proposal were lost (only the code reached
    // the job journal); they are kept in the error entry now, so the job shows WHY the new translation was refused
    // C-1116-05: words too (their rejection mark keeps it as well, but the job journal shows it now)
    const qd: any = p.candidate.qualityDiagnostic ?? null;
    // C-1117-08: which unknown / unclassified Ordbokene label stood in the way of the main sense (problem list)
    const labelBlock = labelBlockOf(p.candidate, verdict);
    // C-1206-07b: one refusal entry for the batch and the single-card path (refusalEntry)
    errors.push(refusalEntry(p.candidate, verdict ?? 'AI_IDENTITY_MISSING',
      { labelBlock, approvedExample: p.acceptedExample ?? null }));
    // D10 15.10.2026: rejected after the retry -> the word is marked
    // "for review" (it does not stop the job; see migration 20261015150000).
    if (p.candidate.kind === 'lexeme' && typeof verdict === 'string' && REVIEW_RETRY_REASONS.has(verdict)) {
      const { error: markError } = await supabase.rpc('d10_record_ai_review_rejection_v1', {
        p_job_id: p.candidate.jobId ?? null, p_lexeme_id: p.candidate.id, p_reason: verdict,
        p_detail: { review: p.candidate.qualityDiagnostic ?? null, attempts: generations,
          // C-1207-19 stage B: the history entry names the basis the refused proposal was reviewed on
          basis_sha: p.candidate.basisSha ?? null,
          // C-1123-34: what the AI proposed (the refused sentence was not kept before - 729, bry)
          proposed: { uk: qd?.approved_proposal?.answer?.translation_ua ?? null, en: qd?.approved_proposal?.answer?.translation_en ?? null,
            example_nb: qd?.approved_proposal?.answer?.example_nb ?? null, example_uk: qd?.approved_proposal?.answer?.example_translation_ua ?? null },
          ...(labelBlock ? { label_block: labelBlock } : {}),
          // C-1206-07: the requests really sent to the generator
          generation_requests: p.candidate.generationRequests ?? [] },
      });
      if (markError) errors.push({ id: p.candidate.id, error: `review_mark_failed: ${safeStringify(markError)}` });
    }
  }

  for (const candidate of candidates) {
    candidate.jobId = jobId;
    try {
      const checked = await checkCandidateMissing(supabase, candidate);
      // C-1118-03: an AI translation in a language Lexin / manual rows cover goes
      if (!dryRun && checked.aiCoveredIds?.length) {
        const dropError = await dropAiTranslationsCoveredByLexin(supabase, candidate, checked.aiCoveredIds);
        if (dropError) errors.push({ id: candidate.id, lemma: candidate.lemma, error: dropError });
      }
      const { needsReview, existingEnglishTranslation } = checked;
      const missing = await scopeMissingForNoArticle(supabase, candidate, checked.missing);

      const baseEntry = {
        kind: candidate.kind,
        id: candidate.id,
        lexeme_id: candidate.lexemeId,
        lemma: candidate.lemma,
        verification_status: candidate.verificationStatus,
      };

      if (missing.length === 0) {
        processed.push({
          ...baseEntry,
          skipped: true,
          reason: checked.missing.length ? 'no_article_translations_complete' : 'nothing_missing',
          needs_review: needsReview.length > 0,
          needs_review_fields: needsReview.length > 0 ? needsReview : undefined,
        });
        continue;
      }

      if (dryRun) {
        processed.push({
          ...baseEntry,
          missing,
          needs_review: needsReview.length > 0,
          needs_review_fields: needsReview.length > 0 ? needsReview : undefined,
          would_call_ai: true,
          ai_provider: AI_PROVIDER,
          ukrainian_strategy: existingEnglishTranslation ? 'own_basis_with_english_hint' : 'nb_to_uk',
          existing_english_translation: existingEnglishTranslation,
          has_naob_context: candidate.naobContext != null,
          has_lexin_context: candidate.lexinContext != null,
          max_variants: maxVariantsFor(candidate.kind),
        });
        continue;
      }

      let requested = missing;
      if (candidate.kind === 'lexeme') {
        requested = await loadLexemeContextOrMark(supabase, candidate, missing);
        await rememberBasis(candidate, missing);   // C-1207-18
        // D10 27.10.2026 (agreed): homograph cards -> translation constraint
        await applyHomographConstraint(supabase, candidate, requested);
      } else {
        await loadExpressionContext(supabase, candidate);
        await rememberBasis(candidate, missing);   // C-1207-18
      }
      // D10 26.10.2026: article without an explanation, translations present:
      // only the example is missing, which AI makes here only in the Audit
      // (27.10.2026, a2)
      if (!requested.length) {
        processed.push({
          ...baseEntry,
          skipped: true,
          reason: 'definition_missing_translations_complete',
          needs_review: needsReview.length > 0,
          needs_review_fields: needsReview.length > 0 ? needsReview : undefined,
        });
        continue;
      }
      candidate.selectedContext = withUsageContext(candidate.selectedContext, candidate.usageContext);
      await withPreviousMainSense(supabase, candidate);
      prepared.push({ candidate, missing: requested, needsReview, existingEnglishTranslation });
    } catch (rowError) { throwIfSourceDeferred();
      errors.push({
        kind: candidate.kind,
        id: candidate.id,
        lemma: candidate.lemma,
        error: safeStringify(rowError),
      });
    }
  }

  // C-1216-05: first which Lexin entries belong to the selected sense (one call for the batch), then the English the card shows
  await bindLexinEnglish(supabase, prepared, errors);
  for (const p of prepared) {
    if (p.candidate.reviewDeferred) continue;
    try {
      await attachRetainedLanguage(supabase, p.candidate, p.missing);
      p.existingEnglishTranslation = englishHintOf(p.candidate, p.existingEnglishTranslation);
      pending.push(p);
    } catch (rowError) { throwIfSourceDeferred();
      errors.push({ kind: p.candidate.kind, id: p.candidate.id, lemma: p.candidate.lemma, error: safeStringify(rowError) });
    }
  }

  if (dryRun || pending.length === 0) {
    return { processed, errors };
  }

  await attachExampleSourceContext(supabase, pending, (c) => (c as EntityCandidate).basisManifest ? cardReader(supabase, c as EntityCandidate) : null);
  await attachGenderRules(supabase, pending);

  // C-1116-09 (G7, decided 16.11.2026): in a full rewrite the translation that is already there is reviewed FIRST, with
  // today's context. Approved -> it stays (a new generation would pick another sense of a many-sense article each run:
  // lyse «лампове масло» / «смолоскип», «цілком» / «яскраво»); only the example, if requested, is made again, in the
  // sense of the kept translation. Refused -> generation as before; if the new one is refused too, the old translation
  // stays but is marked unconfirmed ("≈", low confidence, for review).
  await reviewExistingTranslations(supabase, pending, processed, errors, { store, claimToken, deadlineAt, dryRun });
  // C-1207-08: a card whose G7 review was deferred waits for the next call (no new generation in this one)
  for (let i = pending.length - 1; i >= 0; i--) if (pending[i].candidate.reviewDeferred) pending.splice(i, 1);
  const jobCtx = { store, claimToken, deadlineAt, dryRun };
  await prepareExampleQueue(supabase, pending, processed, errors, jobCtx);

  // D10 27.10.2026: AI translations written in this run, per card id; the
  // homograph check compares with these (both bar cards in one Audit)
  const writtenThisRun = new Map<string, { uk?: string[]; en?: string[] }>();

  // D10 15.10.2026: one chunk = one generation call + one review call.
  // attempt 1 is the single retry of translations rejected by the review.
  const runChunk = async (chunk: PendingItem[], attempt: number): Promise<void> => {
    const retry: PendingItem[] = [];
    // C-1207-08: a risky item deferred in an earlier call continues with its kept proposal (no new generation); an
    // accepted verdict kept before a failed publish is written without a new review; a proposal held by another call
    // is left for later (never reviewed twice at once). out = the items that leave this call (deferred).
    const kept = new Map<number, KeptReview>();
    const out = new Set<number>();
    // C-1217-14: one handler at a time generates a card: the place is taken before the kept proposal is looked up and given
    // back when the new proposal is stored and claimed (reserveReviews)
    const working = new Map<number, Lease>();
    const giveUpWork = async () => {
      for (const [ref, l] of working) { working.delete(ref); try { await leases.release(l); } catch (e) { throwIfSourceDeferred(); console.warn('work lease not released', String(e)); } }
    };
    await Promise.all(chunk.map(async ({ candidate: c, missing }, ref) => {
      if (!continuationEnabled(c, dryRun) || !c.selectedContext) return;
      try {
        const ident = await continuationIdentityFor(c, 'generation', missing);
        const got = await leases.acquire('work', `generation:${ident.prefixKey}`, WORK_LEASE_TTL_S);
        if (got.lease) { working.set(ref, got.lease); return; }
        out.add(ref); errors.push(deferredItemError(c, deferredDecision('claimed', `another call is generating this card; retry_after_s=${got.retryAfterS}`)));
      } catch (e) { throwIfSourceDeferred();
        out.add(ref); errors.push(deferredItemError(c, deferredDecision('budget', `the card could not be reserved, nothing was started: ${safeStringify(e).slice(0, 200)}`)));
      }
    }));
    if (attempt === 0) {
      for (let ref = 0; ref < chunk.length; ref++) {
        const c = chunk[ref].candidate;
        if (out.has(ref) || !continuationEnabled(c, dryRun) || !c.selectedContext) continue;   // C-1215-02: words too
        try {
          const r = await resumeContinuation(store, claimToken, c, 'generation', chunk[ref].missing);
          if (r.skip) { out.add(ref); errors.push(deferredItemError(c, r.skip)); }
          else if (r.kept) kept.set(ref, r.kept);
          else if (exampleAlone(chunk[ref]) && !chunk[ref].acceptedExample) {
            // C-1217-14: an example accepted alone in an earlier call of this job (its translation was refused) stays
            const x = await store.find(await continuationIdentityFor(c, 'example', ['example']));
            const answer = x?.status === 'reviewed' ? x.review_evidence?.approved_proposal?.answer : null;
            if (answer) chunk[ref].acceptedExample = acceptedExampleFields(answer);
          }
        } catch (e) { throwIfSourceDeferred();
          // C-1215-02: an earlier verdict may exist and cannot be read: the item waits instead of paying for a new one
          out.add(ref); errors.push(deferredItemError(c, deferredDecision('error', 'the kept verdict could not be read')));
        }
      }
    }
    const fresh = (ref: number) => !kept.has(ref) && !out.has(ref);

    const batchInput: BatchInputItem[] = generationInputs(chunk, attempt);   // C-1207-12: exported, tested

    // C-1206-07: record what is sent, before the call (attempt 0: Gemini for all; a retry: OpenAI, expressions with
    // the expression generator). previous_rejection of an expression is added below exactly as it is sent.
    for (const item of batchInput) {
      if (!fresh(item.ref)) continue;   // C-1207-08: a kept proposal keeps its own generation history
      const c = chunk[item.ref].candidate;
      const expressionRetry = attempt > 0 && c.kind === 'expression';
      const sent = expressionRetry ? { ...item, previous_rejection: item.previous_rejection ?? c.qualityDiagnostic ?? null } : item;
      c.generationRequests = [...(c.generationRequests ?? []), generationRequestRecord({ attempt,
        provider: attempt > 0 ? 'openai' : 'gemini',
        model: expressionRetry ? EXPRESSION_GENERATION_MODEL : attempt > 0 ? OPENAI_WORD_MODEL
          : Deno.env.get('GEMINI_MODEL') ?? 'gemini-2.5-flash-lite',
        policyVersion: QUALITY_VERSION, request: sent })];
    }

    for (const [ref, k] of kept) {
      chunk[ref].candidate.generationRequests = Array.isArray(k.row.generation_requests) ? k.row.generation_requests as any : [];
    }
    let byRef: Map<number, BatchOutputItem>;
    // C-1207-08: only the items without a kept proposal are generated
    const toGenerate = batchInput.filter(i => fresh(i.ref));

    try {
      if (!toGenerate.length) byRef = new Map();
      else if (attempt > 0 && toGenerate.some(i => chunk[i.ref].candidate.kind === 'expression')) {
        const expressions = toGenerate.filter(i => chunk[i.ref].candidate.kind === 'expression')
          .map(i => ({...i, previous_rejection: i.previous_rejection ?? chunk[i.ref].candidate.qualityDiagnostic ?? null}));
        const words = toGenerate.filter(i => chunk[i.ref].candidate.kind !== 'expression');
        const [a,b] = await Promise.all([generateExpressions(expressions), words.length ? generateWordsOpenAI(words) : Promise.resolve(new Map<number, BatchOutputItem>())]);
        byRef = new Map([...a, ...b]);
      } else if (attempt > 0) {
        // D10 10.11.2026 (agreed): retry of words only -> OpenAI
        byRef = await generateWordsOpenAI(toGenerate);
      } else byRef = await callGeminiBatch(toGenerate);
      // D10 27.10.2026: two-gender nouns, before the review
      for (let ref = 0; ref < chunk.length; ref++) {
        if (!fresh(ref)) continue;   // C-1207-08: a kept proposal is used exactly as it was reviewed / stored
        const fixed = withGenderConvention(chunk[ref].candidate, chunk[ref].missing, byRef.get(ref));
        if (fixed) byRef.set(ref, fixed);
        // C-1117-31 (b, c): a failed second translation is dropped, a missing main-sense reference is named
        if (chunk[ref].acceptedExample && byRef.get(ref)) {
          byRef.set(ref, withAcceptedExample(byRef.get(ref), chunk[ref].acceptedExample!));
        }
        // C-1123-26: adjacent fragments as one, no infinitive «å» - before the first review (fewer pending highlights)
        if (byRef.get(ref) && chunk[ref].missing.includes('example')) byRef.set(ref, tidyHighlightAnswer(byRef.get(ref)));
        const current = byRef.get(ref);
        if (current && chunk[ref].candidate.selectedContext) {
          const normalized = normalizeSenseAnswer(chunk[ref].candidate.selectedContext!, chunk[ref].missing, current);
          byRef.set(ref, applyRetainedRetryTranslation(normalized, batchInput[ref].retained_retry_translation));
        }
      }
      for (const [ref, k] of kept) byRef.set(ref, k.row.proposal);
    } catch (batchError) { throwIfSourceDeferred();
      await giveUpWork();
      const technical = technicalAiFailure(batchError);   // C-1215-02: 503 / timeout / unusable answer -> the next attempt
      for (const p of chunk.filter((_p, ref) => !out.has(ref))) {
        errors.push(technical || isBudgetStop(batchError) ? deferredItemError(p.candidate, failureDeferral(batchError, `batch_call_failed: ${safeStringify(batchError).slice(0, 300)}`)) : {
          kind: p.candidate.kind,
          id: p.candidate.id,
          lemma: p.candidate.lemma,
          error: `batch_call_failed: ${safeStringify(batchError)}`,
        });
      }
      return;
    }

    // C-1207-11 / C-1207-12: a repeated refused translation gets its refusal without a review; the rest is reviewed
    // C-1217-14: a late handler whose place was taken over meanwhile leaves the card to the other one
    for (const [ref, l] of working) if (!out.has(ref) && fresh(ref)) {
      let ours = false;
      try { ours = await leases.keep(l, WORK_LEASE_TTL_S); } catch (e) { throwIfSourceDeferred(); console.warn('work lease unknown', String(e)); }
      if (!ours) { out.add(ref); errors.push(deferredItemError(chunk[ref].candidate, deferredDecision('claimed', 'another call took this card over; retry_after_s=30'))); }
    }
    const reviews = await reviewGeneratedChunk(chunk, byRef, { out, kept, fresh, store, dryRun, attempt, deadlineAt, claimToken, errors, reserved: giveUpWork });
    // C-1207-08: a kept accepted verdict is used without a new review; the continuation of the risky items is kept /
    // closed; every deferred item leaves this call (retryable, nothing written, never a refusal)
    for (const [ref, k] of kept) if (k.row.status === 'reviewed') {
      reviews.set(ref, null);
      chunk[ref].candidate.qualityReview = k.row.review_evidence;
    }
    for (const ref of out) reviews.delete(ref);
    const settled = await settleContinuations(store, claimToken, chunk.flatMap((p, ref) =>
      out.has(ref) || !continuationEnabled(p.candidate, dryRun) || !byRef.get(ref) ? [] :
        [{ ref, candidate: p.candidate, path: 'generation' as const, missing: p.missing, proposal: byRef.get(ref),
          risky: true,   // C-1215-02: the verdict about every new proposal is kept (it was: expressions of a risky group)
          decision: reviews.get(ref), kept: kept.get(ref),
          refusalEvidence: chunk[ref].candidate.qualityDiagnostic }]), errors);   // C-1207-11: a refused translation is remembered
    for (const ref of settled.out) { out.add(ref); reviews.delete(ref); }
    for (let ref = 0; ref < chunk.length; ref++) {
      const d = reviews.get(ref);
      if (!out.has(ref) && reviewDeferral(d)) { out.add(ref); errors.push(deferredItemError(chunk[ref].candidate, d!)); reviews.delete(ref); }
    }
    const acceptedRows = settled.accepted;
    // after the write: closed when confirmed, given back otherwise (the kept verdict is reused, no new review)
    const finishAccepted = async (ref: number, written: boolean, note: string) => {
      const k = acceptedRows.get(ref);
      if (!k) return;
      acceptedRows.delete(ref);
      try {
        if (written) await store.close(k.row.id, claimToken, 'closed', note);
        else await store.release(k.row.id, claimToken, false);
      } catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: continuation close failed', chunk[ref].candidate.id, String(e)); }
    };

    const releasedPairs=new Set<number>();
    for(let ref=0;ref<chunk.length;ref++)if(!out.has(ref)&&reviews.get(ref)!==null&&chunk[ref].missing.includes('example')&&
        releaseRejectedExample(chunk[ref],reviews.get(ref)))releasedPairs.add(ref);

    const repairFailures = new Map<number, Record<string, unknown>>();
    const { repaired, later } = await repairKeptHighlights(chunk.flatMap((p, ref) =>
      !out.has(ref) && reviews.get(ref) === null && p.missing.includes('example') &&
      (p.candidate.qualityReview?.highlight_review as any)?.status === 'pending'
        ? [{ ref, lemma: p.candidate.lemma, pos: p.candidate.pos,
          context: p.candidate.selectedContext!, missing: p.missing, answer: byRef.get(ref) }] : []),
      (ref) => acceptedRows.get(ref), jobCtx, repairFailures, (ref) => chunk[ref].candidate.qualityReview);
    for (const ref of later) { out.add(ref); errors.push(deferredItemError(chunk[ref].candidate, repairLater())); }   // the verdict is given back below
    for (const [ref, trace] of repairFailures) chunk[ref].candidate.qualityReview = withRepairTrace(chunk[ref].candidate.qualityReview, trace);
    for (const [ref, fixed] of repaired) {
      byRef.set(ref, fixed.answer);
      chunk[ref].candidate.qualityReview = fixed.review;
    }

    // Independently review example pairs when only translation correction is still needed.
    const exampleOnlyInputs = chunk.flatMap((p, ref) =>
      !out.has(ref) && exampleAlone(p) && reviews.get(ref) !== null &&
      !examplePairRejected(reviews.get(ref),p.candidate.qualityDiagnostic) && !p.acceptedExample &&
      typeof byRef.get(ref)?.example_nb === 'string' && typeof byRef.get(ref)?.example_translation_ua === 'string'
        ? [{ ref, lemma: p.candidate.lemma, pos: p.candidate.pos, context: p.candidate.selectedContext!,
          missing: ['example'], answer: byRef.get(ref) }] : []);
    if (exampleOnlyInputs.length) {
      // C-1217-14: reserved and saved like every other review; the next attempt (also in another call) uses the accepted example
      const own = new Map<number, KeptReview>();
      try {
        const inJob = exampleOnlyInputs.filter((x) => continuationEnabled(chunk[x.ref].candidate, dryRun));
        const r = await reserveReviews(store, claimToken, inJob.map((x) => ({ ref: x.ref, candidate: chunk[x.ref].candidate,
          path: 'example' as const, missing: ['example'], proposal: acceptedExampleFields(x.answer) })), own);
        const keepExample = (ref: number, review: any) => { chunk[ref].acceptedExample = acceptedExampleFields(review.approved_proposal.answer); };
        for (const [ref, k] of own) if (k.row.status === 'reviewed') keepExample(ref, k.row.review_evidence);
        const saver = verdictSaver(store, claimToken, own);
        await reviewAll(exampleOnlyInputs.filter((x) => !r.out.has(x.ref) && !r.refused.has(x.ref) && own.get(x.ref)?.row.status !== 'reviewed'),
          keepExample, undefined, 'openai', { deadlineAt, onVerdict: saver.onVerdict }).finally(saver.done);
      } catch (error) { throwIfSourceDeferred(); console.warn('example subset review failed', String(error)); }
      for (const k of own.values()) if (!k.row.refusal_code) await giveBack(jobCtx, k);
    }

    const translationOnlyInputs = chunk.flatMap((p, ref) =>
      !out.has(ref) && typeof reviews.get(ref) === 'string' && EXAMPLE_ONLY_REASONS.has(reviews.get(ref)!) &&
      p.missing.includes('example') && p.missing.some(f => f === 'translation_ua' || f === 'translation_en')
        ? [{ ref, lemma: p.candidate.lemma, pos: p.candidate.pos, context: p.candidate.selectedContext!,
          missing: p.missing.filter(f => f === 'translation_ua' || f === 'translation_en'), answer: byRef.get(ref) }] : []);
    const translationOnlyReviews = new Map<number, any>();
    // C-1215-02: the verdict about the translation alone is kept like every other one: a failed review call or a failed
    // publication continues with this translation in the next call (before the generation queue), it is not generated anew
    const translationOnlyRefusals = new Map<number, any>();
    let translationOnlyAccepted = new Map<number, KeptReview>();
    if (translationOnlyInputs.length) {
      let subset = new Map<number, string | null>();
      // C-1217-14: reserved before it is paid for, every verdict saved at once
      const own = new Map<number, KeptReview>();
      const inJob = translationOnlyInputs.filter((x) => continuationEnabled(chunk[x.ref].candidate, dryRun));
      const reserved = await reserveReviews(store, claimToken, inJob.map((x) => ({ ref: x.ref, candidate: chunk[x.ref].candidate,
        path: 'generation' as const, missing: x.missing, proposal: x.answer })), own);
      for (const [ref, d] of reserved.out) { out.add(ref); errors.push(deferredItemError(chunk[ref].candidate, d)); }
      const open = translationOnlyInputs.filter((x) => !reserved.out.has(x.ref) && !reserved.refused.has(x.ref) && own.get(x.ref)?.row.status !== 'reviewed');
      const saver = verdictSaver(store, claimToken, own);
      try {
        subset = await reviewAll(open, (ref, review) => translationOnlyReviews.set(ref, review),
          (ref, review) => translationOnlyRefusals.set(ref, review), 'openai', { deadlineAt, onVerdict: saver.onVerdict, interim: interimOf(own) }).finally(saver.done);
      } catch (error) { throwIfSourceDeferred();
        const reason = failureDeferral(error, `translation-only review failed: ${safeStringify(error).slice(0, 300)}`);
        for (const x of open) subset.set(x.ref, own.get(x.ref)?.verdict ? own.get(x.ref)!.verdict!.decision : reason);
      }
      for (const [ref, r] of reserved.refused) { subset.set(ref, r.code); translationOnlyRefusals.set(ref, r.evidence); }
      for (const [ref, k] of own) if (k.row.status === 'reviewed') { subset.set(ref, null); translationOnlyReviews.set(ref, k.row.review_evidence); }
      const kept = await settleContinuations(store, claimToken, inJob.filter((x) => !reserved.out.has(x.ref) && !reserved.refused.has(x.ref)).map((x) => ({ ref: x.ref, kept: own.get(x.ref), candidate: { ...chunk[x.ref].candidate,
        qualityReview: translationOnlyReviews.get(x.ref) }, path: 'generation' as const, missing: x.missing, proposal: x.answer,
        risky: true, decision: subset.get(x.ref), refusalEvidence: translationOnlyRefusals.get(x.ref) })), errors);
      translationOnlyAccepted = kept.accepted;
      for (const ref of kept.out) { out.add(ref); translationOnlyReviews.delete(ref); }
      // C-1207-08: a deferred translation-only review leaves this call too (retryable, not a refusal)
      for (const [ref, d] of subset) if (!out.has(ref) && reviewDeferral(d)) { out.add(ref); errors.push(deferredItemError(chunk[ref].candidate, d!)); }
    }

    for (let idx = 0; idx < chunk.length; idx++) {
      if (out.has(idx)) continue;   // C-1207-08: deferred - reported above, nothing written
      const p = chunk[idx];
      // C-1207-06 (A): the answer with only the pairs the review accepted (homograph check, kept sense, write)
      const proposedAi = byRef.get(idx);
      const ai = proposedAi ? acceptedTranslations(proposedAi, p.candidate.qualityReview) : undefined;

      if (!ai) {
        errors.push({
          kind: p.candidate.kind,
          id: p.candidate.id,
          lemma: p.candidate.lemma,
          error: 'missing_in_batch_response: Gemini did not return an entry for this ref',
        });
        continue;
      }

      if (p.candidate.diagnoseOnly) {
        const identityMatches = typeof ai.lemma === 'string' && ai.lemma === p.candidate.lemma;
        const reason = !identityMatches ? 'AI_IDENTITY_MISSING_OR_MISMATCH' : reviews.get(idx) ?? null;
        processed.push({ kind: p.candidate.kind, id: p.candidate.id, lemma: p.candidate.lemma,
          pos: p.candidate.pos, diagnostic_only: true, quality_version: QUALITY_VERSION,
          would_accept: identityMatches && reviews.has(idx) && reviews.get(idx) === null,
          quality_reason: reason, source_context: JSON.parse(p.candidate.selectedContext!),
          proposal: { translation_en: cleanList(ai.translation_en, maxVariantsFor(p.candidate.kind)),
            translation_ua: cleanList(ai.translation_ua, maxVariantsFor(p.candidate.kind)),
            example_nb: typeof ai.example_nb === 'string' ? ai.example_nb.slice(0, 800) : null,
            example_translation_ua: typeof ai.example_translation_ua === 'string' ? ai.example_translation_ua.slice(0, 800) : null },
          review: p.candidate.qualityDiagnostic ?? p.candidate.qualityReview ?? null,
          translations_written: 0, example_written: false });
        if (reason) errors.push({ id: p.candidate.id, error: reason });
        continue;
      }

      const aiLemma = typeof ai.lemma === 'string' ? normalizeKey(ai.lemma) : null;
      const candidateLemma = normalizeKey(p.candidate.lemma);

      if (aiLemma !== null && aiLemma !== candidateLemma) {
        errors.push({
          kind: p.candidate.kind,
          id: p.candidate.id,
          lemma: p.candidate.lemma,
          error: `ref_lemma_mismatch: expected "${p.candidate.lemma}", got "${ai.lemma}" for ref ${idx} — skipped, not written`,
        });
        await finishAccepted(idx, true, 'not written: ref_lemma_mismatch');
        continue;
      }

      if (reviews.get(idx) !== null ||
          typeof ai.lemma !== 'string' || ai.lemma !== p.candidate.lemma) {
        // D10 15.10.2026 (agreed): a translation rejected by the second model
        // gets ONE more generation (in one batch with the other rejected
        // words of this chunk) before it is recorded as rejected.
        const rejection = reviews.get(idx);
        p.refused = typeof rejection === 'string' && typeof ai.lemma === 'string' && ai.lemma === p.candidate.lemma
          ? { verdict: rejection, diagnostic: p.candidate.qualityDiagnostic } : undefined;
        // A later joint rejection releases the pair; at most one extra repair, never another loop.
        if(claimReleasedExampleRetry(p,attempt,releasedPairs.has(idx))) {
          p.candidate.qualityReview=undefined;
          p.candidate.retryReason='The previously fixed example pair failed the current joint review. Repair it: '+rejectionReason(p.candidate.qualityDiagnostic);
          retry.push(p);continue;
        }
        const translationOnlyReview = translationOnlyReviews.get(idx);
        if (translationOnlyReview && typeof ai.lemma === 'string' && ai.lemma === p.candidate.lemma &&
            !homographClash(p.candidate, p.missing, ai, writtenThisRun).length) {
          const fields = p.missing.filter(f => f === 'translation_ua' || f === 'translation_en');
          p.candidate.qualityReview = translationOnlyReview;
          const own = translationOnlyAccepted.get(idx);   // C-1215-02
          const blocked = own ? await confirmBeforePublish(store, claimToken, own, () => basisStillReviewed(supabase, p.candidate)) : null;
          if (blocked) { errors.push(publishBlockedError(p.candidate, blocked)); continue; }
          p.candidate.publishContinuation = own
            ? { id: own.row.id, token: claimToken, context_sha: own.ident.contextSha, note: 'written (translation only)' } : null;
          try {
            const saved = await writeAiResult(supabase, p.candidate, fields, p.needsReview, p.existingEnglishTranslation, ai)
              .finally(() => { p.candidate.publishContinuation = null; });
            // a word reports a refused write in its entry: it was counted as saved and only the example was made
            if (saved.write_errors) throw new Error((saved.write_errors as string[]).join('; '));
            processed.push({ ...saved, example_left_for_review: true });
            translationOnlyAccepted.delete(idx);   // closed by the publication itself
          } catch (error) { throwIfSourceDeferred();
            const guard = guardFailureOf(error);
            errors.push(guard ? guardDeferredError(p.candidate, guard)
              : writeFailureError(p.candidate, error, 'TRANSLATION_SUBSET_WRITE_FAILED'));
            if (guard) { await afterGuardFailure(store, claimToken, own, guard); translationOnlyAccepted.delete(idx); }
            continue;
          }
          // C-1207-06 (A): the kept sense is the one of the written (accepted) pairs
          const keptAi = acceptedTranslations(ai, translationOnlyReview);
          p.candidate.selectedContext = withKeptSense(withoutConflictingEnglish(p.candidate.selectedContext!, translationOnlyReview),   // C-1216-02
            Array.isArray(keptAi.translation_ua) ? keptAi.translation_ua : [], englishForExample(keptAi.translation_en, translationOnlyReview));
          p.missing = ['example'];
          p.candidate.qualityReview = undefined;
          p.candidate.retryReason = 'Keep the accepted translations and repair only the example pair. ' + rejectionReason(p.candidate.qualityDiagnostic);
          if (attempt === 0) retry.push(p);
          else errors.push({ id: p.candidate.id, lemma: p.candidate.lemma, error: rejection,
            ...reviewRefusalDetail(p.candidate.qualityDiagnostic) });
          continue;
        }

        // D10 11.11.2026 (agreed after 442): the retry failed ONLY on the example (missing / highlights) ->
        // one more pass for the translations alone, so a good translation is not lost with a bad example.
        // The word keeps "no example" in the problem list. C-1116-05: expressions too (published without the example).
        // C-1116-05: the same translation-only pass for expressions (publish without the example, the old one stays)
        if (attempt === 1 && typeof rejection === 'string' && EXAMPLE_ONLY_REASONS.has(rejection) &&
            p.missing.includes('example') &&
            p.missing.some((f) => f === 'translation_ua' || f === 'translation_en') &&
            typeof ai.lemma === 'string' && ai.lemma === p.candidate.lemma) {
          p.missing = p.missing.filter((f) => f === 'translation_ua' || f === 'translation_en');
          p.candidate.qualityReview = undefined;
          p.candidate.retryReason = 'Only the translation is requested now; the example was not usable.';
          p.candidate.qualityDiagnostic = undefined;
          retry.push(p);
          continue;
        }
        if (attempt === 0 && typeof rejection === 'string' && REVIEW_RETRY_REASONS.has(rejection) &&
            typeof ai.lemma === 'string' && ai.lemma === p.candidate.lemma) {
          p.candidate.qualityReview = undefined;
          // D10 10.11.2026: keep the reason for the retry prompt before the diagnostic is cleared
          if (p.candidate.kind !== 'expression' && p.candidate.qualityDiagnostic) {
            p.candidate.retryReason = rejectionReason(p.candidate.qualityDiagnostic);
          }
          if (p.candidate.kind !== 'expression') p.candidate.qualityDiagnostic = undefined;
          retry.push(p);
          continue;
        }
        await recordRefused(p, rejection, attempt + 1);
        continue;
      }

      // D10 27.10.2026 (agreed): the same translation as another homograph
      // card -> one more generation with the updated list, then "for review";
      // an identical translation is never written.
      const clash = homographClash(p.candidate, p.missing, ai, writtenThisRun);
      if (clash.length) {
        await finishAccepted(idx, true, 'not written: homograph clash');
        if (attempt === 0) {
          await applyHomographConstraint(supabase, p.candidate, p.missing, writtenThisRun);
          p.candidate.retryReason = homographRetryFeedback(clash);
          p.candidate.qualityReview = undefined;
          p.candidate.qualityDiagnostic = undefined;
          p.refused = undefined;   // C-1216-18: not a review verdict
          retry.push(p);
          continue;
        }
        processed.push({ kind: p.candidate.kind, id: p.candidate.id, lemma: p.candidate.lemma,
          needs_review: true, needs_review_fields: p.missing, quality_version: QUALITY_VERSION,
          quality_reason: HOMOGRAPH_SAME_TRANSLATION, homograph_clash: clash,
          translations_written: 0, example_written: false });
        errors.push({ id: p.candidate.id, error: `${HOMOGRAPH_SAME_TRANSLATION} ${JSON.stringify(clash)}` });
        const { error: markError } = await supabase.rpc('d10_record_ai_review_rejection_v1', {
          p_job_id: p.candidate.jobId ?? null, p_lexeme_id: p.candidate.id, p_reason: HOMOGRAPH_SAME_TRANSLATION,
          p_detail: { clash, attempts: attempt + 1 },
        });
        if (markError) errors.push({ id: p.candidate.id, error: `review_mark_failed: ${safeStringify(markError)}` });
        continue;
      }

      const keptRow = acceptedRows.get(idx);
      const blocked = keptRow ? await confirmBeforePublish(store, claimToken, keptRow,
        () => basisStillReviewed(supabase, p.candidate)) : null;   // C-1207-18
      if (blocked) {
        acceptedRows.delete(idx);
        errors.push(publishBlockedError(p.candidate, blocked));
        continue;
      }
      // C-1207-19: a kept verdict is published from its continuation (owned and closed in the publication's transaction)
      p.candidate.publishContinuation = keptRow
        ? { id: keptRow.row.id, token: claimToken, context_sha: keptRow.ident.contextSha, note: 'written' } : null;
      try {
        const entry = await writeAiResult(supabase, p.candidate, p.missing, p.needsReview, p.existingEnglishTranslation, ai)
          .finally(() => { p.candidate.publishContinuation = null; });
        processed.push(entry);
        await finishAccepted(idx, !entry.write_errors, 'written');   // C-1207-08
        // D10 27.10.2026: remember what this card got (homograph check)
        if (p.candidate.kind === 'lexeme' && Number(entry.translations_written ?? 0) > 0) {
          const maxVariants = maxVariantsFor(p.candidate.kind);
          writtenThisRun.set(p.candidate.id, {
            ...(p.missing.includes('translation_ua') ? { uk: cleanList(ai.translation_ua, maxVariants) } : {}),
            ...(p.missing.includes('translation_en') ? { en: cleanList(ai.translation_en, maxVariants) } : {}),
          });
        }
        // D10 15.10.2026 / C-1123-34: an accepted translation or example removes the "for review" mark - C-1207-19 stage
        // B: in the transaction of the publication (exactly the mark the basis read saw), not as a separate write after it

        // C-1215-02: the cause of a refused word publication decides about the retry (it was hidden in the entry and a lost
        // connection was final for the word)
        if (entry.write_errors) errors.push(writeFailureError(p.candidate, new Error((entry.write_errors as string[]).join('; ')), 'WORD_PUBLISH_FAILED'));

        if (entry.pos_mismatch_filtered) {
          // D10 17.10.2026 (agreed): the answer was of another part of speech
          // and nothing was written -> the word is marked "for review" like a
          // translation rejected after the retry (same table, same effect:
          // the job is not stopped, the word stays without a translation).
          if (p.candidate.kind === 'lexeme' && Number(entry.translations_written ?? 0) === 0) {
            const { error: markError } = await supabase.rpc('d10_record_ai_review_rejection_v1', {
              p_job_id: p.candidate.jobId ?? null, p_lexeme_id: p.candidate.id, p_reason: 'AI_POS_MISMATCH_FILTERED',
              p_detail: { fields: entry.pos_mismatch_filtered, attempts: attempt + 1 },
            });
            if (markError) errors.push({ id: p.candidate.id, error: `review_mark_failed: ${safeStringify(markError)}` });
          }
          errors.push({
            kind: p.candidate.kind,
            id: p.candidate.id,
            lemma: p.candidate.lemma,
            error: `pos_mismatch_filtered: fields ${JSON.stringify(entry.pos_mismatch_filtered)} looked like a different part of speech than "${p.candidate.pos}" — not written, flagged needs_review instead`,
          });
        }
      } catch (writeError) { throwIfSourceDeferred();
        const guard = guardFailureOf(writeError);   // C-1207-19
        if (guard) {
          errors.push(guardDeferredError(p.candidate, guard));
          await afterGuardFailure(store, claimToken, acceptedRows.get(idx), guard);
          acceptedRows.delete(idx);
          continue;
        }
        errors.push(writeFailureError(p.candidate, writeError));   // C-1215-02
        // C-1207-08: the publish failed - the kept verdict is reused in the next call (no new review)
        await finishAccepted(idx, false, '');
      }
    }
    // C-1207-08: an accepted row not written by any branch above is given back (kept for the next call)
    for (const ref of [...acceptedRows.keys()]) await finishAccepted(ref, false, '');
    for (const k of translationOnlyAccepted.values()) await giveBack(jobCtx, k);   // C-1215-02
    // C-1123-13 (agreed 23.11.2026, queries 663 / 660: a call of 3 expressions still passed the 40 s of the batch
    // worker): the in-call retry (a second generation + review, ~15-20 s) starts only while the call is young. Later the
    // rejected items go back to the batch worker as an attributed, retryable answer ("temporarily unavailable") and get
    // their retry in the next call (a fresh first attempt); the items already written stay done. Before, the whole call
    // was cut off at 40 s and every item of it (also the done ones) went to retry.
    if (retry.length > 0) {
      if (Date.now() - callStartedAt > IN_CALL_RETRY_START_LIMIT_MS) {
        for (const p of retry) {
          // C-1216-18: the job gives this item no next call - its verdict is final, however many calls it took. Before, the
          // mark of D108 was set only when the second attempt fitted into the same call (stå elg, 06862b39: three refused
          // proposals, no mark). Without a verdict (homograph clash) it stays a technical retry, the old status is kept.
          if (p.candidate.finalAttempt && p.refused) {
            p.candidate.qualityDiagnostic = p.refused.diagnostic as typeof p.candidate.qualityDiagnostic;
            await recordRefused(p, p.refused.verdict, attempt + 1);
            continue;
          }
          errors.push({
            kind: p.candidate.kind,
            id: p.candidate.id,
            lemma: p.candidate.lemma,
            error: 'AI_RETRY_NEXT_CALL: the second attempt is left for the next call (time budget of this call, temporarily unavailable)',
            // C-1215-03: a counted attempt; after the last one the card shows why its proposals were refused (without the
            // refusal codes: they would end the item at once)
            retry_reason: String(p.candidate.retryReason ?? '').replace(/AI_[A-Z_]+:?/g, '').slice(0, 300) || undefined,
          });
        }
      } else {
        await runChunk(retry, attempt + 1);
      }
    }
  };

  // C-1215-02: a translation of an earlier call of this job that was reviewed without its example (or waits for that review)
  // is finished first; then only the example is left, made for the translation the card now shows
  for (const p of [...pending]) {
    const c = p.candidate;
    const fields = p.missing.filter((f) => f === 'translation_ua' || f === 'translation_en');
    if (!fields.length || !p.missing.includes('example') || !c.selectedContext || !continuationEnabled(c, dryRun)) continue;
    const leave = () => { pending.splice(pending.indexOf(p), 1); };
    try { if (!(await hasLiveContinuation(store, c, 'generation', fields))) continue; }
    catch (e) { throwIfSourceDeferred();
      errors.push(deferredItemError(c, deferredDecision('error', 'the kept translation verdict could not be read'))); leave(); continue;
    }
    const failedBefore = errors.length, writtenBefore = processed.length;
    await runChunk([{ ...p, missing: [...fields] }], 0);
    const written = processed.slice(writtenBefore).some((x) => x.id === c.id && Number(x.translations_written ?? 0) > 0 && !x.write_errors);
    if (!written || errors.length > failedBefore) { leave(); continue; }   // its outcome is reported by the chunk
    p.missing = ['example'];
    c.qualityReview = undefined; c.qualityDiagnostic = undefined; c.retryReason = undefined;
    const rest = [p];
    await prepareExampleQueue(supabase, rest, processed, errors, jobCtx);
    if (!rest.length) leave();
  }
  for (let i = 0; i < pending.length; i += BATCH_SIZE) {
    await runChunk(pending.slice(i, i + BATCH_SIZE), 0);
  }

  return { processed, errors };
}

// C-1116-09 (G7): the AI translations already on the card (exactly one uk and one en, written by AI).
// C-1117-06: or two of each (rank 1 and 2), each row with its sense; returned in rank order.
// C-1207-12: the generation request items of one chunk (runChunk), exported for the handler-level tests: the first
// generation after a G7 refusal carries the reviewer's reason (previous_rejection), a retry the reason of its refusal.
type GenerationItem = { candidate: EntityCandidate; missing: string[]; existingEnglishTranslation: string | null;
  acceptedExample?: ReturnType<typeof acceptedExampleFields> };
export function generationInputs(chunk: GenerationItem[], attempt: number): BatchInputItem[] {
  return chunk.map((p, idx) => {
    const last = attempt > 0
      ? p.candidate.retryReason ?? (p.candidate.qualityDiagnostic ? rejectionReason(p.candidate.qualityDiagnostic) : null)
      : null;
    const g7 = (attempt === 0 || (p.candidate.kind === 'expression' &&
      p.missing.some(field => field === 'translation_ua' || field === 'translation_en')))
      ? g7FeedbackFor(p.candidate.g7Old) : null;
    const previousRejection = [last, g7].filter(Boolean).join(' Earlier review: ');
    const retained = attempt > 0 && p.candidate.kind === 'expression'
      ? retainedRetryTranslation(p.candidate.selectedContext, p.missing, p.candidate.qualityDiagnostic)
      : null;
    return {
      ref: idx,
      lemma: p.candidate.lemma,
      display_form: p.candidate.displayForm ?? p.candidate.lemma,
      pos: p.candidate.pos,
      missing: p.acceptedExample ? p.missing.filter(f => f !== 'example') : p.missing,
      ...(p.acceptedExample ? { accepted_example: p.acceptedExample } : {}),
      existing_english_translation: p.existingEnglishTranslation,
      authoritative_dictionary_context: p.candidate.selectedContext!,
      max_variants: maxVariantsForCandidate(p.candidate),
      ...(previousRejection ? { previous_rejection: previousRejection } : {}),
      ...(retained ? { retained_retry_translation: retained } : {}),
    };
  });
}

// C-1207-12: the review step of one generated chunk (runChunk), exported for the handler-level tests. A generated
// translation that a semantic review already refused for this card, basis and senses in this job is not reviewed again
// (C-1207-11): it gets its refusal, no reviewer model is called; every other item goes to reviewAll as before.
export async function reviewGeneratedChunk(chunk: Array<GenerationItem & { candidate: EntityCandidate }>,
  byRef: Map<number, BatchOutputItem>,
  o: { out: Set<number>; kept: Map<number, KeptReview>; fresh: (ref: number) => boolean; store: ContinuationStore;
    dryRun: boolean; attempt: number; deadlineAt: number; claimToken: string; errors: Record<string, unknown>[];
    reserved?: () => Promise<void> }): Promise<Map<number, string | null>> {
  const { out, kept, fresh, store, dryRun, attempt, deadlineAt, claimToken, errors } = o;
  // C-1207-11: a generated translation that a semantic review already refused for this card, basis and senses in this job
  // is not reviewed again (the example and its highlights do not count): it gets the refusal it already has
  const repeated = new Map<number, { code: string; evidence: unknown }>();
  for (const [ref, p] of chunk.entries()) {
    if (out.has(ref) || kept.get(ref) || !continuationEnabled(p.candidate, dryRun) || !byRef.get(ref) || !fresh(ref)) continue;
    try {
      // C-1207-11: an expression - the refused translation, also next to another example; C-1215-02: exactly this proposal
      // (every field) refused earlier in the job, words too
      const hit = (p.candidate.kind === 'expression' ? await repeatedRefusal(store, p.candidate, p.missing, withCardTranslation(byRef.get(ref), p)) : null) ??
        await rememberedRefusal(store, p.candidate, p.missing, byRef.get(ref), 'generation');
      if (hit) repeated.set(ref, hit);
    } catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: refused-translation lookup failed', p.candidate.id, String(e)); }
  }
  // C-1217-14: the new proposals are stored and claimed before they are reviewed; then the card may be given back
  const r = await reserveReviews(store, claimToken, chunk.flatMap((p, ref) => out.has(ref) || repeated.has(ref) || !byRef.get(ref) ||
    !continuationEnabled(p.candidate, dryRun) ? [] : [{ ref, candidate: p.candidate, path: 'generation' as const, missing: p.missing, proposal: byRef.get(ref) }]), kept);
  for (const [ref, d] of r.out) { out.add(ref); errors.push(deferredItemError(chunk[ref].candidate, d)); }
  for (const [ref, x] of r.refused) repeated.set(ref, x);
  await o.reserved?.();
  const saver = verdictSaver(store, claimToken, kept);
  let reviews = new Map<number, string | null>();
  try {
    reviews = await reviewAll(chunk.flatMap((p, ref) => out.has(ref) || repeated.has(ref) || kept.get(ref)?.row.status === 'reviewed' ? [] :
      [{ ref, lemma: p.candidate.lemma, pos: p.candidate.pos,
        context: p.candidate.selectedContext!, missing: p.missing, answer: withCardTranslation(byRef.get(ref), p),
        ...(p.missing.includes('example') && p.candidate.genderRule
          ? { gender_alternatives: genderAlternativeLabels(p.candidate.genderRule) } : {}) }]),
      (ref, evidence) => { chunk[ref].candidate.qualityReview = evidence; },
      (ref, evidence) => { chunk[ref].candidate.qualityDiagnostic = evidence; },
      WORD_REVIEWER, { deadlineAt, onVerdict: saver.onVerdict, interim: interimOf(kept) }).finally(saver.done);
  } catch (e) { throwIfSourceDeferred();
    // C-1215-02: a failed review call is a deferral with its proposal kept, not a refusal of the proposal (the text
    // «Error: AI_POS_SENSE_REVIEW_HTTP_503» was final for the item: not retried, no translation)
    const reason = failureDeferral(e, `review failed: ${safeStringify(e).slice(0, 300)}`);
    // C-1217-14: a verdict of this group that arrived before the failure is a verdict
    for (let ref = 0; ref < chunk.length; ref++) if (!out.has(ref) && kept.get(ref)?.row.status !== 'reviewed') {
      const v = kept.get(ref)?.verdict;
      reviews.set(ref, v ? v.decision : reason);
    }
  }
  for (const [ref, r] of repeated) { reviews.set(ref, r.code); chunk[ref].candidate.qualityDiagnostic = r.evidence as any; }
  return reviews;
}

// C-1207-14: a current NAOB publication without a recorded identity (published before 07.12, unchanged since): its
// identity is derived from the cached page of exactly that publication (the database returned it only when its sha256
// equals the publication's) with the publication's own function. The page itself is not kept in the facts.
export function withSnapshotIdentities(facts: NaobBasisFacts): NaobBasisFacts {
  const out: NaobBasisFacts = {};
  for (const [k, v] of Object.entries(facts ?? {})) {
    if (!v) continue;
    const { cache_html, ...rest } = v as any;
    if (!rest.identity && typeof cache_html === 'string' && cache_html) {
      const identity = naobIdentityOf(cache_html);
      out[k] = identity ? { ...rest, identity, identity_source: 'cache_snapshot' } : rest;
    } else out[k] = rest.identity ? { ...rest, identity_source: 'recorded' } : rest;
  }
  return out;
}

async function existingAiTranslations(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate, requested?: string[]) {
  // C-1207-19 stage B: the old content the review sees is read with the basis (card_ai_content): the version a refusal or
  // a retirement concerns; updated_at (C-1207-13: approval time fallback) comes with the same read
  let content: BasisReadResult;
  try { content = await cardAiContent(supabase, candidate); }
  catch (error) { throwIfSourceDeferred(); throw new Error(`G7_TRANSLATION_READ_FAILED: ${error instanceof Error ? error.message : String(error)}`); }
  const versions = (content.meta?.translations ?? {}) as Record<string, string>;
  const data = ((content.rows[0]?.translations ?? []) as any[])
    .filter((r) => ['uk', 'en'].includes(r.language_code) && ['primary', 'expression_primary'].includes(r.translation_type))
    .map((r) => ({ ...r, source: AI_SOURCE, updated_at: versions[r.id] ?? null }));
  const ai = (data ?? []).filter((r: any) => String(r.source ?? '').toLowerCase() === AI_SOURCE &&
    typeof r.translation === 'string' && r.translation.trim() &&
    (candidate.kind === 'expression' || r.translation_type === 'primary'));
  const byRank = (a: any, b: any) => Number(a.translation_rank ?? 999) - Number(b.translation_rank ?? 999);
  const uk = ai.filter((r: any) => r.language_code === 'uk').sort(byRank);
  const en = ai.filter((r: any) => r.language_code === 'en').sort(byRank);
  // C-1127 (27.11.2026, agreed): selectOldPairs - a bound pair as before; two rows without sense addresses or unequal
  // numbers with both languages present -> the rank-1 pair alone goes to the review (797: 452 expressions were skipped);
  // no English row -> null (a new translation, as before)
  const oneField = requested?.filter(f => f === 'translation_ua' || f === 'translation_en');
  if (oneField?.length === 1) {
    const rows = oneField[0] === 'translation_ua' ? uk : en;
    if (!rows.length) return null;
    // Single-language publication accepts one selected main sense; do not invent
    // a partner from a stale AI row of the other language.
    const chosen = rows.length === 2 && candidate.selectedContext
      ? singleReviewCandidate(rows, JSON.parse(candidate.selectedContext)) ?? rows[0] : rows[0];
    return { uk: oneField[0] === 'translation_ua' ? [chosen] : [],
      en: oneField[0] === 'translation_en' ? [chosen] : [], rank1Only: rows.length > 1 && chosen === rows[0],
      fromSecond: chosen !== rows[0], borrowedFrom: undefined };
  }
  const own = selectOldPairs(uk, en, (r: any) => oldSenseRef(r));
  // C-1130 (30.11.2026): only the card's OWN old pair. The content of a hidden duplicate card is not offered to the
  // main card any more (C-1129 M179 removed): another card's data is never a basis. No own pair -> null -> a new
  // translation from the card's own sources, exactly as before C-1129.
  return own ? { ...own, borrowedFrom: undefined as string | undefined } : null;
}

// C-1117-36 (agreed 18.11.2026): the card's old AI example with its reviewed highlights (null = none usable). It is
// reviewed together with the old translation (one review call, cheaper than a new generation); kept when approved.
async function existingAiExample(supabase: ReturnType<typeof createEnrichmentClient>, candidate: EntityCandidate):
  Promise<{ example_nb: string; example_translation_ua: string; example_highlights_nb: string[]; example_highlights_uk: string[]; stored: { id: string; updatedAt: string }; borrowedFrom?: string } | null> {
  // C-1207-19 stage B: read with the basis (card_ai_content); the row version and the full evidence come with the same read
  let content: BasisReadResult;
  try { content = await cardAiContent(supabase, candidate); } catch { throwIfSourceDeferred(); return null; }
  const meta = (content.meta?.examples ?? {}) as Record<string, { updated_at: string; enrichment_evidence: any }>;
  const data = ((content.rows[0]?.examples ?? []) as any[]).filter((x) => x.language_code === 'nb').slice(0, 2)
    .map((x) => ({ id: x.id, updated_at: meta[x.id]?.updated_at ?? null, example_text: x.example_text, translation_uk: x.translation_uk,
      enrichment_evidence: meta[x.id]?.enrichment_evidence ?? null }));
  const row = data?.length === 1 ? data[0] : null;
  const answer = row ? oldAiExamplePair(row) : null;
  if (answer && row) return { ...answer, stored: { id: row.id, updatedAt: row.updated_at } };
  // C-1130: no example of a hidden duplicate card (C-1129 M179 removed); no own old example -> a new one, as before
  return null;
}

async function recordOldExampleReview(
  supabase: ReturnType<typeof createEnrichmentClient>,
  old: NonNullable<Awaited<ReturnType<typeof existingAiExample>>>,
  candidate: EntityCandidate,
  decision: string | null | undefined,
  errors: Record<string, unknown>[],
  verdict: Record<string, unknown> | null | undefined = candidate.qualityDiagnostic,
): Promise<void> {
  // A main-card verdict must never rewrite the hidden card's historical review.
  if (old.borrowedFrom) return;
  const diagnostic = verdict as any;
  const rejected = decision != null && diagnostic?.stage === 'model_review' &&
    diagnostic.identity_matches === true && diagnostic.example_supported === false;
  console.info('ai-enrichment-worker: old example review', {
    card: candidate.id, example: old.stored.id, decision, rejected,
    reason: diagnostic?.reason ?? null,
  });
  if (!rejected) return;
  // C-1207-19 stage B: the mark changes which example the card shows - the basis and the row version are checked in the
  // transaction of the mark (d10_mark_old_word_example_rejected_guarded_v1)
  const { data, error } = await supabase.rpc('d10_mark_old_word_example_rejected_guarded_v1', {
    p_id: old.stored.id, p_updated_at: old.stored.updatedAt,
    p_lexeme_id: candidate.id, p_reason: String(diagnostic.reason ?? '').slice(0, 800), p_manifest: candidate.basisManifest ?? [],
  });
  if (error) {
    const guard = guardFailureOf(error.message ?? error);
    errors.push({ id: candidate.id, error: guard ? `OLD_EXAMPLE_REJECTION_DEFERRED: ${guard}` : 'OLD_EXAMPLE_REJECTION_WRITE_FAILED' });
    return;
  }
  applyRefreshed(candidate.basisManifest, (data as any)?.refreshed);
}

export async function reviewExistingTranslations(
  supabase: ReturnType<typeof createEnrichmentClient>,
  pending: Array<{ candidate: EntityCandidate; missing: string[]; needsReview: string[]; existingEnglishTranslation: string | null }>,
  processed: Record<string, unknown>[],
  errors: Record<string, unknown>[],
  // C-1207-08: the continuation store, this call's claim token and deadline (the G7 re-check is a risky group)
  ctx: { store: ContinuationStore; claimToken: string; deadlineAt: number; dryRun: boolean },
): Promise<void> {
  const eligible: Array<{ p: typeof pending[number]; old: { uk: any[]; en: any[] }; answer: Record<string, unknown>;
    reviewed: string[]; oldExample: Awaited<ReturnType<typeof existingAiExample>> }> = [];
  const examplesToReview: Array<{
    candidate: EntityCandidate;
    old: NonNullable<Awaited<ReturnType<typeof existingAiExample>>>;
  }> = [];
  for (const p of pending) {
    const c = p.candidate;
    if (!c.revalidateAi || c.diagnoseOnly || !c.selectedContext) continue;
    const translationFields = p.missing.filter(f => f === 'translation_ua' || f === 'translation_en');
    if (!translationFields.length) continue;
    try {
      if (translationFields.length === 1) await attachRetainedLanguage(supabase, c, p.missing);
      const oldExample = p.missing.includes('example') && c.kind === 'lexeme'
        ? await existingAiExample(supabase, c) : null;
      const queueExample = () => {
        if (oldExample) examplesToReview.push({ candidate: c, old: oldExample });
      };
      const old = await existingAiTranslations(supabase, c, translationFields);
      if (!old) { queueExample(); continue; }
      // R2 (27.11.2026): the old pairs against the expected main sense of today's basis BEFORE the review: kept,
      // reordered (both languages bound to the same senses) or made new (expected sense missing / binding unproven)
      let source: any = null;
      try { source = JSON.parse(c.selectedContext); } catch { throwIfSourceDeferred(); }
      const single = translationFields.length === 1;
      // C-1216-05: no Lexin entry is proven to be of this sense - the Ukrainian is judged alone
      if (single && source.one_translation_only !== true && !String(source[translationFields[0] === 'translation_ua'
          ? 'kept_english_translation' : 'kept_ukrainian_translation'] ?? '').trim()) {
        throw new Error('RETAINED_LANGUAGE_READ_FAILED: the displayed partner translation could not be established');
      }
      const ukRows = old.uk.map((r: any) => ({ translation: String(r.translation), sense: oldSenseRef(r) }));
      const enRows = old.en.map((r: any) => ({ translation: String(r.translation), sense: oldSenseRef(r) }));
      const selected = single ? (ukRows.length ? ukRows : enRows) : null;
      const plan = planKeptPairs(source, selected ?? ukRows, selected ?? enRows);
      if (single) {
        if (translationFields[0] === 'translation_ua') plan.en = source.kept_english_translation ? [source.kept_english_translation] : [];
        else plan.uk = source.kept_ukrainian_translation ? [source.kept_ukrainian_translation] : [];
      }
      if (plan.action === 'regenerate') {
        c.g7Outcome = `regenerated:${plan.reason}`;
        // C-1217-07: the sense this translation names is in the article no longer - when the new one is refused too, the old one
        // stays with the mark of D108 (it stayed as if it were confirmed)
        if (c.kind === 'expression' && plan.reason === 'expected_sense_missing' && ukRows[0]?.sense && !plan.expected.offered.includes(ukRows[0].sense)) {
          c.g7Old = g7OldOf(old, `OLD_SENSE_GONE: the sense of the old translation («${ukRows[0].sense}») is not in the article today`, 'AI_SENSE_REF_UNKNOWN');
        }
        queueExample(); continue;
      }
      c.g7Outcome = plan.action === 'reorder' ? 'reordered' : old.rank1Only ? 'kept:rank1_of_unbound_rows' : 'kept';
      // C-1118-03: a card with homograph cards keeps an old AI translation only if it carries its clarification in
      // parentheses (rule: always); otherwise a new translation is made (bok II «бук» -> «бук (дерево)»)
      if (c.kind === 'lexeme' && (await loadHomographSiblings(supabase, c)).length &&
          [...old.uk, ...old.en].some((r: any) => !hasClarification(r?.translation))) {
        queueExample();
        continue;
      }
      // C-1117-36: the old example goes into the same review when an example is asked
      const example = c.kind === 'lexeme' ? oldExample :
        p.missing.includes('example') ? await existingAiExample(supabase, c) : null;
      if ('fromSecond' in old && old.fromSecond) c.g7Outcome = 'review:second_as_main';
      eligible.push({ p, old, oldExample: example, reviewed: example ? [...translationFields, 'example'] : [...translationFields],
        answer: { lemma: c.lemma, kept_translation: true,
        ...(old.borrowedFrom ? { duplicate_content_origin: old.borrowedFrom } : {}),
        sense_refs: plan.senseRefs,
        translation_ua: plan.uk,
        translation_en: plan.en,
        ...(example ? { kept_example: true, example_nb: example.example_nb, example_translation_ua: example.example_translation_ua,
          example_highlights_nb: example.example_highlights_nb, example_highlights_uk: example.example_highlights_uk } : {}) } });
      // C-1216-01: the card has ONE explanation with nothing to choose, the old row names a sense of the earlier shape of the
      // same explanation («fra forstanden» + «tullete, forstyrret» -> one): the main old pair is judged by the review, not
      // refused by code for the old address or for the second variant
      if (c.kind === 'expression' && source && singleAddressedExplanation(source)) {
        const x = eligible[eligible.length - 1];
        x.answer = normalizeSenseAnswer(c.selectedContext, translationFields, x.answer);
      }
    } catch (e) { throwIfSourceDeferred();
      c.reviewDeferred = true;
      errors.push(deferredItemError(c, deferredDecision('error', `G7 preparation failed: ${safeStringify(e)}`)));
    }
  }
  if (examplesToReview.length) {
    try {
      const diagnostics = new Map<number, Record<string, unknown>>();
      const results = await reviewAll(examplesToReview.map(({ candidate, old }, ref) => {
        const { stored, ...pair } = old;
        return { ref, lemma: candidate.lemma, pos: candidate.pos, context: candidate.selectedContext!,
          missing: ['example'], answer: { lemma: candidate.lemma, kept_example: true, ...pair } };
      }), undefined, (ref, evidence) => { diagnostics.set(ref, evidence); });
      for (const [ref, { candidate, old }] of examplesToReview.entries()) {
        await recordOldExampleReview(supabase, old, candidate, results.get(ref), errors, diagnostics.get(ref) ?? null);
      }
    } catch (error) { throwIfSourceDeferred();
      // C-1215-02: these cards wait for the next attempt (was: an error without a card, then a new generation)
      for (const { candidate } of examplesToReview) deferExampleItem(candidate, errors, `OLD_EXAMPLE_REVIEW_FAILED: ${safeStringify(error).slice(0, 300)}`);
    }
  }
  if (!eligible.length) return;
  // C-1207-08: the re-check of an old AI translation of an expression continues across calls: the same proposal (the
  // old pairs) reviewed again, a kept accepted verdict reused, a proposal held by another call left alone
  const g7Kept = new Map<number, KeptReview>();
  const g7Out = new Set<number>();
  // C-1207-10: a semantic refusal of exactly this old proposal and basis, kept earlier in this job - the old translation
  // is not reviewed again (the next step is the generation, with the refusal code for the retire rules)
  const g7Remembered = new Map<number, { code: string; evidence: unknown }>();
  // C-1207-11: the old translation was confirmed against a meaning basis (definitions / senses in its evidence) and today's
  // context has none: the review would judge it without a basis and the generation would be refused for the same reason
  // («fare feil»: «no meaning source was offered»). No verdict is asked, nothing is regenerated or retired; the item is
  // an explicit problem (AI_BASIS_LOST) with the old content intact, and the next analysis reads the sources again.
  // C-1207-12 / C-1207-13: the continuity of the basis of the old selected sense is PROVEN (verified NAOB article identity,
  // or content: the same native node / article / entry and the same explanation) - otherwise AI_BASIS_LOST. The NAOB
  // identities come from the database (d10_naob_basis_identity_v1); a failed read is a deferral, never a loss (D73).
  const oldRowsOf = (x: typeof eligible[number]) => [...x.old.uk, ...x.old.en].map((r: any) =>
    ({ evidence: r.enrichment_evidence ?? {}, updated_at: r.updated_at ?? null, translation_rank: r.translation_rank ?? null }));   // C-1207-14: each kept pair
  const factItems = new Map<string, { k: string; slug: string; at?: string; sha?: string }>();   // C-1207-21: sha of the reviewed snapshot
  for (const x of eligible) if (x.p.candidate.kind === 'expression') {
    for (const it of basisFactRequests(oldRowsOf(x), x.p.candidate.selectedContext)) factItems.set(it.k, it);
  }
  let basisFacts: NaobBasisFacts = {};
  let factsFailed: string | null = null;
  if (factItems.size) {
    try {
      const { data, error } = await supabase.rpc('d10_naob_basis_identity_v1', { p_items: [...factItems.values()] });
      if (error) factsFailed = error.message; else basisFacts = withSnapshotIdentities((data ?? {}) as NaobBasisFacts);
    } catch (e) { throwIfSourceDeferred(); factsFailed = String(e); }
  }
  for (const [ref, x] of eligible.entries()) {
    const c = x.p.candidate;
    if (c.kind === 'lexeme') {   // C-1217-07
      const moved = wordSenseMoved(c.selectedContext, oldRowsOf(x)[0]?.evidence);
      if (moved) g7Remembered.set(ref, { code: 'AI_SENSE_REF_UNKNOWN', evidence: { status: 'rejected', stage: 'code', reason: moved } });
    }
    if (c.kind !== 'expression' || g7Out.has(ref)) continue;
    const rows = oldRowsOf(x);
    if (factsFailed && basisFactRequests(rows, c.selectedContext).length) {
      g7Out.add(ref);
      errors.push({ kind: c.kind, id: c.id, lemma: c.lemma, error: 'AI_BASIS_IDENTITY_READ_FAILED: the NAOB article identity is ' +
        `temporarily unavailable (${factsFailed.slice(0, 160)}); nothing is decided about the old translation` });
      continue;
    }
    c.basisFacts = basisFacts;
    const continuity = basisContinuityOf(c, rows, basisFacts);
    if (continuity && !continuity.lost) {
      // C-1217-07: refused by code, without a paid review; then as any refused old translation: a new one is made, the old one
      // stays and is marked (D108) when the new one is refused too
      const unproven = senseNotProven(c.selectedContext, rows[0]?.evidence, continuity, (x.answer.sense_refs as string[] | undefined)?.[0]);
      if (unproven) g7Remembered.set(ref, { code: 'AI_SENSE_REF_UNKNOWN', evidence: { status: 'rejected', stage: 'code', reason: unproven } });
      else c.basisContinuity = continuity;
      continue;
    }
    if (!continuity) continue;
    g7Out.add(ref);
    errors.push({ kind: c.kind, id: c.id, lemma: c.lemma, error: basisLossText(continuity.reason, continuity.evidence),
      basis: continuity.evidence });
  }
  for (const [ref, x] of eligible.entries()) {
    const c = x.p.candidate;
    if (g7Out.has(ref) || g7Remembered.has(ref) || !continuationEnabled(c, ctx.dryRun)) continue;   // C-1215-02: words too
    try {
      // the refusal may have been kept after the translation-only second review (C-1117-36: the old example failed)
      const translationOnly = { ...x.answer };
      for (const k of ['kept_example', 'example_nb', 'example_translation_ua', 'example_highlights_nb', 'example_highlights_uk']) delete (translationOnly as any)[k];
      let remembered = await rememberedRefusal(ctx.store, c, x.reviewed, x.answer);
      // C-1212-03: the example refusal can coexist with a later refusal of the translation alone.
      if (x.reviewed.includes('example') && (!remembered || EXAMPLE_ONLY_REASONS.has(remembered.code))) {
        const fields = x.reviewed.filter(f => f !== 'example');
        remembered = await rememberedRefusal(ctx.store, c, fields, translationOnly) ?? remembered;
      }
      if (remembered) { g7Remembered.set(ref, remembered); continue; }
    } catch (e) {
      throwIfSourceDeferred();
      g7Out.add(ref);
      errors.push(deferredItemError(c, deferredDecision('error', 'G7 refusal lookup failed')));
      continue;
    }
    try {
      const r = await resumeContinuation(ctx.store, ctx.claimToken, c, 'g7', x.reviewed, x.answer);
      if (r.skip) { g7Out.add(ref); errors.push(deferredItemError(c, r.skip)); }
      else if (r.kept) g7Kept.set(ref, r.kept);
    } catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: G7 continuation lookup failed', c.id, String(e)); }
  }
  // C-1217-14: the review of every old translation is reserved before it is paid for; every verdict is saved at once
  const reserveG7 = async (refs: number[]) => {
    const r = await reserveReviews(ctx.store, ctx.claimToken, refs.filter((ref) => !g7Out.has(ref) && !g7Remembered.has(ref) &&
      continuationEnabled(eligible[ref].p.candidate, ctx.dryRun)).map((ref) => ({ ref, candidate: eligible[ref].p.candidate, path: 'g7' as const,
      missing: eligible[ref].reviewed, proposal: eligible[ref].answer })), g7Kept);
    for (const [ref, d] of r.out) { g7Out.add(ref); errors.push(deferredItemError(eligible[ref].p.candidate, d)); }
    for (const [ref, x] of r.refused) g7Remembered.set(ref, x);
  };
  const saverG7 = verdictSaver(ctx.store, ctx.claimToken, g7Kept, (code) => EXAMPLE_ONLY_REASONS.has(code));
  await reserveG7([...eligible.keys()]);
  let decisions = new Map<number, string | null>();
  try {
    decisions = await reviewAll(eligible.flatMap((x, ref) => g7Out.has(ref) || g7Remembered.has(ref) ||
        g7Kept.get(ref)?.row.status === 'reviewed' ? [] :
        [{ ref, lemma: x.p.candidate.lemma, pos: x.p.candidate.pos,
        context: x.p.candidate.selectedContext!, missing: x.reviewed, answer: x.answer }]),
      (ref, evidence) => { eligible[ref].p.candidate.qualityReview = evidence; },
      (ref, evidence) => { eligible[ref].p.candidate.qualityDiagnostic = evidence; }, WORD_REVIEWER,
      { deadlineAt: ctx.deadlineAt, onVerdict: saverG7.onVerdict, interim: interimOf(g7Kept) }).finally(saverG7.done);
    for (const [ref, k] of g7Kept) if (k.row.status === 'reviewed') {
      decisions.set(ref, null);
      eligible[ref].p.candidate.qualityReview = k.row.review_evidence;
    }
    protocolErrorWaits(decisions, (ref) => eligible[ref].p.candidate.qualityDiagnostic);
    for (const [ref, r] of g7Remembered) {
      decisions.set(ref, r.code);
      eligible[ref].p.candidate.qualityDiagnostic = r.evidence as any;
    }
    for (const [ref, x] of eligible.entries()) {
      if (x.p.candidate.kind === 'lexeme' && x.oldExample && !('fromSecond' in x.old && x.old.fromSecond)) {
        await recordOldExampleReview(supabase, x.oldExample, x.p.candidate, decisions.get(ref), errors);
      }
    }
    refusePromotionOverConflict(eligible, decisions);   // C-1216-02
    // C-1117-36: the old example failed but the translation may still be good -> the translation alone is reviewed
    // again (as before C-1117-36); the example is then made new
    const again = eligible.map((x, ref) => ({ x, ref })).filter(({ x, ref }) => x.reviewed.includes('example') &&
      EXAMPLE_ONLY_REASONS.has(String(decisions.get(ref) ?? '')));
    if (again.length) {
      for (const { x, ref } of again) {
        const c = x.p.candidate;
        // C-1207-20: the refusal of exactly this old example is kept first (a remembered one is already kept: never
        // opened again - opening would replace the live translation-only continuation)
        if (continuationEnabled(c, ctx.dryRun) && !g7Remembered.has(ref)) {
          try {
            if (!(await rememberExampleRefusal(ctx.store, ctx.claimToken, c, x.reviewed, x.answer, String(decisions.get(ref)),
                c.qualityDiagnostic ?? null, g7Kept.get(ref)))) console.warn('ai-enrichment-worker: G7 example refusal held by another call', c.id);
            // C-1215-02: the next call of the job may ask for the example alone - the same sentences stay refused there
            await rememberOldExampleRefusal(ctx.store, ctx.claimToken, c, exampleVerdictOf(x.answer.translation_ua, x.answer),
              String(decisions.get(ref)), c.qualityDiagnostic ?? null);
          } catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: G7 example refusal not kept', c.id, String(e)); }
        }
        g7Kept.delete(ref);   // a with-example row is never the row of the translation-only review
        // the remembered code was about the example; the translation now gets its own decision (and its continuation)
        g7Remembered.delete(ref);
        x.reviewed = x.reviewed.filter(f => f !== 'example');
        for (const k of ['kept_example', 'example_nb', 'example_translation_ua', 'example_highlights_nb', 'example_highlights_uk']) delete (x.answer as any)[k];
        c.qualityReview = undefined; c.qualityDiagnostic = undefined;
      }
      // C-1207-20: the translation-only review continues its own continuation - exactly its proposal and fields; a kept
      // accepted verdict is reused, a proposal held by another call is left alone
      const toReview: typeof again = [];
      for (const it of again) {
        const c = it.x.p.candidate;
        if (continuationEnabled(c, ctx.dryRun)) {
          try {
            const r = await resumeContinuation(ctx.store, ctx.claimToken, c, 'g7', it.x.reviewed, it.x.answer);
            if (r.skip) { g7Out.add(it.ref); errors.push(deferredItemError(c, r.skip)); continue; }
            if (r.kept) {
              g7Kept.set(it.ref, r.kept);
              if (r.kept.row.status === 'reviewed') { decisions.set(it.ref, null); c.qualityReview = r.kept.row.review_evidence as any; continue; }
            }
          } catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: G7 translation-only continuation lookup failed', c.id, String(e)); }
        }
        toReview.push(it);
      }
      await reserveG7(toReview.map(({ ref }) => ref));   // C-1217-14: the translation alone is a check of its own
      for (let i = toReview.length - 1; i >= 0; i--) {
        const { x, ref } = toReview[i], refusal = g7Remembered.get(ref), k = g7Kept.get(ref);
        if (refusal) { decisions.set(ref, refusal.code); x.p.candidate.qualityDiagnostic = refusal.evidence as any; }
        else if (k?.row.status === 'reviewed') { decisions.set(ref, null); x.p.candidate.qualityReview = k.row.review_evidence as any; }
        else if (!g7Out.has(ref)) continue;
        toReview.splice(i, 1);
      }
      if (toReview.length) {
        const second = await reviewAll(toReview.map(({ x }, i) => ({ ref: i, lemma: x.p.candidate.lemma, pos: x.p.candidate.pos,
            context: x.p.candidate.selectedContext!, missing: x.reviewed, answer: x.answer })),
          (i, evidence) => { toReview[i].x.p.candidate.qualityReview = evidence; },
          (i, evidence) => { toReview[i].x.p.candidate.qualityDiagnostic = evidence; }, WORD_REVIEWER, { deadlineAt: ctx.deadlineAt,
            onVerdict: (i, d, e, provisional) => saverG7.onVerdict(toReview[i].ref, d, e, provisional),
            interim: new Map(toReview.flatMap(({ ref }, i) => g7Kept.get(ref)?.interim ? [[i, g7Kept.get(ref)!.interim!] as const] : [])) }).finally(saverG7.done);
        protocolErrorWaits(second);
        toReview.forEach(({ ref }, i) => decisions.set(ref, second.has(i) ? second.get(i)! : 'AI_POS_SENSE_REVIEW_MISSING'));
        refusePromotionOverConflict(eligible, decisions);   // C-1216-02
      }
    }
  } catch (e) { throwIfSourceDeferred();
    // C-1212-01: a failed review is not a semantic refusal. Only this review's
    // items wait; unrelated pending items continue through the caller normally.
    for (const [ref, x] of eligible.entries()) {
      const c = x.p.candidate;
      c.reviewDeferred = true;
      c.qualityReview = undefined; c.qualityDiagnostic = undefined;
      const kept = g7Kept.get(ref);
      // C-1217-14: a verdict that arrived before the failure is saved - this card only waits, nothing is paid again
      if (!g7Out.has(ref)) errors.push(deferredItemError(c, kept?.verdict || kept?.row.status === 'reviewed'
        ? deferredDecision('budget', 'the verdict is kept, another review of the group failed') : failureDeferral(e, `G7 review failed: ${safeStringify(e)}`)));
      if (kept) {
        try { await ctx.store.release(kept.row.id, ctx.claimToken, false); }
        catch (releaseError) { console.warn('G7 claim release failed', c.id, String(releaseError)); }
      }
    }
    return;
  }
  // C-1207-08: keep / close the continuation; a deferred card leaves this call (no regeneration, nothing written)
  const g7Settled = await settleContinuations(ctx.store, ctx.claimToken, eligible.flatMap((x, ref) =>
    g7Out.has(ref) || g7Remembered.has(ref) || !continuationEnabled(x.p.candidate, ctx.dryRun) ? [] :
      [{ ref, candidate: x.p.candidate, path: 'g7' as const, missing: x.reviewed, proposal: x.answer,
        risky: true,   // C-1215-02: every verdict about an old translation is kept (it was: expressions of a risky group)
        decision: decisions.get(ref), kept: g7Kept.get(ref), refusalEvidence: x.p.candidate.qualityDiagnostic }]), errors);
  for (const ref of g7Settled.out) g7Out.add(ref);
  for (let ref = 0; ref < eligible.length; ref++) {
    const d = decisions.get(ref);
    if (!g7Out.has(ref) && reviewDeferral(d)) { g7Out.add(ref); errors.push(deferredItemError(eligible[ref].p.candidate, d!)); }
  }
  const finishG7 = async (ref: number, written: boolean) => {
    const k = g7Settled.accepted.get(ref);
    if (!k) return;
    g7Settled.accepted.delete(ref);
    try {
      if (written) await ctx.store.close(k.row.id, ctx.claimToken, 'closed', 'written (G7 kept)');
      else await ctx.store.release(k.row.id, ctx.claimToken, false);
    } catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: G7 continuation close failed', eligible[ref].p.candidate.id, String(e)); }
  };
  // C-1211-01 (sette på glid 10.12: the kept verdict was not written and the same call generated and published other
  // translations in its place): a failed publication of a kept G7 verdict ends the item in this call - never a new
  // generation here. A technical failure is a deferral (retried) and the verdict is given back with our token for the
  // next call; any other failure is the item's own error (the verdict is given back with our token as well). A basis
  // change is not handled here: the confirmation and the guarded publication close the verdict (superseded) above.
  const keepFailed = async (ref: number, c: EntityCandidate, failure: unknown, text: string) => {
    errors.push(technicalWriteFailure(failure)
      ? deferredItemError(c, deferredDecision('error', 'the publication of the kept verdict failed for a technical reason - ' +
        `nothing written, the verdict is reused in the next call: ${text.slice(0, 300)}`))
      : { id: c.id, lemma: c.lemma, error: `G7_KEEP_WRITE_FAILED: ${text}` });
    await finishG7(ref, false);
    g7Out.add(ref); c.reviewDeferred = true; c.qualityReview = undefined; c.qualityDiagnostic = undefined;
  };
  for (let ref = 0; ref < eligible.length; ref++) {
    const { p, old, answer, reviewed } = eligible[ref];
    const c = p.candidate;
    if (g7Out.has(ref)) {
      c.reviewDeferred = true;
      c.qualityReview = undefined;
      c.qualityDiagnostic = undefined;
      continue;
    }
    if (decisions.get(ref) === null) {
      try {
        // C-1123-26 (683: «drive med», «gi inn», «gi på seg», «gi sitt ord», «gi til ekte», «å vaske seg» kept pending
        // with no repair trace): the kept old example re-reviewed with a pending highlight now gets the same repair
        // as a new example (literal tidy, then model repair, each reviewed); failed -> pending with its trace.
        let keptAnswer: any = answer;
        if (reviewed.includes('example') && (c.qualityReview as any)?.highlight_review?.status === 'pending') {
          const repairFailures = new Map<number, Record<string, unknown>>();
          const own = g7Settled.accepted.get(ref);
          const { repaired, later } = await repairKeptHighlights([{ ref: 0, lemma: c.lemma, pos: c.pos, context: c.selectedContext!,
            missing: reviewed, answer }], () => own, ctx, repairFailures, () => c.qualityReview);
          if (later.size) {   // C-1217-14: the verdict waits for the next call
            errors.push(deferredItemError(c, repairLater())); await finishG7(ref, false);
            g7Out.add(ref); c.reviewDeferred = true; c.qualityReview = undefined; c.qualityDiagnostic = undefined; continue;
          }
          const fixed = repaired.get(0);
          if (fixed) { keptAnswer = fixed.answer; c.qualityReview = fixed.review; }
          else c.qualityReview = withRepairTrace(c.qualityReview, repairFailures.get(0));
        }
        // C-1207-13: how the continuity of the basis was proven (it admitted the old translation to this review; the
        // review, not the continuity, confirms the translation)
        if (c.basisContinuity) c.qualityReview = { ...(c.qualityReview as any ?? {}), basis_continuity: { mode: c.basisContinuity.mode,
          ...c.basisContinuity.evidence } } as any;
        // the same values with today's review (binding to the current context)
        const keptG7 = g7Settled.accepted.get(ref);
        const blockedG7 = keptG7 ? await confirmBeforePublish(ctx.store, ctx.claimToken, keptG7,
          () => basisStillReviewed(supabase, c)) : null;   // C-1207-18
        if (blockedG7) {
          g7Settled.accepted.delete(ref); errors.push(publishBlockedError(c, blockedG7)); g7Out.add(ref); c.reviewDeferred = true;
          c.qualityReview = undefined; c.qualityDiagnostic = undefined; continue;
        }
        // C-1207-19: published from its continuation (owned and closed in the publication's transaction)
        c.publishContinuation = keptG7
          ? { id: keptG7.row.id, token: ctx.claimToken, context_sha: keptG7.ident.contextSha, note: 'written (G7 kept)' } : null;
        c.g7KeepingNow = true;
        // C-1117-36: with the old example when it was reviewed and approved together with the translation
        const entry = await writeAiResult(supabase, c, reviewed, p.needsReview,
          p.existingEnglishTranslation, keptAnswer as any).finally(() => { c.g7KeepingNow = false; c.publishContinuation = null; });
        if (entry.write_errors) {   // C-1211-01: nothing was published (a word's card unchanged) - the item leaves this call
          const text = (entry.write_errors as string[]).join('; ');
          await keepFailed(ref, c, new Error(text), text);
          continue;
        }
        processed.push({ ...entry, kept_existing_translation: true, ...(reviewed.includes('example') ? { kept_existing_example: true } : {}) });
        await finishG7(ref, true);   // C-1207-08
        p.missing = p.missing.filter((f) => !reviewed.includes(f));
        // C-1207-19 stage B: the review mark of a word is cleared by the publication itself (same transaction)
        if (p.missing.includes('example')) {
          // the new example must show the sense of the kept translation
          // C-1216-02: ... and of the published Ukrainian only, when the dictionary English is of another sense
          const keptEn = englishForExample(answer.translation_en, c.qualityReview);
          c.selectedContext = withKeptSense(withoutConflictingEnglish(c.selectedContext!, c.qualityReview), answer.translation_ua as string[], keptEn);
          c.keptTranslation = { uk: answer.translation_ua as string[], en: keptEn,
            senseRefs: ((answer.sense_refs ?? []) as unknown[]).map(String) };
        }
      } catch (e) { throwIfSourceDeferred();
        const guard = guardFailureOf(e);   // C-1207-19: the publication refused - the item leaves this call (retried)
        if (guard) {
          errors.push(guardDeferredError(c, guard));
          await afterGuardFailure(ctx.store, ctx.claimToken, g7Settled.accepted.get(ref), guard);
          g7Settled.accepted.delete(ref); g7Out.add(ref); c.reviewDeferred = true;
          c.qualityReview = undefined; c.qualityDiagnostic = undefined;
          continue;
        }
        await keepFailed(ref, c, e, safeStringify(e));   // C-1207-08 / C-1211-01: no new generation in this call
        continue;
      }
    } else if ('fromSecond' in old && old.fromSecond) {
      // Rejecting a promotion says nothing about retiring either stored meaning.
      c.reviewDeferred = true;
      c.g7Outcome = 'second_promotion_refused';
      errors.push({ id: c.id, lemma: c.lemma, error: 'G7_SECOND_PROMOTION_REFUSED: ' +
        String(decisions.get(ref) ?? 'missing review').slice(0, 160) });
    } else {
      c.g7Outcome = `regenerated:review_rejected:${String(decisions.get(ref) ?? 'rejected').slice(0, 80)}`;
      c.g7Old = { ...g7OldOf(old, '', ''),
        // C-1216-22: the rule in words of a code check, then the reviewer's reason
        reason: String((c.qualityDiagnostic as any)?.detail ?? (c.qualityDiagnostic as any)?.reason ?? decisions.get(ref) ?? 'rejected').slice(0, 500),
        // C-1216-07: right in meaning, only too long - it stays until a better translation is accepted
        retoldOnly: (c.qualityDiagnostic as any)?.translation_quality?.retold_only === true ||
          (c.qualityDiagnostic as any)?.checks?.translation_quality?.retold_only === true,
        // C-1201-07: the verdict code - only a real review verdict (not a missing review) may later retire the old content
        code: String(decisions.get(ref) ?? '') };
    }
    c.qualityReview = undefined;
    c.qualityDiagnostic = undefined;
  }
}

// C-1217-08: an unreadable answer about an OLD translation is a technical failure: the item waits for its next attempt and the old
// translation keeps its status. It went to a new generation, which could replace a confirmed translation because of no verdict.
function protocolErrorWaits(decisions: Map<number, string | null>, seen?: (ref: number) => unknown): void {
  for (const [ref, d] of decisions) if (String(d ?? '').startsWith(AI_REVIEW_PROTOCOL_ERROR)) {
    decisions.set(ref, deferredDecision('error', 'the answer of the reviewer holds no verdict about the old translation' +
      // C-1218-05: what was unreadable - three cards of one job stopped here with no way to tell why
      ((r) => typeof r === 'string' && r ? ` (${r.slice(0, 160)})` : '')((seen?.(ref) as any)?.reason)));
  }
}

// what a refused old translation leaves for the next generation, the retirement and the mark
const g7OldOf = (old: { uk: any[]; en: any[] }, reason: string, code: string) => ({ rows: [...old.uk, ...old.en].map((r: any) => ({ id: String(r.id),
  language_code: r.language_code, evidence: r.enrichment_evidence ?? {}, translation: typeof r.translation === 'string' ? r.translation : undefined,
  updated_at: r.updated_at ?? null, translation_rank: r.translation_rank ?? null })), reason, code });

// C-1216-02 (R-EN): the promotion of a second sense to the main one needs a confirmed pair (d10_m301_pair checks it at the
// publication); a Ukrainian accepted next to an English of another sense is not enough - both stored senses stay as they are.
function refusePromotionOverConflict(eligible: Array<{ p: { candidate: EntityCandidate }; old: object }>, decisions: Map<number, string | null>) {
  for (const [ref, x] of eligible.entries()) {
    const c = x.p.candidate;
    if (decisions.get(ref) !== null || !('fromSecond' in x.old && x.old.fromSecond) || !conflictOfReview(c.qualityReview)) continue;
    decisions.set(ref, 'AI_EXISTING_LANGUAGE_SENSE_MISMATCH');
    c.qualityDiagnostic = { ...(c.qualityReview as any), status: 'rejected' }; c.qualityReview = undefined;
  }
}

function withKeptSense(context: string, uk: string[], en: string[]): string {
  let parsed: any;
  try { parsed = JSON.parse(context); } catch { throwIfSourceDeferred(); return context; }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return context;
  // C-1123-35: the learner sees the card's translation next to the example (the text: _shared/card-wording.ts)
  const constraint = cardKeepsRule(uk[0] ?? '', en[0] ?? '');
  // C-1116-11: the kept sense is the sense of THIS lemma in THIS part of speech, not of a related word
  const posConstraint = parsed.lemma && parsed.pos
    ? `The Norwegian example must use «${parsed.lemma}» itself as ${parsed.pos}; a related word of another part of speech (for example a verb form for an adverb) is not allowed.`
    : null;
  parsed.translation_constraints = [...(Array.isArray(parsed.translation_constraints) ? parsed.translation_constraints : []), constraint,
    ...(posConstraint ? [posConstraint] : [])];
  return JSON.stringify(parsed);
}

// C-1123-35 (agreed 25.11.2026): the example follows the card's translation. G7 above anchors a NEW example to a
// kept OLD AI translation; a card whose translation is not rewritten (a dictionary translation, or one already
// confirmed) got its example without that translation: generation and review saw only the article and could take
// another sense of it (bry: card «турбувати», example «Bry hjernen…» = «Напружуй мозок…»). Now, when only the
// example is requested: (1) the card's current translation is read and given to the generation and the review
// (withKeptSense + keptTranslation); (2) in the audit the card's old AI example is reviewed together with that
// translation first (cheaper than a generation) and kept when approved; otherwise a new example is made for that
// translation. A dictionary translation is never replaced because of an example.
// C-1201-01: use the displayed main translation of the other language, not an arbitrary Lexin row.
// Applies to both the batch pipeline and the single-card endpoint; no source rows are overwritten.
// C-1216-05: a Ukrainian is asked for and the English comes from Lexin: the entries of that English are matched to the selected
// sense and the decision is kept for the card BEFORE anything reads the translation the card shows (one rule for the card, the
// review and the example). A kept decision about the same explanations is used again. A failed call is no verdict: the item waits.
async function bindLexinEnglish(supabase: ReturnType<typeof createEnrichmentClient>,
  items: Array<{ candidate: EntityCandidate; missing: string[] }>, errors: Record<string, unknown>[]): Promise<void> {
  const open: Array<{ c: EntityCandidate; key: string; q: BindingQuestion; known: Map<string, EntryVerdict> }> = [];
  const defer = (c: EntityCandidate, e: unknown) => { c.reviewDeferred = true;
    errors.push(deferredItemError(c, failureDeferral(e, `the Lexin entries could not be matched: ${safeStringify(e).slice(0, 200)}`))); };
  const keep = async (c: EntityCandidate, key: string, q: BindingQuestion, verdicts: Map<string, EntryVerdict>) => {
    const b = bindingOf(key, q.sense, verdicts);
    const { error } = await supabase.rpc('d10_lexin_english_binding_put_v1', { p_entity_id: c.id, p_is_expression: c.kind === 'expression',
      p_binding: { ...b, job_id: c.jobId ?? null } });
    if (error) throw new Error(`LEXIN_BINDING_WRITE_FAILED: ${error.message}`);
    c.lexinEnglish = { accepted: b.accepted };
  };
  for (const [ref, p] of items.entries()) {
    const c = p.candidate;
    if (c.diagnoseOnly || !c.selectedContext || !p.missing.includes('translation_ua') || p.missing.includes('translation_en')) continue;
    try {
      const { data, error } = await supabase.from('entity_translations').select('language_code, translation, source, source_entry_id, translation_type, expression_id, enrichment_evidence')
        .or(buildEntityOrFilter(c)).in('translation_type', ['primary', 'expression_primary']);
      if (error) throw new Error(`LEXIN_BINDING_READ_FAILED: ${error.message}`);
      const rows = (data ?? []) as any[];
      const english = rows.filter((r) => r.language_code === 'en' && String(r.source).toLowerCase() === 'lexin');
      const entries = lexinEntriesOf(english, c.verificationEvidence);
      const sense = selectedSense(c.selectedContext);
      if (!entries.length || !sense || english.length !== rows.filter((r) => r.language_code === 'en' && String(r.source).toLowerCase() !== AI_SOURCE).length) continue;
      const key = await bindingKey(sense, entries);
      const { data: kept, error: keptError } = await supabase.rpc('d10_lexin_english_binding_get_v1', { p_entity_id: c.id });
      if (keptError) throw new Error(`LEXIN_BINDING_READ_FAILED: ${keptError.message}`);
      const known = verdictsByCode(sense, entries, rows.filter((r) => r.language_code === 'uk').map((r) => r.enrichment_evidence?.review));
      const refusedNow = [...known].some(([id, v]) => v.by === 'pair_review' && (kept as any)?.verdicts?.[id]?.verdict === 'same');
      if ((kept as any)?.basis_key === key && !refusedNow) { c.lexinEnglish = { accepted: ((kept as any).accepted ?? []).map(String) }; continue; }
      const q = { ref, lemma: c.lemma, pos: c.pos, sense, entries: entries.filter((e) => !known.has(e.entry_id)) };
      if (q.entries.length) open.push({ c, key, q, known }); else await keep(c, key, q, known);
    } catch (e) { throwIfSourceDeferred(); defer(c, e); }
  }
  if (!open.length) return;
  let found: Map<number, Map<string, EntryVerdict>>;
  try { found = await compareEntries(open.map((x) => x.q)); }
  catch (e) { throwIfSourceDeferred(); for (const x of open) defer(x.c, e); return; }
  for (const x of open) {
    try { await keep(x.c, x.key, x.q, new Map([...x.known, ...found.get(x.q.ref)!])); } catch (e) { throwIfSourceDeferred(); defer(x.c, e); }
  }
}
// the English the generator gets as a hint: the one of a proven entry, never the first Lexin row
function englishHintOf(c: EntityCandidate, raw: string | null): string | null {
  if (!c.lexinEnglish || !c.selectedContext) return raw;
  try { return JSON.parse(c.selectedContext).kept_english_translation ?? null; } catch { return null; }
}

async function attachRetainedLanguage(supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate, missing: string[]): Promise<void> {
  if (!candidate.selectedContext) return;
  const uk = missing.includes('translation_ua'), en = missing.includes('translation_en');
  if (uk === en) return;
  // C-1207-19 stage B: read with the basis of the card
  const data = candidate.kind === 'lexeme'
    ? (await cardReader(supabase, candidate)('card_translation_basis', { lexeme_id: candidate.id }, 'RETAINED_LANGUAGE_READ_FAILED')).rows
    : await currentTranslationBasis(supabase, candidate);
  const retained = (data ?? []).find((row: any) => row.language_code === (uk ? 'en' : 'uk'));
  if (!retained?.value?.trim()) {
    // C-1216-05: the card has Lexin English, none of it of this sense: still one Ukrainian translation, with no partner
    if (uk && candidate.lexinEnglish) candidate.selectedContext = JSON.stringify({ ...JSON.parse(candidate.selectedContext), one_translation_only: true });
    return;
  }
  const context = JSON.parse(candidate.selectedContext);
  context[uk ? 'kept_english_translation' : 'kept_ukrainian_translation'] = retained.value.trim();
  context.retained_language_basis = { language: retained.language_code, source: retained.source,
    entry_id: retained.entry_id, sense_ref: retained.sense_ref };
  context.translation_constraints = [...(context.translation_constraints ?? []),
    uk && retained.source === 'lexin' ? RETAINED_ENGLISH_CONSTRAINT : RETAINED_PAIR_CONSTRAINT];   // C-1216-03
  candidate.selectedContext = JSON.stringify(context);
}

async function currentCardTranslation(supabase: ReturnType<typeof createEnrichmentClient>, c: EntityCandidate):
  Promise<{ uk: string; en: string | null; senseRef: string | null } | null> {
  // Example anchoring still requires Ukrainian. A retained partner may be English alone.
  const rows = await currentTranslationBasis(supabase, c);
  const t = cardTranslationFromBasis(rows);
  // C-1216-02: the review of the shown Ukrainian recorded that this English is of another sense - the example follows the
  // Ukrainian alone (was: «прямувати» / «summons», no example can show both)
  const uk = rows.find((r: any) => r?.language_code === 'uk'), en = rows.find((r: any) => r?.language_code === 'en');
  if (!t?.en || uk?.source !== 'ai_fallback' || !uk.translation_id || en?.source === 'ai_fallback') return t;
  const { data, error } = await supabase.from('entity_translations').select('id, enrichment_evidence').eq('id', uk.translation_id).limit(1);
  if (error) throw new Error(`CARD_TRANSLATION_READ_FAILED: ${error.message}`);
  return conflictOfReview((data as any)?.[0]?.enrichment_evidence?.review, t.en) ? { ...t, en: null } : t;
}

async function currentTranslationBasis(supabase: ReturnType<typeof createEnrichmentClient>, c: EntityCandidate): Promise<any[]> {
  // C-1123-48: the translation the card SHOWS, from the same rule as the shown example (d10_card_translation_basis_v1:
  // main sense, Lexin homographs, then source / length / rank). The local pick below only for an expression that has
  // no card yet (no lexeme to ask for).
  let cardId: string | null = c.kind === 'expression' ? null : c.id;
  if (c.kind === 'expression') {
    const { data: x, error: xError } = await supabase.from('expression_catalog').select('lexeme_id').eq('id', c.id).maybeSingle();
    if (xError) throw new Error(`CARD_TRANSLATION_READ_FAILED: ${xError.message}`);
    cardId = (x as any)?.lexeme_id ?? null;
  }
  if (cardId) {
    // C-1207-19 stage B: read with the basis of the card (the example must illustrate exactly this translation)
    const basis = (await cardReader(supabase, c)('card_translation_basis', { lexeme_id: cardId }, 'CARD_TRANSLATION_BASIS_FAILED')).rows;
    return basis ?? [];
  }
  const column = c.kind === 'expression' ? 'expression_id' : 'lexeme_id';
  let query = supabase.from('entity_translations')
    .select('language_code, translation, canonical_translation, source, source_entry_id, translation_rank, translation_type, enrichment_evidence')
    .eq(column, c.id).in('language_code', ['uk', 'en']);
  if (c.kind !== 'expression') query = query.is('expression_id', null);
  const { data, error } = await query;
  if (error) throw new Error(`CARD_TRANSLATION_READ_FAILED: ${error.message}`);
  return fallbackTranslationBasis(data ?? []);
}

// C-1217-14: a new expression example is judged alone when its translation was refused
const exampleAlone = (p: { candidate: EntityCandidate; missing: string[] }) => p.candidate.kind === 'expression' && p.missing.includes('example') &&
  p.missing.some((f) => f === 'translation_ua' || f === 'translation_en');
type VerdictContext = { store: ContinuationStore; claimToken: string; deadlineAt: number; dryRun: boolean };
// C-1212-04: final example checks before the generation queue.
export async function prepareExampleQueue(
  supabase: ReturnType<typeof createEnrichmentClient>,
  pending: Array<{ candidate: EntityCandidate; missing: string[]; needsReview: string[]; existingEnglishTranslation: string | null }>,
  processed: Record<string, unknown>[],
  errors: Record<string, unknown>[],
  ctx?: VerdictContext,   // C-1215-02: the verdict memory of the job
): Promise<void> {
  // C-1123-35: an example-only card - the example follows the card's own translation
  await anchorExampleToCardTranslation(supabase, pending, processed, errors, ctx);
  for (let i = pending.length - 1; i >= 0; i--) if (pending[i].candidate.reviewDeferred) pending.splice(i, 1);
  // C-1127: a translated dictionary example of unknown sense is checked against the card's translation (no generation)
  // C-1217-14: one handler at a time judges the dictionary examples of a card; the verdict is stored on the example itself
  const held: Lease[] = [], store = leaseStore((name, args) => supabase.rpc(name, args));
  if (ctx) await Promise.all(pending.map(async ({ candidate: c, missing }) => {
    if (!continuationEnabled(c, ctx.dryRun) || !c.exampleCandidates?.length || !missing.includes('example') || missing.includes('translation_ua')) return;
    try {
      const got = await store.acquire('work', `example_candidates:${c.jobId}:${c.kind}:${c.id}`, WORK_LEASE_TTL_S);
      if (got.lease) { held.push(got.lease); return; }
      c.reviewDeferred = true;
      errors.push(deferredItemError(c, deferredDecision('claimed', `another call is judging the examples of this card; retry_after_s=${got.retryAfterS}`)));
    } catch (e) { throwIfSourceDeferred(); c.reviewDeferred = true;
      errors.push(deferredItemError(c, deferredDecision('budget', `the card could not be reserved, nothing was started: ${safeStringify(e).slice(0, 200)}`)));
    }
  }));
  for (let i = pending.length - 1; i >= 0; i--) if (pending[i].candidate.reviewDeferred) pending.splice(i, 1);
  try { await checkExampleCandidates(supabase, pending, processed, errors); }
  finally { await Promise.all(held.map(async (l) => { try { await store.release(l); } catch (e) { console.warn('work lease not released', String(e)); } })); }
  for (let i = pending.length - 1; i >= 0; i--) if (pending[i].candidate.reviewDeferred || pending[i].missing.length === 0) pending.splice(i, 1);
}

async function giveBack(ctx: VerdictContext, k: KeptReview): Promise<void> {
  try { await ctx.store.release(k.row.id, ctx.claimToken, false); }
  catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: verdict not given back', k.row.id, String(e)); }
}
function deferExampleItem(c: EntityCandidate, errors: Record<string, unknown>[], detail: string) {
  c.reviewDeferred = true;
  errors.push(deferredItemError(c, deferredDecision('error', detail)));
}

async function anchorExampleToCardTranslation(
  supabase: ReturnType<typeof createEnrichmentClient>,
  pending: Array<{ candidate: EntityCandidate; missing: string[]; needsReview: string[]; existingEnglishTranslation: string | null }>,
  processed: Record<string, unknown>[],
  errors: Record<string, unknown>[],
  ctx?: VerdictContext,
): Promise<void> {
  const eligible: Array<{ p: typeof pending[number]; oldExample: NonNullable<Awaited<ReturnType<typeof existingAiExample>>>; answer: Record<string, unknown> }> = [];
  for (const p of pending) {
    const c = p.candidate;
    if (c.diagnoseOnly || !c.selectedContext || c.keptTranslation) continue;
    if (!p.missing.includes('example') || p.missing.includes('translation_ua')) continue;
    try {
      const t = await currentCardTranslation(supabase, c);
      if (!t) continue;
      c.keptTranslation = { uk: [t.uk], en: t.en ? [t.en] : [], senseRefs: t.senseRef ? [t.senseRef] : [] };
      c.selectedContext = withKeptSense(c.selectedContext, [t.uk], t.en ? [t.en] : []);
      // in the audit the old AI example does not count as present; it is reviewed with the card's translation first
      // C-1218-03 (D123): a dictionary pair is judged before an AI example
      const oldExample = c.revalidateAi && !c.exampleCandidates?.length ? await existingAiExample(supabase, c) : null;
      if (oldExample) {
        const { stored, ...pair } = oldExample;
        eligible.push({ p, oldExample, answer: withCardTranslation({ lemma: c.lemma, kept_example: true, ...pair }, p) });
      }
    } catch (e) { throwIfSourceDeferred();
      deferExampleItem(c, errors, `CARD_TRANSLATION_ANCHOR: ${String(safeStringify(e)).slice(0, 300)}`);
    }
  }
  if (!eligible.length) return;
  // C-1215-02: the verdict memory of the job: a refusal of exactly this example for this translation is used again (then
  // the example is made new), an accepted one whose publication failed is published without another review
  const kept = new Map<number, KeptReview>();
  const remembered = new Map<number, { code: string; evidence: unknown }>();
  const inJob = (c: EntityCandidate) => ctx !== undefined && continuationEnabled(c, ctx.dryRun);
  const verdictOf = (ref: number) => exampleVerdictOf(eligible[ref].p.candidate.keptTranslation?.uk, eligible[ref].answer);
  for (const [ref, x] of eligible.entries()) {
    const c = x.p.candidate;
    if (!inJob(c)) continue;
    try {
      const refusal = await rememberedOldExampleRefusal(ctx!.store, c, verdictOf(ref));
      if (refusal) { remembered.set(ref, refusal); continue; }
      const k = await resumeContinuation(ctx!.store, ctx!.claimToken, c, 'g7', ['example'], x.answer);
      if (k.skip) { c.reviewDeferred = true; errors.push(deferredItemError(c, k.skip)); }
      else if (k.kept) kept.set(ref, k.kept);
    } catch (e) { throwIfSourceDeferred(); deferExampleItem(c, errors, 'EXAMPLE_VERDICT_LOOKUP_FAILED'); }
  }
  // C-1217-14: reserved before it is paid for, saved at once (the refusal goes to the memory of this very example below)
  if (ctx) {
    const r = await reserveReviews(ctx.store, ctx.claimToken, eligible.flatMap((x, ref) => x.p.candidate.reviewDeferred || remembered.has(ref) ||
      !inJob(x.p.candidate) ? [] : [{ ref, candidate: x.p.candidate, path: 'g7' as const, missing: ['example'], proposal: x.answer }]), kept);
    for (const [ref, d] of r.out) { eligible[ref].p.candidate.reviewDeferred = true; errors.push(deferredItemError(eligible[ref].p.candidate, d)); }
    for (const [ref, x] of r.refused) remembered.set(ref, x);
  }
  const saver = ctx ? verdictSaver(ctx.store, ctx.claimToken, kept) : null;
  let decisions = new Map<number, string | null>();
  try {
    decisions = await reviewAll(eligible.flatMap((x, ref) => x.p.candidate.reviewDeferred || remembered.has(ref) ||
        kept.get(ref)?.row.status === 'reviewed' ? [] : [{ ref, lemma: x.p.candidate.lemma, pos: x.p.candidate.pos,
        context: x.p.candidate.selectedContext!, missing: ['example'], answer: x.answer }]),
      (ref, evidence) => { eligible[ref].p.candidate.qualityReview = evidence; },
      (ref, evidence) => { eligible[ref].p.candidate.qualityDiagnostic = evidence; }, WORD_REVIEWER,
      { ...(ctx ? { deadlineAt: ctx.deadlineAt } : {}), onVerdict: saver?.onVerdict, interim: interimOf(kept) }).finally(() => saver?.done());
  } catch (e) { throwIfSourceDeferred();
    // C-1215-02: a failed review call is no verdict about any of these examples: they wait for the next attempt and the
    // other items go on (was: one error without a card, and every example was generated anew)
    const reason = failureDeferral(e, `EXAMPLE_KEEP_REVIEW_FAILED: ${safeStringify(e).slice(0, 300)}`);
    for (const ref of eligible.keys()) if (!remembered.has(ref) && kept.get(ref)?.row.status !== 'reviewed')
      decisions.set(ref, kept.get(ref)?.verdict ? kept.get(ref)!.verdict!.decision : reason);
  }
  for (const [ref, k] of kept) if (k.row.status === 'reviewed') {
    decisions.set(ref, null); eligible[ref].p.candidate.qualityReview = k.row.review_evidence;
  }
  for (const [ref, m] of remembered) { decisions.set(ref, m.code); eligible[ref].p.candidate.qualityDiagnostic = m.evidence as any; }
  const settled = ctx ? await settleContinuations(ctx.store, ctx.claimToken, eligible.flatMap((x, ref) =>
    x.p.candidate.reviewDeferred || remembered.has(ref) || !inJob(x.p.candidate) || !decisions.has(ref) ? [] :
      [{ ref, candidate: x.p.candidate, path: 'g7' as const, missing: ['example'], proposal: x.answer, risky: true,
        decision: decisions.get(ref), kept: kept.get(ref), refusalEvidence: x.p.candidate.qualityDiagnostic }]), errors)
    : { out: new Set<number>(), accepted: new Map<number, KeptReview>() };
  for (const ref of settled.out) eligible[ref].p.candidate.reviewDeferred = true;
  for (const [ref, x] of eligible.entries()) {
    const c = x.p.candidate, d = decisions.get(ref);
    if (c.reviewDeferred) continue;
    if (d === undefined || reviewDeferral(d)) {   // no verdict at all is a technical outcome too
      c.reviewDeferred = true;
      errors.push(deferredItemError(c, d ?? deferredDecision('error', 'EXAMPLE_KEEP_REVIEW_MISSING')));
    } else if (d !== null && inJob(c) && !remembered.has(ref)) {
      try { await rememberOldExampleRefusal(ctx!.store, ctx!.claimToken, c, verdictOf(ref), d, c.qualityDiagnostic ?? null); }
      catch (e) { throwIfSourceDeferred(); console.warn('ai-enrichment-worker: old example refusal not kept', c.id, String(e)); }
    }
  }
  for (let ref = 0; ref < eligible.length; ref++) {
    const { p, answer, oldExample } = eligible[ref];
    const c = p.candidate;
    if (c.reviewDeferred) { c.qualityReview = undefined; c.qualityDiagnostic = undefined; continue; }   // C-1215-02
    const own = settled.accepted.get(ref);
    if (c.kind === 'lexeme') {
      await recordOldExampleReview(supabase, oldExample, c, decisions.get(ref), errors);
    }
    if (decisions.get(ref) === null) {
      try {
        let keptAnswer: any = answer;
        if ((c.qualityReview as any)?.highlight_review?.status === 'pending') {
          const repairFailures = new Map<number, Record<string, unknown>>();
          const { repaired, later } = await repairKeptHighlights([{ ref: 0, lemma: c.lemma, pos: c.pos, context: c.selectedContext!,
            missing: ['example'], answer }], () => own, ctx, repairFailures, () => c.qualityReview);
          if (later.size) {   // C-1217-14
            c.reviewDeferred = true; errors.push(deferredItemError(c, repairLater()));
            if (own) await giveBack(ctx!, own);
            c.qualityReview = undefined; c.qualityDiagnostic = undefined; continue;
          }
          const fixed = repaired.get(0);
          if (fixed) { keptAnswer = fixed.answer; c.qualityReview = fixed.review; }
          else c.qualityReview = withRepairTrace(c.qualityReview, repairFailures.get(0));
        }
        const blocked = own ? await confirmBeforePublish(ctx!.store, ctx!.claimToken, own, () => basisStillReviewed(supabase, c)) : null;
        if (blocked) { c.reviewDeferred = true; errors.push(publishBlockedError(c, blocked)); continue; }
        c.publishContinuation = own ? { id: own.row.id, token: ctx!.claimToken, context_sha: own.ident.contextSha, note: 'written (old example kept)' } : null;
        const entry = await writeAiResult(supabase, c, ['example'], p.needsReview, p.existingEnglishTranslation, keptAnswer)
          .finally(() => { c.publishContinuation = null; });
        if ((Array.isArray(entry.write_errors) && entry.write_errors.length > 0) || entry.example_written !== true) {
          deferExampleItem(c, errors, 'EXAMPLE_KEEP_WRITE_FAILED: publication was not confirmed');
          if (own) await giveBack(ctx!, own);
          continue;
        }
        processed.push({ ...entry, kept_existing_example: true });
        p.missing = p.missing.filter((f) => f !== 'example');
        // C-1207-19 stage B: the review mark of a word is cleared by the publication itself (same transaction)
      } catch (e) { throwIfSourceDeferred();
        // C-1215-02 (the rule of C-1211-01 for the old example): the verdict exists, only its publication failed - the item
        // leaves this call, nothing is generated; the verdict is given back and published by the next call
        c.reviewDeferred = true;
        const guard = guardFailureOf(e);
        errors.push(guard ? guardDeferredError(c, guard) : technicalWriteFailure(e) || technicalAiFailure(e)
          ? deferredItemError(c, deferredDecision('error', `EXAMPLE_KEEP_WRITE_FAILED: ${safeStringify(e).slice(0, 300)}`))
          : { id: c.id, lemma: c.lemma, error: `EXAMPLE_KEEP_WRITE_FAILED: ${safeStringify(e)}` });
        if (own) { if (guard) await afterGuardFailure(ctx!.store, ctx!.claimToken, own, guard); else await giveBack(ctx!, own); }
      }
    }
    // refused: the example is generated new below, for the card's translation (withKeptSense is in the context)
    c.qualityReview = undefined;
    c.qualityDiagnostic = undefined;
  }
}

// C-1127 (27.11.2026, agreed): the translated dictionary examples of unknown sense (a Lexin pair, a translated Lexin
// sentence without an address) are candidates: both sentences are reviewed against the card's CURRENT translation and
// sense (the same review as a kept example, C-1123-35; no generation). The decision is stored on the example bound to
// this pair and this card translation / sense (card_sense_check; the SQL rule shows an accepted pair second, after an
// example of the card's sense, and never a refused one for this card). Accepted -> the card has its example; refused
// -> the next candidate, else the AI example is made below for the card's translation. A failed call or no verdict
// stores nothing (the pair stays unchecked, the example is made as before).
async function checkExampleCandidates(
  supabase: ReturnType<typeof createEnrichmentClient>,
  pending: Array<{ candidate: EntityCandidate; missing: string[]; needsReview: string[]; existingEnglishTranslation: string | null }>,
  processed: Record<string, unknown>[],
  errors: Record<string, unknown>[],
): Promise<void> {
  const inputs: Array<{ p: typeof pending[number]; cand: NonNullable<EntityCandidate['exampleCandidates']>[number];
    basis: { uk: string; senseRef: string | null }; context: string; answer: Record<string, unknown> }> = [];
  for (const p of pending) {
    const c = p.candidate;
    if (c.diagnoseOnly || !c.selectedContext || !c.exampleCandidates?.length) continue;
    if (!p.missing.includes('example') || p.missing.includes('translation_ua')) continue;
    try {
      const t = await currentCardTranslation(supabase, c);
      if (!t) continue;
      const context = c.keptTranslation ? c.selectedContext : withKeptSense(c.selectedContext, [t.uk], t.en ? [t.en] : []);
      const holder = { candidate: { keptTranslation: c.keptTranslation ?? { uk: [t.uk], en: t.en ? [t.en] : [], senseRefs: t.senseRef ? [t.senseRef] : [] } },
        missing: ['example'] };
      for (const cand of c.exampleCandidates) {
        inputs.push({ p, cand, basis: { uk: t.uk, senseRef: t.senseRef ?? null }, context,
          answer: withCardTranslation({ lemma: c.lemma, kept_example: true, example_nb: cand.example_nb,
            example_translation_ua: cand.translation_uk, example_highlights_nb: [], example_highlights_uk: [] }, holder) });
      }
    } catch (e) { throwIfSourceDeferred();
      deferExampleItem(c, errors, `EXAMPLE_CANDIDATE_BASIS: ${String(safeStringify(e)).slice(0, 300)}`);
    }
  }
  if (!inputs.length) return;
  let decisions = new Map<number, string | null>();
  try {
    decisions = await reviewAll(inputs.map((x, ref) => ({ ref, lemma: x.p.candidate.lemma, pos: x.p.candidate.pos,
      context: x.context, missing: ['example'], answer: x.answer })), () => {}, () => {});
  } catch (e) { throwIfSourceDeferred();
    // C-1215-02: no verdict about any pair - the cards wait for the next attempt, no AI example is made in their place
    for (const c of new Set(inputs.map((x) => x.p.candidate))) { c.reviewDeferred = true;
      errors.push(deferredItemError(c, failureDeferral(e, `EXAMPLE_CANDIDATE_REVIEW_FAILED: ${safeStringify(e).slice(0, 300)}`))); }
    return;
  }
  const accepted = new Set<EntityCandidate>();
  for (let ref = 0; ref < inputs.length; ref++) {
    const { p, cand, basis } = inputs[ref];
    const reason = decisions.has(ref) ? decisions.get(ref)! : 'AI_POS_SENSE_REVIEW_MISSING';
    if (reviewDeferral(reason) && !p.candidate.reviewDeferred) {   // C-1215-02
      p.candidate.reviewDeferred = true; errors.push(deferredItemError(p.candidate, reason!)); continue;
    }
    if (!isVerdict(reason)) continue;
    const check = cardSenseCheck(reason === null ? 'accepted' : 'refused', basis, cand,
      { ...(reason ? { reason: String(reason).slice(0, 300) } : {}), review_version: QUALITY_VERSION, rules: CONTENT_RULES_VERSION, card_id: p.candidate.kind === 'expression' ? p.candidate.lexemeId : p.candidate.id });
    if (p.candidate.reviewDeferred) continue;
    try {
      const { data, error } = await supabase.from('entity_examples')
        .update({ enrichment_evidence: { ...cand.evidence, card_sense_check: check } })
        .eq('id', cand.id).eq('example_text', cand.example_nb).eq('translation_uk', cand.translation_uk)
        .select('id');
      if (error) throw error;
      // A concurrent replacement can leave the update with no matching row and no SQL error.
      if (!Array.isArray(data) || data.length !== 1 || String(data[0]?.id) !== String(cand.id)) {
        deferExampleItem(p.candidate, errors, 'EXAMPLE_CANDIDATE_WRITE_UNCONFIRMED');
        continue;
      }
    } catch (e) {
      throwIfSourceDeferred();
      deferExampleItem(p.candidate, errors, `EXAMPLE_CANDIDATE_WRITE_FAILED: ${String(safeStringify(e)).slice(0, 300)}`);
      continue;
    }
    if (reason === null) accepted.add(p.candidate);
  }
  for (const p of pending) {
    if (p.candidate.reviewDeferred || !accepted.has(p.candidate)) continue;
    p.missing = p.missing.filter((f) => f !== 'example');
    processed.push({ kind: p.candidate.kind, id: p.candidate.id, lemma: p.candidate.lemma, kept_dictionary_example: true });
  }
}

// R8 for expressions (found 27.11 on «klippe av»: its rows had no main_sense - the record was added only on the word
// path, writeTranslations): every published expression translation row records the expected main sense, the sense
// accepted and what G7 did, as the word rows do.
function withMainSenseRecord<T extends { enrichment_evidence: Record<string, unknown> }>(candidate: EntityCandidate,
  refs: string[], rows: T[]): T[] {
  let source: any = null;
  try { source = JSON.parse(candidate.selectedContext!); } catch { throwIfSourceDeferred(); }
  const record = mainSenseRecord(source, refs[0] ?? null, candidate.g7Outcome ?? null);
  return rows.map((r) => ({ ...r, enrichment_evidence: { ...r.enrichment_evidence, main_sense: record } }));
}

// C-1201-06/07: when a card's AI content is retired - retire-policy.ts (retireReasonOf)

// C-1201-06/07: AI translations and AI examples of the card / expression go to a backup
// (SQL d10_retire_refused_ai_content_v2); Lexin / dictionary rows are never touched. A failure is recorded, the job goes on.
async function retireRefusedAiContent(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  reason: string,
  errors: Record<string, unknown>[],
): Promise<void> {
  const isExpression = candidate.kind === 'expression';
  // C-1207-19 stage B: retired only while the basis AND the AI content the refusal concerned (card_ai_content read with
  // the basis) are unchanged - a late refusal never removes a corrected translation (AI_BASIS_CHANGED: nothing removed)
  const { data, error } = await supabase.rpc('d10_retire_refused_ai_content_guarded_v1', {
    p_lexeme_id: isExpression ? (candidate.lexemeId ?? null) : candidate.id,
    p_expression_id: isExpression ? candidate.id : null,
    p_job_id: candidate.jobId ?? null, p_reason: reason, p_manifest: candidate.basisManifest ?? [],
  });
  if (error) {
    const guard = guardFailureOf(error.message ?? error);
    errors.push({ id: candidate.id, lemma: candidate.lemma,
      error: guard ? `AI_CONTENT_RETIRE_DEFERRED: ${guard} - nothing removed` : `AI_CONTENT_RETIRE_FAILED: ${error.message}` });
    return;
  }
  applyRefreshed(candidate.basisManifest, (data as any)?.refreshed);
}

// C-1216-13 (decided 16.12.2026): the old translation was refused and the new one too - the model no longer removes the old
// one. It stays marked g7_unconfirmed (listed in the problem words, not trained) until an accepted one replaces or
// confirms it. The same guard as the retirement; only the rows the review refused are marked.
async function markOldTranslationUnconfirmed(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  errors: Record<string, unknown>[],
): Promise<void> {
  const old = candidate.g7Old;
  if (!old?.rows.length) return;
  const isExpression = candidate.kind === 'expression';
  const { data, error } = await supabase.rpc('d10_mark_old_translation_unconfirmed_guarded_v1', {
    p_lexeme_id: isExpression ? (candidate.lexemeId ?? null) : candidate.id,
    p_expression_id: isExpression ? candidate.id : null,
    p_job_id: candidate.jobId ?? null, p_ids: old.rows.map((r) => r.id), p_reason: old.reason,
    p_manifest: candidate.basisManifest ?? [],
  });
  if (error) {
    const guard = guardFailureOf(error.message ?? error);
    errors.push({ id: candidate.id, lemma: candidate.lemma,
      error: guard ? `G7_MARK_DEFERRED: ${guard} - nothing marked` : `G7_MARK_FAILED: ${error.message}` });
    return;
  }
  applyRefreshed(candidate.basisManifest, (data as any)?.refreshed);
}

// D10 15.10.2026: review outcomes worth one more generation (the answer was
// judged, not the request). Transport/model failures are retried by the job.
const REVIEW_RETRY_REASONS = new Set([
  'AI_POS_SENSE_REVIEW_REJECTED', 'AI_SINGLE_TRANSLATION_REQUIRED', 'AI_EXAMPLE_REVIEW_REJECTED',
  'AI_EXISTING_LANGUAGE_SENSE_MISMATCH',
  // C-1130 T-3: an empty answer gets one more try with the reason, as before under the old code
  'AI_NO_TRANSLATION_RETURNED',
  'AI_REQUESTED_EXAMPLE_MISSING', 'AI_SOURCE_PERIOD_CHANGED_TO_NEW_MOON', 'AI_EXAMPLE_HIGHLIGHTS_INVALID',
  // C-1116-18: one more try with the reason in the prompt
  'AI_SENSE_AMBIGUOUS', 'AI_SENSE_REF_UNKNOWN',
  // C-1117-05: no justified main sense - one more try with the reason, then the problem list
  'AI_MAIN_SENSE_UNDETERMINED',
  // C-1201-05: the example reused an expression of the article - one more try with the rule, then a refusal
  'AI_EXPRESSION_MEANING_AS_WORD',
  // C-1206-07: a review answer that is not one verdict about this item - the same single retry as before (it was
  // AI_POS_SENSE_REVIEW_REJECTED), no extra cycle; then the problem list (ai_review_protocol_error)
  AI_REVIEW_PROTOCOL_ERROR,
]);

// D10 11.11.2026: rejections caused only by the example (translation-only pass after the retry)
const EXAMPLE_ONLY_REASONS = new Set(['AI_REQUESTED_EXAMPLE_MISSING', 'AI_EXAMPLE_HIGHLIGHTS_INVALID',
  // C-1116-05: the review approved the translation, only the example part failed
  'AI_EXAMPLE_REVIEW_REJECTED']);

// C-1206-07b: refusalEntry, AiRefusalError, recordGeneration - refusal-entry.ts (shared with the batch path)
async function processSingleCandidate(
  supabase: ReturnType<typeof createEnrichmentClient>,
  candidate: EntityCandidate,
  dryRun: boolean,
  jobId: string | null = null,
): Promise<Record<string, unknown>> {
  candidate.jobId = jobId;
  const checkedAll = await checkCandidateMissing(supabase, candidate);
  let { missing, needsReview, existingEnglishTranslation } = checkedAll;
  // C-1118-03: an AI translation in a language Lexin / manual rows cover goes
  if (!dryRun && checkedAll.aiCoveredIds?.length) {
    const dropError = await dropAiTranslationsCoveredByLexin(supabase, candidate, checkedAll.aiCoveredIds);
    if (dropError) console.warn('ai-enrichment-worker:', candidate.id, dropError);
  }
  const checkedMissing = missing;
  missing = await scopeMissingForNoArticle(supabase, candidate, missing);

  const baseEntry = {
    kind: candidate.kind,
    id: candidate.id,
    lexeme_id: candidate.lexemeId,
    lemma: candidate.lemma,
    verification_status: candidate.verificationStatus,
  };

  if (missing.length === 0) {
    return {
      ...baseEntry,
      skipped: true,
      reason: checkedMissing.length ? 'no_article_translations_complete' : 'nothing_missing',
      needs_review: needsReview.length > 0,
      needs_review_fields: needsReview.length > 0 ? needsReview : undefined,
    };
  }

  if (dryRun) {
    return {
      ...baseEntry,
      missing,
      needs_review: needsReview.length > 0,
      needs_review_fields: needsReview.length > 0 ? needsReview : undefined,
      would_call_ai: true,
      ai_provider: AI_PROVIDER,
      ukrainian_strategy: existingEnglishTranslation ? 'own_basis_with_english_hint' : 'nb_to_uk',
      existing_english_translation: existingEnglishTranslation,
      has_naob_context: candidate.naobContext != null,
      has_lexin_context: candidate.lexinContext != null,
      max_variants: maxVariantsFor(candidate.kind),
    };
  }

  if (candidate.kind === 'lexeme') {
    missing = await loadLexemeContextOrMark(supabase, candidate, missing);
    // D10 27.10.2026 (agreed): homograph cards -> translation constraint
    await applyHomographConstraint(supabase, candidate, missing);
    // D10 26.10.2026: article without an explanation, translations present
    if (!missing.length) {
      return { ...baseEntry, skipped: true, reason: 'definition_missing_translations_complete',
        needs_review: needsReview.length > 0,
        needs_review_fields: needsReview.length > 0 ? needsReview : undefined };
    }
  }
  if (candidate.kind === 'expression') await loadExpressionContext(supabase, candidate);
  const bindingErrors: Record<string, unknown>[] = [];
  await bindLexinEnglish(supabase, [{ candidate, missing }], bindingErrors);   // C-1216-05
  if (candidate.reviewDeferred) throw new Error(String(bindingErrors[0]?.error ?? 'LEXIN_BINDING_DEFERRED'));
  await attachRetainedLanguage(supabase, candidate, missing);
  existingEnglishTranslation = englishHintOf(candidate, existingEnglishTranslation);
  await attachGenderRules(supabase, [{ candidate, missing }]);
  await attachExampleSourceContext(supabase, [{ candidate, missing }], (c) => (c as EntityCandidate).basisManifest ? cardReader(supabase, c as EntityCandidate) : null);
  // C-1123-35: the single-card path too - an example-only card gets its example for the card's own translation
  if (missing.includes('example') && !missing.includes('translation_ua') && candidate.selectedContext && !candidate.keptTranslation) {
    const t = await currentCardTranslation(supabase, candidate);
    if (t) {
      candidate.keptTranslation = { uk: [t.uk], en: t.en ? [t.en] : [], senseRefs: t.senseRef ? [t.senseRef] : [] };
      candidate.selectedContext = withKeptSense(candidate.selectedContext, [t.uk], t.en ? [t.en] : []);
    }
  }
  const firstRequest = {
    lemma: candidate.lemma,
    display_form: candidate.displayForm ?? candidate.lemma,
    pos: candidate.pos,
    missing: [...missing],
    existing_english_translation: existingEnglishTranslation,
    authoritative_dictionary_context: candidate.selectedContext!,
    max_variants: maxVariantsForCandidate(candidate),
  };
  candidate.generationRequests = [];
  recordGeneration(candidate, 0, firstRequest, false);   // C-1206-07b
  const generated = await callGeminiSingle(firstRequest);
  // D10 27.10.2026: two-gender nouns, before the review
  let ai = withGenderConvention(candidate, missing, generated) ?? generated;
  // C-1117-31 (b, c): as in the batch path
  ai = normalizeSenseAnswer(candidate.selectedContext!, missing, ai);

  {
    let decisions = await reviewAll([{ ref: 0, lemma: candidate.lemma, pos: candidate.pos,
      context: candidate.selectedContext!, missing, answer: withCardTranslation(ai, { candidate, missing }),
      ...(missing.includes('example') && candidate.genderRule
        ? { gender_alternatives: genderAlternativeLabels(candidate.genderRule) } : {}) }],
      (_ref, evidence) => { candidate.qualityReview = evidence; },
      (_ref, evidence) => { candidate.qualityDiagnostic = evidence; });
    let fixedExample: ReturnType<typeof acceptedExampleFields> | undefined;
    if (candidate.kind === 'expression' && decisions.get(0) !== null && missing.includes('example') &&
        !examplePairRejected(decisions.get(0),candidate.qualityDiagnostic) &&
        missing.some(f => f === 'translation_ua' || f === 'translation_en')) {
      await reviewAll([{ ref: 0, lemma: candidate.lemma, pos: candidate.pos,
        context: candidate.selectedContext!, missing: ['example'], answer: ai }],
        (_ref, review) => { fixedExample = acceptedExampleFields((review.approved_proposal as any).answer); },
        undefined, 'openai');
    }
    let exampleSubsetSaved = false;
    const firstReason = decisions.get(0);
    if (typeof firstReason === 'string' && EXAMPLE_ONLY_REASONS.has(firstReason) &&
        missing.includes('example') && missing.some(f => f === 'translation_ua' || f === 'translation_en') &&
        !homographClash(candidate, missing, ai).length) {
      const fields = missing.filter(f => f === 'translation_ua' || f === 'translation_en');
      let translationReview: any;
      const subset = await reviewAll([{ ref: 0, lemma: candidate.lemma, pos: candidate.pos,
        context: candidate.selectedContext!, missing: fields, answer: ai }],
        (_ref, review) => { translationReview = review; }, undefined, 'openai');
      if (subset.get(0) === null && translationReview) {
        candidate.qualityReview = translationReview;
        await writeAiResult(supabase, candidate, fields, needsReview, existingEnglishTranslation, ai);
        candidate.selectedContext = withKeptSense(withoutConflictingEnglish(candidate.selectedContext!, translationReview),   // C-1216-02
          Array.isArray(ai.translation_ua) ? ai.translation_ua : [], englishForExample(ai.translation_en, translationReview));
        missing.splice(0, missing.length, 'example');
        const request = [{ ref: 0, lemma: candidate.lemma, pos: candidate.pos, missing,
          authoritative_dictionary_context: candidate.selectedContext,
          previous_rejection: 'Repair only the example pair in the kept translation sense.' }];
        recordGeneration(candidate, 1, request[0], true);   // C-1206-07b
        ai = (await (candidate.kind === 'expression' ? generateExpressions(request) : generateWordsOpenAI(request))).get(0);
        candidate.qualityReview = undefined;
        decisions = await reviewAll([{ ref: 0, lemma: candidate.lemma, pos: candidate.pos,
          context: candidate.selectedContext!, missing, answer: ai }],
          (_ref, review) => { candidate.qualityReview = review; }, undefined, 'openai');
        exampleSubsetSaved = true;
      }
    }
    if (!exampleSubsetSaved && candidate.kind === 'expression' && decisions.get(0) !== null && REVIEW_RETRY_REASONS.has(decisions.get(0) ?? '')) {
      candidate.qualityReview = undefined;
      const retained = retainedRetryTranslation(candidate.selectedContext, missing, candidate.qualityDiagnostic);
      const retryRequest = { ref: 0, lemma: candidate.lemma,
        ...(retained ? { retained_retry_translation: retained } : {}),
        missing: fixedExample ? missing.filter(f => f !== 'example') : missing,
        ...(fixedExample ? { accepted_example: fixedExample } : {}),
        authoritative_dictionary_context: candidate.selectedContext,
        previous_rejection: candidate.qualityDiagnostic ?? candidate.retryReason ?? decisions.get(0) };
      recordGeneration(candidate, 1, retryRequest, true);   // C-1206-07b
      const retryAnswer = (await generateExpressions([retryRequest])).get(0);
      ai = applyRetainedRetryTranslation(normalizeSenseAnswer(candidate.selectedContext!, missing,
        fixedExample ? withAcceptedExample(retryAnswer, fixedExample) : retryAnswer), retained ?? undefined);
      decisions = await reviewAll([{ ref: 0, lemma: candidate.lemma, pos: candidate.pos,
        context: candidate.selectedContext!, missing, answer: ai }],
        (_ref, evidence) => { candidate.qualityReview = evidence; },
        (_ref, evidence) => { candidate.qualityDiagnostic = evidence; });
      if(fixedExample&&decisions.get(0)!==null&&examplePairRejected(decisions.get(0),candidate.qualityDiagnostic)) {
        fixedExample=undefined;
        candidate.qualityReview=undefined;
        const pairRequest={ref:0,lemma:candidate.lemma,missing,
          authoritative_dictionary_context:candidate.selectedContext,
          previous_rejection:'The fixed example pair failed joint review; repair the pair: '+rejectionReason(candidate.qualityDiagnostic)};
        recordGeneration(candidate, 2, pairRequest, true);   // C-1206-07b
        const corrected=(await generateExpressions([pairRequest])).get(0);
        ai=normalizeSenseAnswer(candidate.selectedContext!,missing,corrected);
        decisions=await reviewAll([{ref:0,lemma:candidate.lemma,pos:candidate.pos,context:candidate.selectedContext!,missing,answer:ai}],
          (_ref,evidence)=>{candidate.qualityReview=evidence;},(_ref,evidence)=>{candidate.qualityDiagnostic=evidence;},'openai');
      }
    }
    // C-1207-08: a deferred (time / timeout) review is a technical failure of this call, never a refusal
    if (reviewDeferral(decisions.get(0))) throw new Error(decisions.get(0)!);
    if (decisions.get(0) !== null) {
      // C-1117-08: the label that stood in the way of the main sense goes with the code (same key as the batch path)
      const labelBlock = labelBlockOf(candidate, decisions.get(0));
      const code = decisions.get(0) ?? 'AI_POS_SENSE_REVIEW_MISSING';
      // C-1206-07b: the same full refusal entry as the batch path (reason, checks, proposal, generation requests)
      throw new AiRefusalError(code +
        (fixedExample ? ' ' + JSON.stringify({ approved_example: fixedExample }) : '') + (labelBlock ? ` {"label_block":"${labelBlock}"}` : ''),
        refusalEntry(candidate, code, { labelBlock, approvedExample: fixedExample ?? null }));
    }
    // D10 27.10.2026 (agreed): never write the same translation as another
    // homograph card; the card is marked "for review"
    const clash = homographClash(candidate, missing, ai);
    if (clash.length) {
      const { error: markError } = await supabase.rpc('d10_record_ai_review_rejection_v1', {
        p_job_id: candidate.jobId ?? null, p_lexeme_id: candidate.id, p_reason: HOMOGRAPH_SAME_TRANSLATION, p_detail: { clash, attempts: 1 },
      });
      if (markError) console.error('ai-enrichment-worker: review mark failed', candidate.id, safeStringify(markError));
      throw new Error(`${HOMOGRAPH_SAME_TRANSLATION} ${JSON.stringify(clash)}`);
    }
  }
  if (missing.includes('example') && (candidate.qualityReview?.highlight_review as any)?.status === 'pending') {
    const repairFailures = new Map<number, Record<string, unknown>>();
    const fixed = (await repairAcceptedHighlights([{ ref: 0, lemma: candidate.lemma, pos: candidate.pos,
      context: candidate.selectedContext!, missing, answer: ai }], repairFailures)).get(0);
    if (fixed) { ai = fixed.answer; candidate.qualityReview = fixed.review; }
    else candidate.qualityReview = withRepairTrace(candidate.qualityReview, repairFailures.get(0));
  }
  return writeAiResult(supabase, candidate, missing, needsReview, existingEnglishTranslation, ai);
}

async function handleRequest(req: Request): Promise<Response> {
  // C-1207-08: the review budget of this call counts from here
  const requestStartedAt = Date.now();
  try {
    if (req.method === 'OPTIONS') return jsonResponse({ ok: true });
    if (req.method !== 'POST') return jsonResponse({ ok: false, error: 'Use POST' }, 405);

    const body = await req.json().catch(() => ({}));
    const jobId = typeof body.job_id === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(body.job_id) ? body.job_id : null;

    const limit = Math.min(Number(body.limit ?? 25), 100);
    const dryRun = body.dry_run !== false;
    const diagnoseOnly = body.diagnose_only === true;
    // C-1207-09: the cost rows are written only for a real job run (never dry, never diagnostic)
    const usageScope = currentAiUsage();
    if (usageScope) { usageScope.jobId = jobId; usageScope.record = !!jobId && !dryRun && !diagnoseOnly; }
    if (diagnoseOnly && (!Array.isArray(body.lexeme_ids) || body.lexeme_ids.length < 1 ||
        body.lexeme_ids.length > 2 || body.lexeme_id || body.expression_id || body.expression_ids?.length)) {
      return jsonResponse({ ok: false, error: 'diagnose_only requires 1–2 explicit lexeme_ids' }, 400);
    }
    const revalidateAi = body.revalidate_ai === true || diagnoseOnly;
    // D10 26.10.2026 (agreed: audit rewrites everything): a job's AI-fallback
    // chain sends audit_rewrite_ai. Then earlier AI rows of a lexeme do not
    // count as present even with accepted review evidence, so AI writes them
    // again for this card (its POS and article context) and replaces them
    // (the existing per-language delete of ai_fallback rows). Lexin / manual
    // rows are untouched; a language that has them gets no AI call. The 1-2
    // id limit below stays for the manual revalidate_ai / diagnose_only.
    const auditRewriteAi = body.audit_rewrite_ai === true && !diagnoseOnly && body.revalidate_ai !== true;
    const targetedIds = [...(Array.isArray(body.lexeme_ids) ? body.lexeme_ids : []),
      ...(body.lexeme_id ? [body.lexeme_id] : [])];
    if (revalidateAi && (targetedIds.length < 1 || targetedIds.length > 2 ||
        body.expression_id || body.expression_ids?.length)) {
      return jsonResponse({ ok: false, error: 'revalidate_ai requires 1–2 explicit lexeme IDs' }, 400);
    }

    const lexemeIds: string[] = Array.isArray(body.lexeme_ids) ? body.lexeme_ids.map(String) : [];
    const expressionIds: string[] = Array.isArray(body.expression_ids) ? body.expression_ids.map(String) : [];

    const onlyLexemeId = body.lexeme_id ?? null;
    const onlyExpressionId = body.expression_id ?? null;

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse({ ok: false, error: 'Missing Supabase env vars' }, 500);
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });

    if (lexemeIds.length > 0 || expressionIds.length > 0) {
      const candidates: EntityCandidate[] = [];

      if (lexemeIds.length > 0) {
        const { data, error } = await supabase
          .from('lexemes')
          .select('id, lemma, pos, display_form, homograph_key, notes, verification_status, verification_evidence')
          .in('id', lexemeIds);

        if (error) throw error;

        for (const row of data ?? []) {
          candidates.push({
            kind: 'lexeme',
            id: row.id,
            lexemeId: row.id,
            lemma: row.lemma,
            displayForm: row.display_form ?? null,
            pos: row.pos ?? null,
            verificationEvidence: row.verification_evidence,
            revalidateAi: revalidateAi || auditRewriteAi,
            diagnoseOnly,
            notes: row.notes ?? null,
            verificationStatus: row.verification_status ?? null,
            naobContext: extractNaobRawPreview(row.verification_evidence),
            lexinContext: extractLexinRawPreview(row.verification_evidence),
            homographKey: row.homograph_key ?? '',
            wiktionaryContext: extractWiktionaryRawPreview(row.verification_evidence),
          });
        }
      }

      if (expressionIds.length > 0) {
        const { data, error } = await supabase
          .from('expression_catalog')
          .select('id, lemma, expression_subtype, lexeme_id, verification_status, verification_evidence')
          .in('id', expressionIds);

        if (error) throw error;

        for (const row of data ?? []) {
          candidates.push({
            kind: 'expression',
            revalidateAi: auditRewriteAi,
            id: row.id,
            lexemeId: row.lexeme_id ?? null,
            lemma: row.lemma,
            displayForm: row.lemma,
            pos: 'expression',
            notes: null,
            verificationStatus: row.verification_status ?? null,
            naobContext: extractNaobRawPreview(row.verification_evidence),
            lexinContext: extractLexinRawPreview(row.verification_evidence),
          });
        }
      }

      // C-1117-04: the usage context of each card, sent by the job (absent: an older caller, recorded as unknown)
      const usageContexts = body.usage_contexts && typeof body.usage_contexts === 'object' ? body.usage_contexts : {};
      for (const c of candidates) c.usageContext = (usageContexts as any)[c.id] ?? null;
      // C-1216-18: the items whose last counted attempt of the job this call is (job-enrichment-batch-worker)
      const finalIds = new Set<string>(Array.isArray(body.final_attempt_ids) ? body.final_attempt_ids.map(String) : []);
      for (const c of candidates) c.finalAttempt = finalIds.has(c.id);
      const { processed, errors } = await processCandidatesBatch(supabase, candidates, dryRun, jobId, requestStartedAt);

      return jsonResponse({
        ok: true,
        mode: 'batch',
        dry_run: dryRun,
        ai_provider: AI_PROVIDER,
        batch_size: BATCH_SIZE,
        default_max_translation_variants: DEFAULT_MAX_TRANSLATION_VARIANTS,
        expression_max_translation_variants: EXPRESSION_MAX_TRANSLATION_VARIANTS,
        candidates_found: candidates.length,
        processed_count: processed.filter((p) => !p.skipped && !p.quality_reason && !p.write_errors && !p.pos_mismatch_filtered && !p.diagnostic_only).length,
        diagnostic_count: processed.filter(p => p.diagnostic_only).length,
        skipped_count: processed.filter((p) => p.skipped).length,
        error_count: errors.length,
        processed,
        errors,
      });
    }

    if (onlyLexemeId || onlyExpressionId) {
      let candidate: EntityCandidate | null = null;

      if (onlyLexemeId) {
        const { data, error } = await supabase
          .from('lexemes')
          .select('id, lemma, pos, display_form, homograph_key, notes, verification_status, verification_evidence')
          .eq('id', onlyLexemeId)
          .maybeSingle();

        if (error) throw error;

        if (data) {
          candidate = {
            kind: 'lexeme',
            id: data.id,
            lexemeId: data.id,
            lemma: data.lemma,
            displayForm: data.display_form ?? null,
            pos: data.pos ?? null,
            verificationEvidence: data.verification_evidence,
            revalidateAi: revalidateAi || auditRewriteAi,
            diagnoseOnly,
            notes: data.notes ?? null,
            verificationStatus: data.verification_status ?? null,
            naobContext: extractNaobRawPreview(data.verification_evidence),
            lexinContext: extractLexinRawPreview(data.verification_evidence),
            homographKey: data.homograph_key ?? '',
            wiktionaryContext: extractWiktionaryRawPreview(data.verification_evidence),
          };
        }
      } else if (onlyExpressionId) {
        const { data, error } = await supabase
          .from('expression_catalog')
          .select('id, lemma, expression_subtype, lexeme_id, verification_status, verification_evidence')
          .eq('id', onlyExpressionId)
          .maybeSingle();

        if (error) throw error;

        if (data) {
          candidate = {
            kind: 'expression',
            revalidateAi: auditRewriteAi,
            id: data.id,
            lexemeId: data.lexeme_id ?? null,
            lemma: data.lemma,
            displayForm: data.lemma,
            pos: 'expression',
            notes: null,
            verificationStatus: data.verification_status ?? null,
            naobContext: extractNaobRawPreview(data.verification_evidence),
            lexinContext: extractLexinRawPreview(data.verification_evidence),
          };
        }
      }

      if (!candidate) {
        return jsonResponse({
          ok: true,
          dry_run: dryRun,
          candidates_found: 0,
          processed_count: 0,
          skipped_count: 0,
          error_count: 0,
          processed: [],
          errors: [],
        });
      }

      const entry = await processSingleCandidate(supabase, candidate, dryRun, jobId);

      return jsonResponse({
        ok: true,
        mode: 'single',
        dry_run: dryRun,
        ai_provider: AI_PROVIDER,
        max_translation_variants: maxVariantsFor(candidate.kind),
        candidates_found: 1,
        processed_count: entry.skipped ? 0 : 1,
        skipped_count: entry.skipped ? 1 : 0,
        error_count: entry.write_errors ? 1 : 0,
        processed: [entry],
        errors: entry.write_errors ? [{ kind: candidate.kind, id: candidate.id, lemma: candidate.lemma, error: 'write_errors present' }] : [],
      });
    }

    const shouldRunLexemeLoop = !(onlyExpressionId && !onlyLexemeId);
    const shouldRunExpressionLoop = !(onlyLexemeId && !onlyExpressionId);

    const candidates: EntityCandidate[] = [];

    if (shouldRunLexemeLoop) {
      const { data, error } = await supabase
        .from('lexemes')
        .select('id, lemma, pos, display_form, homograph_key, notes, verification_status, verification_evidence')
        .in('verification_status', ELIGIBLE_VERIFICATION_STATUSES)
        .not('lemma', 'ilike', '%�%')
        .order('updated_at', { ascending: true })
        .limit(limit * 3);

      if (error) throw error;

      for (const row of data ?? []) {
        candidates.push({
          kind: 'lexeme',
          id: row.id,
          lexemeId: row.id,
          lemma: row.lemma,
          displayForm: row.display_form ?? null,
          pos: row.pos ?? null,
            verificationEvidence: row.verification_evidence,
            revalidateAi: revalidateAi || auditRewriteAi,
            diagnoseOnly,
          notes: row.notes ?? null,
          verificationStatus: row.verification_status ?? null,
          naobContext: extractNaobRawPreview(row.verification_evidence),
            lexinContext: extractLexinRawPreview(row.verification_evidence),
            homographKey: row.homograph_key ?? '',
            wiktionaryContext: extractWiktionaryRawPreview(row.verification_evidence),
        });
      }
    }

    if (shouldRunExpressionLoop) {
      const { data, error } = await supabase
        .from('expression_catalog')
        .select('id, lemma, expression_subtype, lexeme_id, verification_status, verification_evidence')
        .in('verification_status', ELIGIBLE_VERIFICATION_STATUSES)
        .not('lemma', 'ilike', '%�%')
        .order('updated_at', { ascending: true })
        .limit(limit * 3);

      if (error) throw error;

      for (const row of data ?? []) {
        candidates.push({
          kind: 'expression',
          revalidateAi: auditRewriteAi,
            id: row.id,
          lexemeId: row.lexeme_id ?? null,
          lemma: row.lemma,
          displayForm: row.lemma,
          pos: 'expression',
          notes: null,
          verificationStatus: row.verification_status ?? null,
          naobContext: extractNaobRawPreview(row.verification_evidence),
            lexinContext: extractLexinRawPreview(row.verification_evidence),
        });
      }
    }

    const limited = candidates.slice(0, limit);

    const { processed, errors } = await processCandidatesBatch(supabase, limited, dryRun, jobId, requestStartedAt);

    return jsonResponse({
      ok: true,
      mode: 'auto_discovery',
      dry_run: dryRun,
      ai_provider: AI_PROVIDER,
      batch_size: BATCH_SIZE,
      default_max_translation_variants: DEFAULT_MAX_TRANSLATION_VARIANTS,
      expression_max_translation_variants: EXPRESSION_MAX_TRANSLATION_VARIANTS,
      eligible_verification_statuses: ELIGIBLE_VERIFICATION_STATUSES,
      candidates_found: limited.length,
      processed_count: processed.filter((p) => !p.skipped && !p.quality_reason && !p.write_errors && !p.pos_mismatch_filtered && !p.diagnostic_only).length,
      skipped_count: processed.filter((p) => p.skipped).length,
      processed_lexemes: processed.filter((p) => p.kind === 'lexeme' && !p.skipped).length,
      processed_expressions: processed.filter((p) => p.kind === 'expression' && !p.skipped).length,
      error_count: errors.length,
      processed,
      errors,
    });
  } catch (err) { throwIfSourceDeferred();
    return jsonResponse(
      { ok: false, stage: 'unhandled_exception', error: safeStringify(err), stack: err instanceof Error ? err.stack : null,
        // C-1206-07b: a final refusal of the single-card path carries its full entry (same shape as the batch errors[])
        ...(err instanceof AiRefusalError ? { errors: [err.entry] } : {}) },
      500,
    );
  }
}

// C-1207-09: every request collects the cost rows of its AI calls and writes them once at the end (one RPC); a failed
// write is only logged - it never changes the answer of the call
async function writeAiUsage(s: AiUsageScope): Promise<void> {
  if (!s.record || !s.jobId || !s.rows.length) return;
  const url = Deno.env.get('SUPABASE_URL'), key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !key) return;
  try {
    const { error } = await createEnrichmentClient(url, key).rpc('d10_record_ai_usage_v1',
      { p_job_id: s.jobId, p_function: 'ai-enrichment-worker', p_rows: s.rows });
    if (error) console.warn('ai-enrichment-worker: AI usage not recorded', safeStringify(error));
  } catch (e) { console.warn('ai-enrichment-worker: AI usage not recorded', String(e)); }
}
// C-1207-18: the long continuation step - body.continuation_window_ms (30..60 s) is the window of the high reviews of THIS
// request (the batch worker sends it for the items that wait for a review continuation); anything else = the short window
export function continuationWindowOfBody(body: any): number | null {
  const n = Number(body?.continuation_window_ms);
  return Number.isInteger(n) && n >= 30000 && n <= 60000 ? n : null;
}
serve(sourceHandler(async (req) => {
  const usage = newAiUsageScope();
  const window = continuationWindowOfBody(await req.clone().json().catch(() => ({})));
  // C-1217-14: the project's limit of high reviews holds for every path of this function
  const url = Deno.env.get('SUPABASE_URL'), key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const run = () => url && key ? withAiLeases(leaseStore((name, args) => createEnrichmentClient(url, key).rpc(name, args)), () => handleRequest(req)) : handleRequest(req);
  try { return await withAiUsage(usage, () => window === null ? run() : withRiskWindow(window, run)); }
  finally { await writeAiUsage(usage); }
}));

function createEnrichmentClient(url: string, key: string) {
  return createClient(url, key, {
    auth: { persistSession: false },
  });
}
