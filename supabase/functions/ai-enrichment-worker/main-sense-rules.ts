// C-1117-19 (main-sense package, part 2, agreed 17.11.2026): one place for the switch and the MAIN SENSE rule texts
// of the generation prompts (words, expressions) and of the review.
export const MAIN_SENSE_BY_SENTENCE_ENABLED = false;

// C-1117-19: the MAIN SENSE rule of the generation prompts (words, expressions) and of the review, by the flag above
const MAIN_SENSE_RULE_WORD_SENTENCE = `MAIN SENSE (C-1117-05): when the card's own basis (context.senses of its article, or the records of context.basis_source) has several senses, sense_refs[0] is the MAIN sense of this card and the first translation renders it. Choose it by context.usage (the sentence of THIS occurrence) when that sentence distinguishes the senses, and quote the deciding fragment of that sentence in main_sense_evidence; otherwise keep context.previous_main_sense if given; otherwise, for a numbered Ordbokene / NAOB article, take its first ordinary sense (skip senses marked obsolete, dialectal, specialist and the like). Records of other sources are hints only: never name them in sense_refs. If nothing justifies a main sense, return empty translations.`;
const MAIN_SENSE_RULE_WORD_CARD = `MAIN SENSE (C-1117-19): when the card's own basis (context.senses of its article, or the records of context.basis_source) has several senses, sense_refs[0] is the MAIN sense of this card and the first translation renders it. The main sense belongs to the CARD, not to one occurrence: context.usage (the sentence) never decides it and main_sense_evidence stays empty. Keep context.previous_main_sense if given; otherwise take the first ordinary sense of the basis in its order (a numbered Ordbokene / NAOB article; for Lexin records the first one that has a Lexin uk translation); skip senses marked obsolete, dialectal, specialist and the like. Records of other sources are hints only: never name them in sense_refs. If nothing justifies a main sense, return empty translations.`;
export const MAIN_SENSE_RULE_WORD = MAIN_SENSE_BY_SENTENCE_ENABLED ? MAIN_SENSE_RULE_WORD_SENTENCE : MAIN_SENSE_RULE_WORD_CARD;

const MAIN_SENSE_RULE_EXPRESSION_SENTENCE = `MAIN SENSE (C-1117-05): with several senses, the first translation renders the main sense of this occurrence: choose
it by context.usage (the sentence) and quote the deciding fragment in main_sense_evidence; otherwise keep
context.previous_main_sense; if nothing justifies a main sense, return empty translations.`;
const MAIN_SENSE_RULE_EXPRESSION_CARD = `MAIN SENSE (C-1117-19): with several senses, the first translation renders the main sense of the EXPRESSION, not of
one occurrence: context.usage (the sentence) never decides it and main_sense_evidence stays empty. Keep
context.previous_main_sense if given; otherwise take the first sense in the given order; if nothing justifies a main
sense, return empty translations.`;
export const MAIN_SENSE_RULE_EXPRESSION = MAIN_SENSE_BY_SENTENCE_ENABLED ? MAIN_SENSE_RULE_EXPRESSION_SENTENCE : MAIN_SENSE_RULE_EXPRESSION_CARD;

const MAIN_SENSE_RULE_REVIEW_SENTENCE = `MAIN SENSE (C-1117-05): sense_refs[0] is the card's main sense and the first translation renders it. When
answer.main_sense_evidence quotes a fragment of context.usage.sentence, check that this fragment really selects that
sense in THIS sentence; if the sentence does not distinguish the senses, the fragment is no proof.`;
const MAIN_SENSE_RULE_REVIEW_CARD = `MAIN SENSE (C-1117-19): sense_refs[0] is the card's main sense and the first translation renders it. The main sense
belongs to the card, not to one occurrence: the sentence in context.usage does not decide it and is no reason to
reject a translation of the main sense. Check that the first translation renders the sense named in sense_refs[0].`;
export const MAIN_SENSE_RULE_REVIEW = MAIN_SENSE_BY_SENTENCE_ENABLED ? MAIN_SENSE_RULE_REVIEW_SENTENCE : MAIN_SENSE_RULE_REVIEW_CARD;

// C-1119-01 (agreed 19.11.2026): the old second highlight paragraph of the review prompt ("separate discontinuous parts")
// made the reviewer split adjacent words; the «lyse noen hjem» sample was copied for the lemma «lyse noen». Now the rule
// alone, with samples that state (2) splitting is an error, (3) a noe slot may be an å-phrase, (6) samples are not examples.
// C-1117-35 (agreed 18.11.2026): ONE highlight rule for generating and for reviewing an example (before, the two
// prompts differed and 12 examples of one job were refused: «prisene» of «sette ned» highlighted / «kollegene» of
// «sette opp mot hverandre» not highlighted).
export const HIGHLIGHT_RULE = `HIGHLIGHT RULE (C-1117-35 / C-1119-01, the same for generating and reviewing): the highlights mark exactly the words of the lemma as realized in the sentence. (1) Every word of the lemma is highlighted in its inflected form: verb, particle, preposition, fixed noun, adjective, article or possessive of the lemma, «ikke», «og» and other small words of the lemma, the chosen word of a [a|b] alternative, an optional (…) word when the sentence uses it, and «seg» in its form (meg, deg, seg, oss ...). (2) Words of the lemma that stand next to each other in the sentence form ONE fragment; separate fragments only where other words stand between them. Splitting adjacent words of the lemma is an error («sette ut» in «Hun satte ut et rykte»: «satte ut»). (3) A noen / noe placeholder of the lemma is highlighted with the word or phrase that fills it in the sentence, as its own fragment: a pronoun, a noun phrase, or for noe also an infinitive phrase with «å» («ta noen på fersk gjerning» in «Politiet tok ham på fersk gjerning»: «tok», «ham», «på fersk gjerning»). (4) Nothing else is highlighted: an object, complement, adverbial or article that has no placeholder in the lemma is never highlighted, even when the expression is often used with it («sette ned» in «De satte ned prisene»: «satte ned», not «prisene»; «sette opp mot hverandre» in «Han satte kollegene opp mot hverandre»: «satte», «opp mot hverandre», not «kollegene»). (5) The Ukrainian highlights follow the same rule for the Ukrainian equivalent and the words that fill its slots. (6) The sentences in this rule only illustrate it: never reuse them as the example of another lemma.`;
