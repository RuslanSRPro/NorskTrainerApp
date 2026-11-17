// D10 17.11.2026 (C-1117-04, main-sense package step A, agreed): where a word stood in the analysed text, for the
// AI to choose the sense of THIS occurrence. Built at ingestion from the job text and the item's token position
// (the same tokenize() as the item positions), kept in result_summary.usage_context and sent to the AI.
//   status 'sentence'    - sentence (as written), the target token(s), their index inside the sentence and the
//                          occurrence id (global token position: a repeated word keeps its own occurrence);
//   status 'no_sentence' - recorded explicitly: single word, word list, a generated candidate, or positions that do
//                          not map onto the text.
// Pure function, no imports except the shared tokenizer.
import { tokenize } from './nlp/normalize.ts';

export type UsageContext =
  | { status: 'sentence'; sentence: string; target: string; token_index: number; token_count: number; occurrence: string }
  | { status: 'no_sentence'; reason: 'single_word' | 'word_list' | 'generated_candidate' | 'position_unmapped' };

export function usageContextOf(text: string, tokenStart: number, tokenEnd: number, wordList: boolean): UsageContext {
  if (wordList) return { status: 'no_sentence', reason: 'word_list' };
  const total = tokenize(text).length;
  if (!Number.isInteger(tokenStart) || tokenStart < 0 || tokenStart >= total) {
    return { status: 'no_sentence', reason: tokenStart >= total ? 'generated_candidate' : 'position_unmapped' };
  }
  if (total < 2) return { status: 'no_sentence', reason: 'single_word' };
  const sentences = String(text).split(/(?<=[.!?\u2026])\s+|\r?\n+/).filter((s) => s.trim());
  let offset = 0;
  for (const sentence of sentences) {
    const tokens = tokenize(sentence);
    if (tokenStart < offset + tokens.length) {
      const local = tokenStart - offset;
      const end = Math.min(Math.max(tokenEnd, tokenStart), offset + tokens.length - 1) - offset;
      if (tokens.length < 2) return { status: 'no_sentence', reason: 'single_word' };
      return { status: 'sentence', sentence: sentence.trim().slice(0, 400), target: tokens.slice(local, end + 1).join(' '),
        token_index: local, token_count: end - local + 1, occurrence: `t${tokenStart}` };
    }
    offset += tokens.length;
  }
  return { status: 'no_sentence', reason: 'position_unmapped' };
}
