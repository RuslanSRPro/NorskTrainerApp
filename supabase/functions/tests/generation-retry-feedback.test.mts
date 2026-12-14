import assert from 'node:assert/strict';
import test from 'node:test';
import { generationInputs } from '../ai-enrichment-worker/index.ts';
import { homographRetryFeedback, sameAsSibling } from '../ai-enrichment-worker/homograph-translation-guard.ts';

test('homograph retry names the failed check in the request', () => {
  const clash = sameAsSibling({ uk: ['метушня'], en: ['commotion'] },
    [{ id: 'other', label: 'card II', uk: ['управління'], en: ['control'] }]);
  const item = { candidate: { kind: 'lexeme', lemma: 'styr', pos: 'noun', selectedContext: '{}',
    retryReason: homographRetryFeedback(clash) }, missing: ['translation_ua','translation_en'],
    existingEnglishTranslation: null } as Parameters<typeof generationInputs>[0][number];
  assert.equal(generationInputs([item], 0)[0].previous_rejection, undefined);
  const feedback = generationInputs([item], 1)[0].previous_rejection!;
  assert.match(feedback, /uk: «метушня».*clarification/);
  assert.match(feedback, /en: «commotion».*clarification/);
});

test('expression retry retains both the current refusal and the earlier G7 reason', () => {
  const item = { candidate: { kind: 'expression', lemma: 'som et tent lys', pos: 'expression', selectedContext: '{}',
    g7Old: { reason: 'Sitting is outside the selected sense.' },
    qualityDiagnostic: { reason: 'Directly behind is outside the selected sense.' } },
    missing: ['translation_ua','translation_en','example'],
    existingEnglishTranslation: null } as Parameters<typeof generationInputs>[0][number];
  assert.match(generationInputs([item], 1)[0].previous_rejection!, /Directly behind.*Sitting/);
  const exampleOnly = { ...item, missing: ['example'] };
  assert.doesNotMatch(generationInputs([exampleOnly], 1)[0].previous_rejection!, /Sitting/);
});
