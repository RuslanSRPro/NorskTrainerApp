// D10 16.11.2026 (C-1116-10, agreed): ONE table of part-of-speech names for
// the app and (C-1116-14, step 3b) the server: verification pos-scope, the AI
// source cascade (Lexin / Wiktionary / NAOB excerpts) and the Lexin worker. Cards store an exact value
// (noun, verb, adverb...); the app used to search substrings, and
// 'adverb'.includes('verb') made the adverb lyse a verb ("å lyse", verb forms
// in training); 'pronoun'.includes('noun') made pronouns nouns.
// The table is the same as verification/adapters/pos-scope.ts (POS_WORDS,
// basePos); test-part-of-speech.ts checks that both give the same result.
// No imports: the app and the Edge Functions both load this file.

const POS_WORDS: Record<string, string> = {
  noun: 'noun', substantiv: 'noun', subst: 'noun',
  verb: 'verb',
  adjective: 'adjective', adjektiv: 'adjective', adj: 'adjective',
  adverb: 'adverb', adv: 'adverb',
  preposition: 'preposition', preposisjon: 'preposition', prep: 'preposition',
  pronoun: 'pronoun', pronomen: 'pronoun', pron: 'pronoun',
  conjunction: 'conjunction', konjunksjon: 'conjunction', konj: 'conjunction',
  subjunction: 'subjunction', subjunksjon: 'subjunction', subj: 'subjunction',
  interjection: 'interjection', interjeksjon: 'interjection', interj: 'interjection',
  determiner: 'determiner', determinativ: 'determiner', det: 'determiner',
  numeral: 'numeral', tallord: 'numeral', number: 'numeral',
  'proper noun': 'proper_noun', proper_noun: 'proper_noun', egennavn: 'proper_noun',
  article: 'article', artikkel: 'article',
  particle: 'particle', partikkel: 'particle',
  // C-1116-14: Ukrainian names (Lexin interface), moved from the Lexin worker's own table
  'дієслово': 'verb', 'іменник': 'noun', 'прикметник': 'adjective', 'прислівник': 'adverb',
  'прийменник': 'preposition', 'займенник': 'pronoun', 'сполучник': 'conjunction', 'вигук': 'interjection',
  'числівник': 'numeral',
};

// C-1116-14: base POS -> its Norwegian name (NAOB headings, Lexin E-kat, Wiktionary sections; text labels)
export const NORWEGIAN_POS_NAME: Record<string, string> = {
  noun: 'substantiv', verb: 'verb', adjective: 'adjektiv', adverb: 'adverb', preposition: 'preposisjon',
  pronoun: 'pronomen', conjunction: 'konjunksjon', subjunction: 'subjunksjon', interjection: 'interjeksjon',
  determiner: 'determinativ', numeral: 'tallord', article: 'artikkel', particle: 'partikkel', proper_noun: 'egennavn',
};

// noun_masculine -> noun, "Substantiv" -> noun, "subst." -> noun; null if unknown.
// Exact words and the first whole token only, never a substring.
export function basePos(value: unknown): string | null {
  const raw = String(value ?? '').normalize('NFC').toLowerCase().replace(/[.:;,]+$/g, '').replace(/\s+/g, ' ').trim();
  if (!raw) return null;
  if (POS_WORDS[raw]) return POS_WORDS[raw];
  const head = raw.split(/[_\s-]/)[0];
  return POS_WORDS[head] ?? null;
}

// C-1116-14: the same table, any whole word of the label ("uregelrett verb" -> verb); the Lexin worker
// matched this way before. Whole words only, never a substring.
export function basePosAnyToken(value: unknown): string | null {
  const first = basePos(value);
  if (first) return first;
  const raw = String(value ?? '').normalize('NFC').toLowerCase();
  for (const token of raw.split(/[^\p{L}]+/u).filter(Boolean)) if (POS_WORDS[token]) return POS_WORDS[token];
  return null;
}

// The card's part of speech: 'expression', an exact base POS, or null
// (unknown: no infinitive marker, no verb or noun forms are guessed).
// pos is the card's own value; category/type are read only when pos is empty
// or not recognised (older objects carry noun_masculine there).
export function cardPos(word: { pos?: unknown; category?: unknown; type?: unknown } | null | undefined): string | null {
  for (const value of [word?.pos, word?.category, word?.type]) {
    const raw = String(value ?? '').toLowerCase().trim();
    if (!raw) continue;
    if (raw === 'expression' || raw.startsWith('expression')) return 'expression';
    const pos = basePos(raw);
    if (pos) return pos;
  }
  return null;
}
