import test from 'node:test';
import assert from 'node:assert/strict';
import { withUsageContext } from '../ai-enrichment-worker/index.ts';
import { EXPRESSION_SEMANTIC_REVIEW_VERSION, expressionContext, expressionEvidence, currentExpressionEvidence, currentJobG7Translation } from '../ai-enrichment-worker/expression-quality.ts';
import { QUALITY_VERSION, sourceSenseError, reviewDecisions, reviewGenerated } from '../ai-enrichment-worker/pos-sense-guard.ts';
const row = { id: 'expression-1', lemma: 'gripe seg i det', pos: 'expression',
  raw_sources: { source: 'NAOB', source_type: 'uttrykk', glosses: [
    { type: 'direct', naob_form: 'gripe seg i det', slug: 'gripe', gloss: 'stanse seg i noe man er i ferd med å gjøre' }] },
  verification_evidence: { NAOB: { status: 'done', whole_unit_match: true } } };
const context = expressionContext(row);
const answer = { translation_ua: ['стриматися'], translation_en: ['stop oneself'],
  example_nb: 'Han ville lyve, men grep seg i det.', example_translation_ua: 'Він хотів збрехати, але стримався.',
  example_highlights_nb: ['grep seg i det'], example_highlights_uk: ['стримався'] };
const input = { ref: 0, lemma: row.lemma, pos: row.pos, context, missing: ['translation_ua', 'translation_en', 'example'], answer };
const review = { version: QUALITY_VERSION, policy_version: EXPRESSION_SEMANTIC_REVIEW_VERSION, status: 'accepted', approved_proposal: { context: JSON.parse(context), missing: input.missing, answer } };
test('own NAOB definition only, not parent or cross-reference', () => {
  assert.equal(JSON.parse(context).definitions.length, 1);
  const bad = structuredClone(row); bad.raw_sources.glosses[0].naob_form = 'gripe';
  (c => { assert.equal(c.unconfirmed_unit, true); assert.deepEqual(c.definitions, []); assert.deepEqual(c.sources, []); })(JSON.parse(expressionContext(bad))); // C-1201-07: no throw - approximate path without any foreign explanation
  bad.raw_sources.glosses[0].naob_form = row.lemma; bad.raw_sources.glosses[0].type = 'reference';
  (c => { assert.equal(c.unconfirmed_unit, true); assert.deepEqual(c.definitions, []); assert.deepEqual(c.sources, []); })(JSON.parse(expressionContext(bad)));
});
test('Ordbokene requires exact verified subarticle ID', () => {
  const ob = { ...row, raw_sources: { source: 'Ordbokene', source_type: 'sub_article', article_id: 123,
    dictionary_code: 'BM', definition_preview: 'gå imellom', examples: ['hun grep inn'] },
    verification_evidence: { Ordbokene: { status: 'done', whole_unit_match: true, article_id: '123' } } };
  assert.equal(JSON.parse(expressionContext(ob)).sources[0].article_id, '123');
  // C-1117-02 (agreed rule 09.11 / C-1116-03): another sub-article's definition is never used; the unit stays
  // confirmed by Ordbokene, so it goes the "≈" path without any definition
  ob.verification_evidence.Ordbokene.article_id = '999';
  const c = JSON.parse(expressionContext(ob));
  assert.equal(c.no_definition, true);
  assert.deepEqual(c.definitions, []);
  assert.ok(!JSON.stringify(c).includes('gå imellom'));
});
test('missing verdict and rejected review cannot approve data', () => {
  // C-1206-07: a missing verdict still fails closed, as a protocol error of the review answer
  assert.equal(reviewDecisions([input], []).get(0), 'AI_REVIEW_PROTOCOL_ERROR');
  assert.throws(() => expressionEvidence(context, { ...review, status: 'rejected' }, row.id,
    { language_code: 'uk', translation: 'стриматися' }), /REVIEW_REQUIRED/);
});
test('example must include Ukrainian translation', () => {
  assert.equal(sourceSenseError({ ...input, answer: { ...answer, example_translation_ua: '' } }), 'AI_REQUESTED_EXAMPLE_MISSING');
});
test('approval bound to owner and exact content', () => {
  assert.throws(() => expressionEvidence(context, review, 'other', { language_code: 'uk', translation: 'стриматися' }), /REVIEW_REQUIRED/);
  assert.throws(() => expressionEvidence(context, review, row.id, { language_code: 'uk', translation: 'схопитися за це' }), /NOT_REVIEWED/);
  assert.throws(() => expressionEvidence(context, review, row.id,
    { example_text: answer.example_nb, translation_uk: 'Інший переклад' }), /NOT_REVIEWED/);
});
test('unchecked or changed rows stale; approved rows retained', () => {
  const value = { language_code: 'uk' as const, translation: 'стриматися' };
  assert.equal(currentExpressionEvidence(value, row.id), false);
  const saved = { ...value, enrichment_evidence: expressionEvidence(context, review, row.id, value) };
  assert.equal(currentExpressionEvidence(saved, row.id, context), true);
  const changed = { ...JSON.parse(context), definitions: ['Different meaning'] };
  assert.equal(currentExpressionEvidence(saved, row.id, JSON.stringify(changed)), false);
  const oldReview = { ...review, policy_version: 'd10_expression_quality_v4' };
  const stale = { ...value, enrichment_evidence: expressionEvidence(context, oldReview, row.id, value) };
  assert.equal(currentExpressionEvidence(stale, row.id, context), false);
  assert.equal(currentExpressionEvidence(saved, row.id, null), false);
  assert.equal(currentExpressionEvidence({ ...saved, translation: 'схопитися за це' }, row.id), false);
});
test('shared reviewer separates accepted and rejected expressions in one batch', async () => {
  const originalFetch = globalThis.fetch;
  const originalDeno = (globalThis as any).Deno;
  (globalThis as any).Deno = { env: { get: () => 'test-only' } };
  globalThis.fetch = async (_url, request) => {
    const body = JSON.parse(String(request?.body));
    assert.match(body.contents[0].parts[0].text, /whole expressions/);
    return new Response(JSON.stringify({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify([
      { ref: 0, lemma: row.lemma, pos: row.pos, supported: true, translation_supported: true, example_supported: true, target_realized: true, form_supported: true, highlights_supported: true, reason: 'Matches definition',
        uk_scope_supported:true,en_scope_supported:true,uk_well_formed:true,same_selected_sense:true,quality_reason:'', translation_pairs:[{index:0,sense_ref:'',uk_supported:true,uk_well_formed:true,en_supported:true,same_sense:true,reason:''}] /* C-1207-06: the reviewer's pair verdict */ },
      { ref: 1, lemma: row.lemma, pos: row.pos, supported: false, translation_supported: false, example_supported: true, target_realized: true, form_supported: true, highlights_supported: true, reason: 'Literal translation changes meaning' }
    ]) }] } }] }), { status: 200 });
  };
  try {
    const accepted: number[] = [], rejected: number[] = [];
    const decisions = await reviewGenerated([input, { ...input, ref: 1 }],
      (ref) => accepted.push(ref), (ref) => rejected.push(ref));
    assert.equal(decisions.get(0), null);
    assert.equal(decisions.get(1), 'AI_POS_SENSE_REVIEW_REJECTED');
    assert.deepEqual(accepted, [0]); assert.deepEqual(rejected, [1]);
  } finally { globalThis.fetch = originalFetch; (globalThis as any).Deno = originalDeno; }
});

