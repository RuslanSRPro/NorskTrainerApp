import { sameJson } from '../_shared/canonical-json.ts';
// C-1216-05 (decided 16.12.2026): the translation of a NAOB / Ordbøkene sense is a short natural equivalent, the explanation
// stays the explanation. The rule of 14.12 (1e67c35) asked for every feature of the gloss: «домінувати на ринку» was refused
// and the gloss itself was translated instead (beherske markedet). One text for the generators and the reviewers.
export const SHORT_EQUIVALENT_RULE = `SHORT EQUIVALENT: a translation is what a bilingual dictionary prints as the equivalent: short, natural, usable
in a sentence in place of the Norwegian unit. It is not a translation of the explanation. An explanation also says how, why, by
what means or with what typical result; the equivalent MAY leave such detail out (kaste inn håndkleet: «здатися», not
«припинити боротьбу, бо перемогти неможливо»).
It must keep every feature that DISTINGUISHES the sense: one without which the equivalent would rather name another sense of the
same headword, a neighbouring meaning or the opposite. Leaving out such a feature is an error: name the feature and the meaning
the equivalent then has instead. Leaving out a detail that only explains is NOT an error and is never a reason to refuse.
It must not add anything: an action, posture, participant, cause, result or limitation the sense does not have is an error, also
when the example sentence contains it.
An equivalent that retells the explanation (joins several of its features or alternatives, reads like a definition) is an error of
form: refuse it and say what short equivalent is expected. A short clarification in parentheses is fine where the card needs it.`;
// C-1216-06: the live check of C-1216-05 still refused «домінувати на ринку» 2 of 2: the reviewer took every word of the
// explanation for a distinguishing feature («general market dominance, not the ability to set prices») and at the same time
// named «dominate the market» as the short equivalent it expected. So it names its expected equivalents FIRST, and compares the
// proposal with the Norwegian unit, never with the wording of the explanation.
export const LOST_FEATURE_TEST = `HOW TO JUDGE A LOST FEATURE. First fill expected_equivalents, before judging the proposal: one or two short
equivalents a bilingual dictionary would print for the Norwegian unit itself in the selected sense, for every requested
language ("" when no translation is requested). Choose them from the unit and its sense, not from the proposal.
Then compare the proposal with the Norwegian UNIT, not with the wording of its explanation. An explanation is always longer and
more exact than the unit it explains: an equivalent that says less than the explanation, or sounds more general than it, has
lost nothing as long as it names the same thing as the unit does.
A feature is lost only when the proposal normally names something ELSE than the unit: another act, state or thing, or a wider
class (a kind of tree rendered as «дерево»). Then quality_reason names that other meaning. «Too general», «omits the detail» or
«does not state» something of the explanation, with no other meaning named, is not a reason.
A proposal that is one of expected_equivalents or a synonym of it passes uk_scope_supported / en_scope_supported, and
translation_pairs says the same. An addition stays an error whatever the expected equivalents are.
added_content (second, also before the verdicts): quote every word of the requested translations that says something neither the
Norwegian unit nor the explanation of the selected sense says - an action, posture, participant, cause, result, time or
limitation. "" when there is none. Check it against the explanation word by word and also against your own
expected_equivalents: they may add something too. Length, wordiness and repeating the explanation are not added content.`;
// C-1218-02 (audit C1218_01, 17.12.2026): what the instructions did not say. One text for the generators and the reviewers, no
// cards of the audit in it.
export const CONTENT_RULES_VERSION = 'C-1218-03';
// the explanation «la (x, y) ...» was rendered as something the unit does itself, and a word of the explanation with two
// meanings was taken in the meaning its neighbours exclude; the reviewer expected the same wrong equivalent
export const EXPLANATION_READING_RULE = `READING THE EXPLANATION: first establish from it WHO acts and ON WHAT.
Words in parentheses next to the verb of an explanation («la (a, b) falle», «gjøre (noen) glad») are typical objects or
participants of the unit, not its subject. An explanation with «la», «få ... til å», «gjøre ...» or with an object describes an
action ON something: the unit takes that object, and its equivalent must take one too («let ... fall», never «fall»). An explanation without
an object describes what the subject itself does or undergoes. Transitive and intransitive are different meanings.
A word of the explanation that has several meanings is read in the one that fits its neighbours in the same explanation.
`;
export const EXAMPLE_SENTENCE_RULE = `EXAMPLE AND ITS TRANSLATION: the Norwegian example uses the unit in the selected sense (with two senses: that of
the FIRST translation), with the same roles (who acts, on what) as the explanation. An example of another sense of the same headword is wrong, also when
it is a correct sentence and also when it comes from the same article.
The Ukrainian sentence is checked word by word against the Norwegian one, not only at the highlighted word: every content word
keeps the meaning it has in THIS sentence. A Ukrainian word that names another thing than the Norwegian word does here is an
error of the example translation, also when the studied word itself is right; so is a degree, cause, person or fact that the Norwegian
sentence does not state. Natural changes of grammar and word order are fine.
`;
export const GENERATE_WORDING_RULE = `ONE WORDING: write the Ukrainian example sentence first in natural language, then look at the word
that renders the unit in it. If that word differs from your translation_ua and is itself a short dictionary equivalent of the
selected sense, it is the better translation: return it. An inflected form, an aspect pair or a natural collocation is no difference.
`;
export const EXAMPLE_WORDING_NOTE = `EXAMPLE WORDING: an input with example_wording shows that the Ukrainian example renders the unit by another word
than the card translation. The difference alone is NOT an error: synonyms, collocations and changes of grammar are fine. Decide by the
Norwegian explanation: (1) both words name the selected sense - accept; (2) one of them names something else (another sound, act,
thing or sense) - that part is wrong: the translation, or the example; (3) the card translation only retells the explanation and
the word of the example is the short equivalent - the translation is retold (refusal_kind "retold"), name that word as expected.
`;
// C-1218-03: what the form alone does not prove is asked, not refused
export const PART_OF_SPEECH_NOTE = `PART OF SPEECH: an input with part_of_speech_question has a translation whose form does not show the part of
speech of the card. The form alone is NOT an error: a phrase («без грошей»), a predicative word or an indeclinable one can be the natural
equivalent. Decide whether it can stand where the Norwegian word stands; if it names a thing, an action or a manner instead, uk_well_formed is false.
`;
export const WIDE_HIGHLIGHT_NOTE = `WIDE HIGHLIGHT: highlight_question lists fragments that hold more words than the target. Extra words are fine only when
they belong to the form of the target (auxiliary, reflexive, particle, infinitive mark) or both languages can express it only together. An object,
subject or adverb inside the fragment is a wrong highlight: the highlight verdict is false, the sentence itself is judged separately.
`;
// Shared criteria for the independent word and expression reviewers.
export const TRANSLATION_QUALITY_RULE = `Assess these criteria separately before deciding whether a translation is supported.
uk_scope_supported and en_scope_supported: when own definitions are supplied (including definitions inside source records),
compare each requested equivalent with its selected source sense. The no_article label alone never waives those definitions.
When the permitted approximate context has no own explanation (no_definition, or a confirmed entry explicitly without an explanation),
use a reliably known ordinary meaning of the exact lemma and requested part of speech. Missing definitions alone
are not a failed scope check. Do not demand a dictionary quotation on this path. If no reliable meaning is known,
reject that meaning honestly. Whole-unit usage-only evidence remains limited to the supplied exact contexts.
Reject an added subtype, participant, cause, result, intensity or restriction unsupported by the applicable basis.
${SHORT_EQUIVALENT_RULE}
${LOST_FEATURE_TEST}
A lost distinguishing feature or an addition fails uk_scope_supported / en_scope_supported; a retold explanation fails
uk_well_formed (English: en_scope_supported).
A conventional equivalent may use different grammar, but it must not replace a general category with one specific member.
The proposed other-language translation, example and previous AI notes do not establish the source meaning.
uk_well_formed: the requested Ukrainian equivalent is idiomatic, grammatical and usable as a learner-dictionary entry.
Check Ukrainian independently of how understandable the English is. Reject an understandable but unnatural calque.
For single words use the correct citation form; for expressions, an idiomatic phrase or complete speech act is valid.
An equivalent of an expression cited with an infinitive verb is an infinitive too («вийти з-під контролю», never «вийшов …» / «вийшло …»).
same_selected_sense: the requested Ukrainian/English equivalents and any retained other-language equivalent refer to the
same chosen sense, with the same participants; one of them leaving out an explanatory detail is no difference of sense. Natural synonymous wording is allowed.
Set criteria for unrequested translations to true. If only one language is available, same_selected_sense is true.
Do not use a bad example or a highlight issue to reject an independently correct translation.
quality_reason names every failed criterion and the concrete unsupported detail, grammatical issue or sense conflict.
Leave quality_reason empty when these criteria pass.
refusal_kind: none - the requested translations pass; meaning - something is added, a distinguishing feature is lost or
another sense is named, in any requested language; language - the meaning is right, the wording is ungrammatical, a calque or
not the citation form; retold - the ONLY fault is that a translation retells the explanation: its meaning is right,
added_content is "" and nothing is lost. With two faults name the first that applies in the order meaning, language, retold. These checks supplement the existing semantic checks.`;

