// C-1207-11 (decided 08.12.2026, class 2): the reason of the G7 refusal reaches the generation; a translation refused once
// for this card / basis / senses in this job is not accepted by another review; an example or highlight refusal does not
// block a good translation.
// Run: node --experimental-transform-types --test supabase/functions/tests/c1207-11-refused-translations.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { g7FeedbackFor, repeatedRefusedTranslation, repeatedRefusalDecision }
  from '../ai-enrichment-worker/refused-translations.ts';
import { continuationStore } from '../ai-enrichment-worker/review-continuation.ts';
import { repeatedRefusal } from '../ai-enrichment-worker/review-continuation-flow.ts';

const refused = { id: 'c1', path: 'g7', refusal_code: 'AI_POS_SENSE_REVIEW_REJECTED', translation_ua: ['сильне відмінювання'],
  translation_en: ['strong inflection'], sense_refs: ['ordbokene:105467:5ca89aae'],
  review_evidence: { reason: 'TRANSLATION_QUALITY_FAILED: uk_well_formed — use «сильне дієвідмінювання».' } };
const answer = (over: Record<string, unknown> = {}) => ({ translation_ua: ['сильне відмінювання'], translation_en: ['strong inflection'],
  sense_refs: ['ordbokene:105467:5ca89aae'], example_nb: 'Verbet har sterk bøyning.', ...over });

test('the same translations and senses repeat a refusal; the example does not matter', () => {
  assert.equal(repeatedRefusedTranslation(answer(), [refused])?.id, 'c1');
  assert.equal(repeatedRefusedTranslation(answer({ example_nb: 'Helt annen setning.' }), [refused])?.id, 'c1');
  assert.equal(repeatedRefusedTranslation(answer({ translation_ua: ['  Сильне   Відмінювання '] }), [refused])?.id, 'c1');
});

test('another translation, another sense or nothing refused: no repeat', () => {
  assert.equal(repeatedRefusedTranslation(answer({ translation_ua: ['сильне дієвідмінювання'] }), [refused]), null);
  assert.equal(repeatedRefusedTranslation(answer({ translation_en: ['strong conjugation'] }), [refused]), null);
  assert.equal(repeatedRefusedTranslation(answer({ sense_refs: ['ordbokene:105467:43450dd5'] }), [refused]), null);
  assert.equal(repeatedRefusedTranslation(answer(), []), null);
  assert.equal(repeatedRefusedTranslation({ example_nb: 'x' }, [refused]), null);   // an example-only answer has no translation
});

test('the repeat gets the refusal it already has, with the reason and the pointer to the earlier row', () => {
  const d = repeatedRefusalDecision(refused);
  assert.equal(d.code, 'AI_POS_SENSE_REVIEW_REJECTED');
  const e = d.evidence as any;
  assert.deepEqual(e.repeat_of_refused_translation, { continuation_id: 'c1', path: 'g7' });
  assert.match(e.reason, /^REPEATED_REFUSED_TRANSLATION/);
  assert.match(e.reason, /дієвідмінювання/);
});

test('g7 feedback names the refused translations and the reason; nothing to say -> null', () => {
  const f = g7FeedbackFor({ rows: [{ language_code: 'uk', translation: 'сильне відмінювання' }, { language_code: 'en', translation: 'strong inflection' }],
    reason: 'use «сильне дієвідмінювання»' });
  assert.match(f!, /сильне відмінювання/);
  assert.match(f!, /strong inflection/);
  assert.match(f!, /дієвідмінювання/);
  assert.match(f!, /Do not return a refused translation again/);
  assert.equal(g7FeedbackFor(undefined), null);
  assert.equal(g7FeedbackFor({ rows: [], reason: '' }), null);
});

test('the store lists refused translations of this job, card, basis and rules version (database does the filter)', async () => {
  const calls: Array<{ name: string; args: any }> = [];
  const store = continuationStore(async (name, args) => { calls.push({ name, args }); return { data: [refused], error: null }; });
  const c = { jobId: 'job-1', kind: 'expression', id: 'e1', selectedContext: JSON.stringify({ lemma: 'sterk bøyning', definitions: ['x'] }) };
  const hit = await repeatedRefusal(store, c, ['translation_ua', 'translation_en', 'example'], answer());
  assert.equal(hit?.code, 'AI_POS_SENSE_REVIEW_REJECTED');
  assert.equal(calls[0].name, 'd10_ai_review_refused_translations_v1');
  assert.equal(calls[0].args.p_job_id, 'job-1');
  assert.equal(calls[0].args.p_entity_id, 'e1');
  assert.match(calls[0].args.p_context_sha, /^[0-9a-f]{64}$/);
  assert.ok(calls[0].args.p_policy);
  // a different translation is not a repeat
  assert.equal(await repeatedRefusal(store, c, ['translation_ua', 'translation_en'], answer({ translation_ua: ['сильне дієвідмінювання'] })), null);
});

test('a database error is an error, never "no refusal" silently', async () => {
  const store = continuationStore(async () => ({ data: null, error: { message: 'boom' } }));
  await assert.rejects(() => repeatedRefusal(store, { jobId: 'j', kind: 'expression', id: 'e', selectedContext: '{}' }, ['example'], answer()), /boom/);
});