test('explicit NAOB slash variant supplies the same expression, never another phrase', () => {
  const r = { ...row, lemma: 'gi tål', raw_sources: {},
    verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true } },
    naob_reference_glosses: [{ naob_slug: 'tål', expression_lemma: 'ha/gi tål',
      gloss_type: 'direct', gloss_text: 'vise tålmodighet' },
      { naob_slug: 'tål', expression_lemma: 'slå seg til tåls', gloss_type: 'direct', gloss_text: 'wrong' }] };
  assert.deepEqual(JSON.parse(expressionContext(r)).definitions, ['vise tålmodighet']);
});
test('usage context survives without pretending to be a definition', () => {
  const r = { ...row, raw_sources: { glosses: [{ naob_form: row.lemma, type: 'no_gloss',
    slug: 'root', context: 'brukt om et voldsomt inngrep' }] },
    verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true } } };
  const c = JSON.parse(expressionContext(r));
  assert.deepEqual(c.definitions, []);
  assert.equal(c.no_definition, true);
  assert.equal(c.usage_hints[0].text, 'brukt om et voldsomt inngrep');
});

test('initial infinitive marker does not hide the same NAOB expression', () => {
  const r = { ...row, lemma: 'å være glad i', raw_sources: {},
    verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true } },
    naob_reference_glosses: [
      { naob_slug: 'glad', expression_lemma: 'være glad i', gloss_type: 'direct', gloss_text: 'holde av' },
      { naob_slug: 'glad', expression_lemma: 'være glad til', gloss_type: 'direct', gloss_text: 'wrong' }] };
  assert.deepEqual(JSON.parse(expressionContext(r)).definitions, ['holde av']);
});