// C-1216-06: the first thing a reviewer writes (right after the item's identity), so the verdict is made against it
export const expectedEquivalentsProperty = (provider: 'openai' | 'gemini') => ({ expected_equivalents: { type: provider === 'gemini' ? 'STRING' : 'string' },
  // C-1216-08: named before the verdicts; with refusal_kind it tells «too long» from «wrong» (the flags alone do not)
  added_content: { type: provider === 'gemini' ? 'STRING' : 'string' } });
export function translationQualityProperties(provider: 'openai' | 'gemini') {
  const boolean = { type: provider === 'gemini' ? 'BOOLEAN' : 'boolean' };
  return {
    uk_scope_supported: boolean,
    en_scope_supported: boolean,
    uk_well_formed: boolean,
    same_selected_sense: boolean,
    quality_reason: { type: provider === 'gemini' ? 'STRING' : 'string' },
    // C-1216-07: a true but too long translation is not a wrong one (see refusal_kind below)
    refusal_kind: { type: provider === 'gemini' ? 'STRING' : 'string', enum: ['none', 'meaning', 'language', 'retold'] },
  };
}

export function translationQualityResult(input: { missing?: unknown }, verdict: any) {
  const requested = Array.isArray(input.missing) ? input.missing : ['translation_ua', 'translation_en'];
  const wantsUk = requested.includes('translation_ua');
  const wantsEn = requested.includes('translation_en');
  const failed: string[] = [];
  if (wantsUk && verdict?.uk_scope_supported !== true) failed.push('uk_scope_supported');
  if (wantsUk && verdict?.uk_well_formed !== true) failed.push('uk_well_formed');
  if (wantsEn && verdict?.en_scope_supported !== true) failed.push('en_scope_supported');
  const pairOk = !(wantsUk || wantsEn) || verdict?.same_selected_sense === true;
  if (!pairOk) failed.push('same_selected_sense');
  // C-1216-07: refused only because it retells the explanation - its meaning is right
  // C-1216-08: the live reviewer names the kind reliably, but puts a retold translation under uk_scope_supported 3 times of 4, and
  // once called «сидіти …» (an addition) retold. So the kind AND an empty added_content decide, not the flag.
  const retoldOnly = failed.length > 0 && verdict?.refusal_kind === 'retold' && pairOk &&
    typeof verdict?.added_content === 'string' && /^[\s"'«»“”-]*$/.test(verdict.added_content);
  return {
    ...(retoldOnly ? { retold_only: true } : {}),
    uk: !wantsUk || (verdict?.uk_scope_supported === true && verdict?.uk_well_formed === true && pairOk),
    en: !wantsEn || (verdict?.en_scope_supported === true && pairOk),
    pair: pairOk,
    reason: failed.length
      ? 'TRANSLATION_QUALITY_FAILED: ' + failed.join(', ') +
        (typeof verdict?.quality_reason === 'string' && verdict.quality_reason.trim() ? ' — ' + verdict.quality_reason.trim() : '')
      : '',
  };
}
// C-1207-06 (A, decided 07.12.2026, quality v4): ONE VERDICT PER TRANSLATION PAIR. The reviewers returned one set of
// criteria for the whole list of translations, so a second translation of another sense could pass under the verdict
// of the first (ha godt av: «være til pass for» rendered as «бути корисним для»). Now the reviewer judges every pair
// (sense -> Ukrainian -> English) separately, the code checks that every requested pair is judged and bound to its named
// sense, and decides: the first pair failed -> the translation is refused as before; a later pair failed -> it is
// dropped with its reason and the first is kept; an answer without a complete pair list is refused (fail closed).
export const TRANSLATION_PAIRS_RULE = `translation_pairs: one entry per requested translation index i (0 = the first).
index = i; sense_ref = answer.sense_refs[i] (or answer.sense_ref for i = 0), "" when the answer names no sense.
Judge pair i ONLY against its own named sense (without a named sense: the selected basis):
uk_supported - translation_ua[i] is an equivalent of that sense (SHORT EQUIVALENT rule: nothing added, no distinguishing feature lost); uk_well_formed - translation_ua[i] is idiomatic,
grammatical Ukrainian usable as a learner-dictionary entry (judge it independently of the English);
en_supported - translation_en[i] renders that sense; same_sense - translation_ua[i] and translation_en[i] are the same sense.
A second pair must render a DIFFERENT standard sense: a repetition or shade of the first pair's meaning fails its own sense.
Set the criteria of an unrequested language true. reason names what is wrong with that pair ("" when nothing).
Return [] when no translation is requested. The overall criteria must agree with the pairs: a failure of one pair is
reported in that pair.`;

export function translationPairsProperties(provider: 'openai' | 'gemini') {
  if (provider === 'gemini') {
    const b = { type: 'BOOLEAN' }, s = { type: 'STRING' };
    const properties = { index: { type: 'INTEGER' }, sense_ref: s, uk_supported: b, uk_well_formed: b, en_supported: b,
      same_sense: b, reason: s };
    return { translation_pairs: { type: 'ARRAY', items: { type: 'OBJECT', properties, required: Object.keys(properties) } } };
  }
  const b = { type: 'boolean' }, s = { type: 'string' };
  const properties = { index: { type: 'integer' }, sense_ref: s, uk_supported: b, uk_well_formed: b, en_supported: b,
    same_sense: b, reason: s };
  return { translation_pairs: { type: 'array', items: { type: 'object', properties, required: Object.keys(properties),
    additionalProperties: false } } };
}

type DroppedPair = { index: number; sense_ref: string | null; translation_ua: string | null; translation_en: string | null;
  failed: string[]; reason: string };
export type PairsResult = { applicable: boolean; error: string | null; accepted: number[]; dropped: DroppedPair[];
  first: { uk_supported: boolean; uk_well_formed: boolean; en_supported: boolean; same_sense: boolean; failed: string[];
    reason: string } | null };

const refsOf = (answer: any): string[] => (Array.isArray(answer?.sense_refs) ? answer.sense_refs
  : typeof answer?.sense_ref === 'string' ? [answer.sense_ref] : []).map((x: unknown) => String(x ?? '').trim());

export function translationPairsResult(input: { missing?: unknown; answer?: any }, verdict: any): PairsResult {
  const requested = Array.isArray(input.missing) ? input.missing : ['translation_ua', 'translation_en'];
  const wantsUk = requested.includes('translation_ua');
  const wantsEn = requested.includes('translation_en');
  const uk: unknown[] = wantsUk && Array.isArray(input.answer?.translation_ua) ? input.answer.translation_ua : [];
  const en: unknown[] = wantsEn && Array.isArray(input.answer?.translation_en) ? input.answer.translation_en : [];
  const n = Math.max(uk.length, en.length);
  const none: PairsResult = { applicable: false, error: null, accepted: [], dropped: [], first: null };
  if (n === 0) return none;
  const fail = (error: string): PairsResult => ({ ...none, applicable: true, error });
  const pairs = verdict?.translation_pairs;
  if (!Array.isArray(pairs)) return fail('TRANSLATION_PAIRS_MISSING');
  if (pairs.length !== n) return fail(`TRANSLATION_PAIRS_COUNT: ${pairs.length} judged, ${n} requested`);
  const refs = refsOf(input.answer);
  const accepted: number[] = [];
  const dropped: DroppedPair[] = [];
  let first: PairsResult['first'] = null;
  for (let i = 0; i < n; i++) {
    const own = pairs.filter((p: any) => p?.index === i);
    if (own.length !== 1) return fail(`TRANSLATION_PAIRS_INDEX: pair ${i + 1} judged ${own.length} times`);
    const p = own[0];
    if (String(p?.sense_ref ?? '').trim() !== (refs[i] ?? '')) {
      return fail(`TRANSLATION_PAIRS_SENSE_MISMATCH: pair ${i + 1} judged against «${String(p?.sense_ref ?? '')}», named «${refs[i] ?? ''}»`);
    }
    const failed: string[] = [];
    if (i < uk.length && p.uk_supported !== true) failed.push('uk_supported');
    if (i < uk.length && p.uk_well_formed !== true) failed.push('uk_well_formed');
    if (i < en.length && p.en_supported !== true) failed.push('en_supported');
    if (i < uk.length && i < en.length && p.same_sense !== true) failed.push('same_sense');
    const reason = typeof p.reason === 'string' ? p.reason.trim().slice(0, 400) : '';
    if (i === 0) first = { uk_supported: i >= uk.length || p.uk_supported === true,
      uk_well_formed: i >= uk.length || p.uk_well_formed === true, en_supported: i >= en.length || p.en_supported === true,
      same_sense: !(i < uk.length && i < en.length) || p.same_sense === true, failed, reason };
    if (!failed.length) accepted.push(i);
    else dropped.push({ index: i, sense_ref: refs[i] || null,
      translation_ua: i < uk.length ? String(uk[i]) : null, translation_en: i < en.length ? String(en[i]) : null, failed, reason });
  }
  return { applicable: true, error: null, accepted, dropped, first };
}

// The pair decision in words for the refusal / evidence: null = the first pair passed.
export function pairsRefusal(r: PairsResult): string | null {
  if (!r.applicable) return null;
  if (r.error) return `TRANSLATION_PAIRS_INVALID: ${r.error}`;
  if (r.first && r.first.failed.length) {
    return `TRANSLATION_PAIR_REJECTED: pair 1 ${r.first.failed.join(', ')}` + (r.first.reason ? ` — ${r.first.reason}` : '');
  }
  return null;
}

// The answer with only the accepted pairs (the first pair always among them when this is used).
export function trimAnswerToPairs<T extends Record<string, any>>(answer: T, accepted: number[]): T {
  const pick = (list: unknown) => Array.isArray(list) ? accepted.filter((i) => i < list.length).map((i) => list[i]) : list;
  const refs = Array.isArray(answer?.sense_refs) ? pick(answer.sense_refs) : answer?.sense_refs;
  return { ...answer, translation_ua: pick(answer?.translation_ua), translation_en: pick(answer?.translation_en),
    ...(Array.isArray(answer?.sense_refs) ? { sense_refs: refs } : {}),
    ...(typeof answer?.sense_ref === 'string' && Array.isArray(refs) && refs.length ? { sense_ref: refs[0] } : {}) };
}

// The translations a write may use: those of the approved proposal when the review dropped a pair (the dropped pair is
// never written; the evidence check would refuse it anyway, this keeps the written rows and the review in step).
export function acceptedTranslations<T extends Record<string, any>>(ai: T, review: any): T {
  const approved = review?.approved_proposal?.answer;
  if (!ai || !Array.isArray(review?.dropped_translations) || !review.dropped_translations.length || !approved) return ai;
  return { ...ai, translation_ua: approved.translation_ua, translation_en: approved.translation_en,
    ...(approved.sense_refs !== undefined ? { sense_refs: approved.sense_refs } : {}),
    ...(approved.sense_ref !== undefined ? { sense_ref: approved.sense_ref } : {}) };
}

// A rejected pair can supply one verified equivalent to the retry draft.
export type RetainedRetryTranslation = {
  field: 'translation_ua' | 'translation_en';
  value: string;
  senseRef: string;
};

export function retainedRetryTranslation(context: string | null | undefined, missing: string[],
  diagnostic: any): RetainedRetryTranslation | null {
  if (!context || !missing.includes('translation_ua') || !missing.includes('translation_en') ||
      diagnostic?.status !== 'rejected') return null;
  const proposal = diagnostic.approved_proposal;
  let source: any;
  try { source = JSON.parse(context); } catch { return null; }
  if (!sameJson(source, proposal?.context) || !Array.isArray(proposal?.missing) ||
      !proposal.missing.includes('translation_ua') || !proposal.missing.includes('translation_en')) return null;
  const answer = proposal.answer;
  const nonemptySingle = (values: unknown): values is [string] =>
    Array.isArray(values) && values.length === 1 && typeof values[0] === 'string' && !!values[0].trim();
  if (!nonemptySingle(answer?.translation_ua) || !nonemptySingle(answer?.translation_en)) return null;
  const refs = refsOf(answer);
  if (refs.length > 1) return null;
  const senseRef = refs[0] ?? '';
  const senses = Array.isArray(source?.senses) ? source.senses : [];
  if (senseRef ? !senses.some((sense: any) => sense?.ref === senseRef)
    : senses.length || !Array.isArray(source?.definitions) || source.definitions.length !== 1) return null;
  const raw = diagnostic.checks?.translation_pairs;
  if (!Array.isArray(raw) || raw.length !== 1 || !raw[0] || typeof raw[0] !== 'object') return null;
  const [{ uk_supported, uk_well_formed, en_supported, same_sense }] = raw;
  if ([uk_supported, uk_well_formed, en_supported, same_sense].some(value => typeof value !== 'boolean')) return null;
  const pair = translationPairsResult(proposal, diagnostic.checks);
  if (pair.error || !pair.first?.failed.length) return null;
  const uk = uk_supported && uk_well_formed;
  const en = en_supported;
  if (uk === en) return null;
  const field = uk ? 'translation_ua' : 'translation_en';
  return { field, value: answer[field][0], senseRef };
}

export function applyRetainedRetryTranslation<T>(answer: T, retained?: RetainedRetryTranslation): T {
  if (!retained || !answer || typeof answer !== 'object') return answer;
  const refs = refsOf(answer);
  const output = answer as Record<string, unknown>;
  const uk = output.translation_ua, en = output.translation_en;
  if (refs.length > 1 || (refs[0] ?? '') !== retained.senseRef ||
      !Array.isArray(uk) || uk.length !== 1 || !Array.isArray(en) || en.length !== 1) return answer;
  return { ...answer, [retained.field]: [retained.value] };
}
