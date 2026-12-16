// C-1216-23 (16.12.2026): the same article downloaded again is the same context; a changed article is not.
// node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import test from 'node:test';
import assert from 'node:assert/strict';
import { carriedTranslationState, withCardTranslation, LEXIN_AI_TRANSLATION_VERSION as V } from '../_shared/lexin-ai-translation-carry.ts';

// the shape stored in Production for genser (control run 519a8538): the word forms carry the download time
const context = (fetched: string, forms = ['genser', 'genseren'], uk = 'светр') => withCardTranslation(JSON.stringify({
  pos: 'noun', lemma: 'genser', senses: [{ definition: 'strikket plagg', examples: ['en høyhalset genser'] }],
  morphology: { status: 'available', complete: true, article_id: '19484', fetched_at: fetched,
    forms: forms.map((value) => ({ form_key: 'x', value })) },
  sources: [{ anchor_id: '1', source_fetched_at: fetched, source_html_sha256: 'abc' }],
}), uk, 'sweater');
const carried = (seen: string) => ({ ai_translation: { version: V, carried_over_at: '2026-12-16T21:00:18Z',
  review: { approved_proposal: { context: JSON.parse(seen) } } } });
const first = '2026-12-16T19:59:46.10229+00:00', second = '2026-12-16T20:59:46.10229+00:00';

test('the article was downloaded again without a change: nothing to review again', () => {
  assert.equal(carriedTranslationState(carried(context(first)), context(second)), 'same_context');
});
test('a real change is still reviewed again: word forms, source text, card translation', () => {
  assert.equal(carriedTranslationState(carried(context(first)), context(second, ['genser'])), 'context_changed');
  assert.equal(carriedTranslationState(carried(context(first)), context(second).replace('"abc"', '"abd"')), 'context_changed');
  assert.equal(carriedTranslationState(carried(context(first)), context(second, undefined, 'пуловер')), 'context_changed');
});