test('Ordbokene own bound definition reaches an originally NAOB card', () => {
  const r = { ...row, lemma: 'å gripe inn',
    verification_evidence: { Ordbokene: { status: 'done', whole_unit_match: true, article_id: '123' } },
    ordbokene_own_records: [
      { id: 'own', lemma: 'gripe inn', candidate_article_id: 123, candidate_dictionary_code: 'bm',
        parent_article_id: 10, definition_preview: 'gå imellom', examples: ['Hun grep inn.'] },
      { id: 'other', lemma: 'gripe inn', candidate_article_id: 456, candidate_dictionary_code: 'bm',
        definition_preview: 'wrong' }] };
  const c = JSON.parse(expressionContext(r));
  assert.deepEqual(c.definitions, ['gå imellom']);
  assert.deepEqual(c.examples, ['Hun grep inn.']);
  assert.equal(c.sources[0].candidate_id, 'own');
});
test('unconfirmed Ordbokene candidate cannot supply a definition', () => {
  const r = { ...row, raw_sources: {}, ordbokene_own_records: [
    { lemma: row.lemma, candidate_article_id: 123, candidate_dictionary_code: 'bm', definition_preview: 'wrong' }],
    verification_evidence: { NAOB: { status: 'done', whole_unit_match: true, registered_entry: true } } };
  assert.deepEqual(JSON.parse(expressionContext(r)).definitions, []);
});

test('M302b sends the scope check to both expression generation and review', async () => {
  const { generateExpressions, reviewExpressions } = await import('../ai-enrichment-worker/expression-ai.ts');
  const originalFetch = globalThis.fetch;
  const originalDeno = (globalThis as any).Deno;
  const prompts: string[] = [];
  (globalThis as any).Deno = { env: { get: () => 'test-only' } };
  globalThis.fetch = async (_url, request) => {
    prompts.push(JSON.parse(String(request?.body)).input);
    return Response.json({ status: 'completed', output: [{ type: 'message',
      content: [{ type: 'output_text', text: '{"items":[]}' }] }] });
  };
  try {
    const { answer: proposal, ...request } = input;
    await generateExpressions([request]);
    await reviewExpressions([{ ...request, answer: proposal }]);
    assert.equal(prompts.length, 2);
    assert.match(prompts[0], /Generate corrected Norwegian expression/);
    assert.match(prompts[1], /Independently review Norwegian expressions/);
    for (const prompt of prompts) {
      assert.match(prompt, /surrounding sentence changes but the selected sense stays the same/);
      assert.match(prompt, /Preserve the features that distinguish the selected sense/);
      assert.match(prompt, /allow natural grammatical restructuring/);
      assert.match(prompt, /an equivalent renders the sense, not each of them/);   // C-1216-05: replaces the rule of 14.12 (every feature of the gloss)
      assert.match(prompt, /It must keep every feature that DISTINGUISHES the sense/);
      assert.match(prompt, /repair the named error and keep the equivalent short/);
      assert.ok(prompt.includes(row.lemma));
    }
  } finally {
    globalThis.fetch = originalFetch;
    (globalThis as any).Deno = originalDeno;
  }
});

test('guarded G7 publication satisfies a same-job retry only with unchanged displayed pair', () => {
  const partner = { language_code: 'en', source: 'lexin', entry_id: '42', sense_ref: 's1', value: 'stop oneself' };
  const resumedContext = withUsageContext(context, undefined)!;
  const source = { ...JSON.parse(resumedContext), kept_english_translation: partner.value,
    retained_language_basis: { language: 'en', source: 'lexin', entry_id: '42', sense_ref: 's1' } };
  const value = { language_code: 'uk' as const, translation: 'стриматися' };
  const saved = { ...value, id: 't1', source: 'ai_fallback', translation_rank: 1,
    enrichment_evidence: {
      ...expressionEvidence(JSON.stringify(source), { ...review,
        approved_proposal: { ...review.approved_proposal, context: source } }, row.id, value),
      g7_publication: { job_id: 'job1', continuation_id: 'c1' },
    } };
  const shown = [{ language_code: 'uk', translation_id: saved.id, value: saved.translation }, partner];
  assert.equal(currentJobG7Translation(saved, row.id, 'job1', context, shown), false);
  assert.equal(currentJobG7Translation(saved, row.id, 'job1', resumedContext, shown), true);
  const differentUsage = withUsageContext(context, { status: 'no_sentence', reason: 'different' })!;
  assert.equal(currentJobG7Translation(saved, row.id, 'job1', differentUsage, shown), false);
  assert.equal(currentJobG7Translation(saved, row.id, 'job2', resumedContext, shown), false);
  assert.equal(currentJobG7Translation(saved, row.id, 'job1', resumedContext, [shown[0], { ...partner, entry_id: '43' }]), false);
  assert.equal(currentJobG7Translation(saved, row.id, 'job1', resumedContext, [{ ...shown[0], translation_id: 't2' }, partner]), false);
  assert.equal(currentJobG7Translation(saved, row.id, 'job1', JSON.stringify({ ...source, definitions: ['Changed'] }), shown), false);
  assert.equal(currentJobG7Translation({ ...saved, translation: 'інше' }, row.id, 'job1', resumedContext, shown), false);
});
