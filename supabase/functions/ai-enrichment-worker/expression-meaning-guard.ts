// C-1201-05 (agreed 01.12.2026): the meaning of an expression of the article must never become the translation of the
// word alone. The rule is in both prompts (APPROXIMATE_PATH_RULE, SUB_ARTICLE_USAGE_RULE) and was broken anyway by the
// generator and the reviewer (frisk noun, job 087f2713: "begynne på ny frisk" -> "новий початок"). This is the code
// check behind the prompts. It applies only to a word card without its own explanation (empty definitions): there the
// expression's sentence is the only usage the model sees and the risk is real. A card with its own senses is untouched.
// The signal is deterministic: the Norwegian example (or a highlighted part of it) contains an expression from
// usage_in_expressions. An expression that is only the lemma with a reflexive pronoun ("bare seg") is the word's own
// reflexive use, not another unit, and does not trigger the check (bare verb: «hun kunne ikke bare seg for å le»).
import { unitSpellings } from '../_shared/expression-variants.ts';

export const EXPRESSION_MEANING_AS_WORD = 'AI_EXPRESSION_MEANING_AS_WORD';
export const EXPRESSION_MEANING_AS_WORD_REASON = 'The example uses a fixed expression of the article (usage_in_expressions) ' +
  'instead of the word alone, so the answer gives the expression\'s meaning as the word\'s meaning. Give a meaning and an ' +
  'example of the word itself as this part of speech without that expression, or refuse with NO_OWN_MEANING_FOR_POS.';

const REFLEXIVE = new Set(['seg', 'sig', 'meg', 'deg', 'oss', 'dere']);

export function normalizedWords(text: unknown): string {
  return String(text ?? '').normalize('NFC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

function ownReflexiveUse(expression: string, lemma: string): boolean {
  const lemmaWords = normalizedWords(lemma).replace(/^å /, '').split(' ').filter(Boolean);
  const rest = normalizedWords(expression).split(' ').filter((w) => w && !lemmaWords.includes(w));
  return rest.length > 0 && rest.every((w) => REFLEXIVE.has(w));
}

/** The expression of usage_in_expressions that the example reuses, or null. */
export function reusedExpression(source: any, answer: any, lemma: string): string | null {
  if (!source || source.pos === 'expression' || source.basis === 'expression') return null;
  if (!Array.isArray(source.definitions) || source.definitions.length > 0) return null;
  const usage = Array.isArray(source.usage_in_expressions) ? source.usage_in_expressions : [];
  if (!usage.length) return null;
  const texts = [answer?.example_nb, ...(Array.isArray(answer?.example_highlights_nb) ? answer.example_highlights_nb : [])]
    .map((x) => ` ${normalizedWords(x)} `).filter((x) => x.trim());
  if (!texts.length) return null;
  for (const u of usage) {
    const expression = String(u?.expression ?? '').trim();
    if (!expression || ownReflexiveUse(expression, lemma)) continue;
    // C-1206-05: the same spellings as the card identity (unitSpellings)
    for (const spelling of unitSpellings(expression).spellings) {
      const words = normalizedWords(spelling);
      if (words.split(' ').length < 2) continue;
      if (texts.some((t) => t.includes(` ${words} `))) return expression;
    }
  }
  return null;
}
