// D10 15.10.2026 (agreed, step B): part of speech of a source hit.
// Every source answer gets an additive "pos_scope": which parts of speech the
// source shows for the word, and whether the card's part of speech is among
// them. Old fields (found, quality, registered_entry...) are unchanged; the
// server tier reads pos_scope.
//   match          the source shows the word with the card's part of speech
//   mismatch       the source shows the word, but only with other parts of speech
//   unknown        the source has the word but shows no part of speech
//   not_applicable no card part of speech (expression, or POS not passed)

import type { SourceLookupResult } from './shared.ts';

export type PosMatch = 'match' | 'mismatch' | 'unknown' | 'not_applicable';

export type PosScope = {
  requested_pos: string | null;
  found_pos: string[];
  pos_match: PosMatch;
  pos_basis: string | null;
};

export type PosScopedLookup = SourceLookupResult & { pos_scope?: PosScope };

// C-1116-14 (step 3b): the table of part-of-speech names is the shared one (_shared/part-of-speech.ts),
// the same for the app, verification, the AI source cascade and the Lexin worker.
import { basePos } from '../../_shared/part-of-speech.ts';
export { basePos };

const NOT_APPLICABLE = new Set(['expression', 'phrase', 'idiom', 'uttrykk', 'fast uttrykk', 'phrasal_verb']);

export function isPosNotApplicable(value: unknown): boolean {
  const raw = String(value ?? '').toLowerCase().trim();
  return !raw || NOT_APPLICABLE.has(raw) || raw.startsWith('expression');
}

export function posScope(requested: unknown, found: Iterable<string>, basis: string | null): PosScope {
  const foundPos = [...new Set([...found].map(basePos).filter((p): p is string => Boolean(p)))];
  const requestedPos = isPosNotApplicable(requested) ? null : basePos(requested);
  const pos_match: PosMatch = !requestedPos
    ? 'not_applicable'
    : foundPos.length === 0
      ? 'unknown'
      : foundPos.includes(requestedPos) ? 'match' : 'mismatch';
  return { requested_pos: requestedPos, found_pos: foundPos, pos_match, pos_basis: foundPos.length ? basis : null };
}

export function withPosScope<T extends SourceLookupResult>(result: T, scope: PosScope | null): T & { pos_scope?: PosScope } {
  return scope ? { ...result, pos_scope: scope } : result;
}

// NAOB headings and search listings, Lexin categories: Norwegian POS words.
export const NORWEGIAN_POS_PATTERN =
  'substantiv|verb|adjektiv|adverb|preposisjon|pronomen|konjunksjon|subjunksjon|interjeksjon|determinativ|tallord|egennavn|artikkel';
