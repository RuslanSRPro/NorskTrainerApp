import assert from 'node:assert/strict';
import test from 'node:test';
import { enrichmentFailure } from '../_shared/ai-review-outcome.ts';
import { problemDetailText } from '../../../constants/reviewReasons.ts';

test('keeps specific item reasons and never assumes a batch error belongs to this item', () => {
  const failure = enrichmentFailure('expression_ai_fallback', 'no_data', 'ai_review_rejected',
    [{ error: 'AI_POS_SENSE_REVIEW_REJECTED', review_reason: 'The proposed sense is unsupported.' }]);
  assert.equal(failure.reason, 'The proposed sense is unsupported.');
  assert.equal(enrichmentFailure('forms', 'retry', 'ai_item_result_missing', undefined).reason, 'ai_item_result_missing');
  assert.equal(enrichmentFailure('expression_ai_fallback', 'retry', 'continuation_pending',
    ['AI_REVIEW_DEFERRED: claimed - no confirmed claim']).reason, 'AI_REVIEW_DEFERRED: claimed - no confirmed claim');
});

test('report formatter supports AI refusal, source admission and old short details', () => {
  assert.equal(problemDetailText('ai_rejected', 'expression_ai_fallback: ai_review_rejected - Wrong sense', 'ua'), 'Wrong sense');
  assert.equal(problemDetailText('check_incomplete', 'SOURCE_CHECK_INCOMPLETE: NAOB', 'ua'), 'NAOB');
  assert.equal(problemDetailText('not_confirmed', 'EXPRESSION_NOT_VERIFIED', 'ua'), 'EXPRESSION_NOT_VERIFIED');
  assert.equal(problemDetailText('not_confirmed', '{"internal":true}', 'ua'), null);
});
