import { basePos } from '../supabase/functions/_shared/part-of-speech';

export const REFERENCE_POS_REASON = 'function_word_pos_reference';
const REFERENCE_POS = new Set(['subjunction', 'conjunction', 'preposition', 'determiner', 'pronoun', 'numeral']);

// This is a per-user opt-in, not permission to train hidden, duplicate or otherwise excluded cards.
export function canTrainCard(card: any, includeReference = false): boolean {
  if (card?.is_learning_lexeme !== false) return true;
  return includeReference && REFERENCE_POS.has(basePos(card?.pos) ?? '') &&
    card?.dictionary_status === 'active' && card?.dictionary_exclusion_reason === REFERENCE_POS_REASON;
}

export function trainingAdmissionFilter(includeReference = false): string {
  return includeReference
    ? `is_learning_lexeme.eq.true,and(dictionary_exclusion_reason.eq.${REFERENCE_POS_REASON},dictionary_status.eq.active,pos.in.(subjunction,conjunction,preposition,determiner,pronoun,numeral))`
    : 'is_learning_lexeme.eq.true';
}
