import { basePos } from '../_shared/part-of-speech.ts';
import { parseOrdbokeneArticles } from '../_shared/authoritative-morphology-v2/parser.ts';
import { fragmentRanges } from '../_shared/example-highlights.ts';

const norm = (x: unknown) => String(x ?? '').normalize('NFC').toLocaleLowerCase('nb-NO').trim();
const words = (s: string) => [...s.matchAll(/[\p{L}\p{N}]+(?:[-’'][\p{L}\p{N}]+)*/gu)]
  .map(m => ({ value: norm(m[0]), start: m.index!, end: m.index! + m[0].length }));
export type SourceMorphology = { status: 'available' | 'unavailable'; lemma: string; pos: string | null;
  reason?: string; source?: string; article_id?: string; url?: string; fetched_at?: string;
  complete?: boolean; accepted_articles?: string[]; forms?: Array<{ value: string; form_key: string }> };
type Part = { kind: 'fixed' | 'slot' | 'reflexive'; forms: string[]; optional: boolean };

// Source payload only: no card, old AI answer, or generated suffix is evidence.
export function ordbokeneMorphology(payload: any, id: string, lemma: string, pos: string | null): SourceMorphology {
  const unavailable: SourceMorphology = { status: 'unavailable', lemma, pos, reason: 'source_identity_or_forms_missing' };
  if (String(payload?.article_id) !== id || (payload.dict_id != null && payload.dict_id !== 'bm') || !Array.isArray(payload?.lemmas)) return unavailable;
  const scoped = payload.lemmas.filter((l: any) => norm(l?.lemma) === norm(lemma)).map((l: any) => ({ ...l,
    paradigm_info: (l.paradigm_info ?? []).filter((p: any) => p.to == null) }));
  const paradigms = parseOrdbokeneArticles([{ dictionaryCode: 'bm', articleId: id,
    sourceUrl: `https://ord.uib.no/bm/article/${id}.json`, payload: { ...payload, lemmas: scoped } }])
    .filter(p => (!basePos(pos) || p.pos === basePos(pos)) && norm(p.lemma) === norm(lemma));
  const ownPos = [...new Set(paradigms.map(p => p.pos))];
  if (ownPos.length !== 1) return { ...unavailable, reason: 'source_pos_ambiguous' };
  pos = ownPos[0];
  const forms = paradigms.flatMap(p => p.forms.filter(f => f.formKey !== 'unknown' &&
    (!p.isCompound || norm(f.value).startsWith(norm(p.compoundParts[0] ?? lemma))))
    .map(f => ({ value: f.value, form_key: f.formKey })));
  if (!forms.length) return unavailable;
  const keys = new Set(forms.map(f => f.form_key));
  const required = basePos(pos) === 'verb' ? ['infinitive','present','preterite','past_participle','imperative']
    : basePos(pos) === 'noun' ? ['noun_singular_indefinite','noun_singular_definite','noun_plural_indefinite','noun_plural_definite'] : [];
  return { status: 'available', lemma, pos, source: 'Ordbokene', article_id: id,
    url: `https://ord.uib.no/bm/article/${id}.json`, forms,
    accepted_articles:[...new Set(paradigms.flatMap(p=>p.paradigmTags.flatMap(t=>t==='Masc'?['en']:t==='Fem'?['ei']:t==='Neuter'?['et']:[])))],
    complete: required.length > 0 && required.every(k => keys.has(k)) && paradigms.every(p => !p.isCompound) };
}

// Only the lemma defines slots. Parenthesised arguments in a gloss never add a slot.
// C-1123-17: an optional group of several words WITH a slot or seg, "(gjøre noe) til sin fordel", was ONE form
// "gjøre noe" (searched literally, its slot lost, its first word never the head). Now each word of such a group is
// its own optional part with the usual kind ("gjøre" fixed, "noe" slot); "(noen eller noe)" = alternatives of ONE
// part; a group of plain words ("(et varmt)") stays one literal sequence as before.
function patternPart(raw: string, expression: boolean, optional: boolean): Part {
  const forms = raw.replace(/^[[(]|[)\]]$/g, '').split(/[|/]/).map(norm).filter(Boolean);
  const kind = expression && forms.every(v => ['noen','noe','___'].includes(v)) ? 'slot' : expression && forms[0] === 'seg' ? 'reflexive' : 'fixed';
  return { kind, forms: kind === 'reflexive' ? ['meg','deg','seg','oss','dere'] : forms, optional };
}
export function examplePattern(lemma: string, expression = true): Part[] {
  const text = norm(lemma).replace(/^å\s+/, '').replace(/noe\(n\)/g, 'noen/noe');
  return (text.match(/\[[^\]]+\]|\([^)]*\)|[\p{L}\p{N}_]+(?:[|/][\p{L}\p{N}_]+)*/gu) ?? []).flatMap(raw => {
    const optional = raw.startsWith('(');
    const inner = optional ? raw.slice(1, -1).trim() : '';
    const groupWords = optional ? inner.split(/\s+/).filter(Boolean) : [];
    if (!optional || groupWords.length < 2) return [patternPart(raw, expression, optional)];
    if (groupWords.includes('eller')) {
      // alternatives of one optional part ("(noen eller noe)"; a leading "eller" continues the previous part)
      const alternatives = inner.replace(/^eller\s+/, '').split(/\s+eller\s+/).map(x => x.trim()).filter(Boolean);
      return [patternPart(alternatives.join('|'), expression, true)];
    }
    if (!expression || !groupWords.some(w => ['noen','noe','___','seg'].includes(w))) return [patternPart(raw, expression, true)];
    return groupWords.map(w => patternPart(w, expression, true));
  });
}

const invariable = new Set(['adverb','preposition','conjunction','subjunction','interjection']);
// C-1123-39: auxiliaries / modals that put the subject after them (questions, V2): their verb is an infinitive or participle
const INVERTED_AUX = new Set(['skal','skulle','vil','ville','kan','kunne','må','måtte','bør','burde','får','fikk','har','hadde',
  'er','var','blir','ble','lar','lot','tør','torde','gidder','gadd']);
const fixedWords = new Set(['i','på','av','til','for','fra','med','mot','om','over','under','etter','uten',
  'ut','inn','opp','ned','bort','fram','frem','igjen','sammen','ikke','og','eller','som','å']);
export function exampleTarget(input: { lemma: string; pos: string | null; context: string; missing: string[]; answer: any }) {
  let source: any = {}; try { source = JSON.parse(input.context); } catch { /* source guard reports invalid JSON */ }
  const pattern = examplePattern(input.lemma, input.pos === 'expression');
  const morph: SourceMorphology | undefined = source.example_morphology;
  // C-1207-06 (D): the forms belong to the component they were read for - the first word (as before) or, for an
  // expression, the word whose root card supplied them (example-source-context); never to another word
  const headIndex = morph?.status === 'available'
    ? pattern.findIndex(p => p.kind === 'fixed' && p.forms.includes(norm(morph.lemma))) : -1;
  const usable = morph?.status === 'available' && headIndex >= 0 && (headIndex === 0 || input.pos === 'expression') &&
    (input.pos === 'expression' ? basePos(morph.pos) != null : basePos(morph.pos) === basePos(input.pos));
  const forms = usable ? morph!.forms ?? [] : [];
  // C-1216-16: the forms of the other words of the expression with a paradigm of their own (the leading verb beside a noun)
  const otherForms = new Map<number, string[]>();
  if (usable && input.pos === 'expression') for (const o of (morph as any).other_components ?? []) {
    const at = pattern.findIndex((p, i) => i !== headIndex && p.kind === 'fixed' && p.forms.includes(norm(o?.lemma)));
    if (at >= 0) otherForms.set(at, (o.forms ?? []).map((f: any) => norm(f.value)));
  }
  const text = String(input.answer?.example_nb ?? ''); const tokens = words(text);
  const pos = basePos(input.pos);
  const requested = input.missing.includes('example');
  let error: string | null = null;
  const word = input.pos !== 'expression' && pattern.length === 1;
  const allowed = new Set([norm(input.lemma), ...forms.map(f => norm(f.value))]);
  const hits = tokens.filter(t => allowed.has(t.value));
  if (requested && word && hits.length === 1 && hits[0].start === tokens[0]?.start) {
    const following=tokens.slice(1).map(t=>t.value).join(' ');
    if (/^(?:er (?:et|eit) (?:(?:gammelt|gammalt|eldre|norsk|dialektalt) )?ord for\b|betyr\b|betegner\b)/u.test(following))
      error='AI_EXAMPLE_TARGET_MENTION_ONLY: a description of the word is not an example using its lexical meaning.';
  }
  if (requested && word && !hits.length && (invariable.has(pos ?? '') || (usable && morph!.complete))) {
    error = 'AI_EXAMPLE_TARGET_NOT_REALIZED: the example does not contain this source lemma or its own attested form.';
  }
  // A confirmed adjectival participle cannot stand as a finite verb immediately after an unambiguous subject.
  // Do not guess general syntax or ban valid adjectival/passive uses elsewhere.
  if (requested && pos === 'verb' && usable) {
    const finite = new Set(forms.filter(f => ['present','present_passive','preterite','past'].includes(f.form_key)).map(f => norm(f.value)));
    for (let i = 1; i < tokens.length; i++) {
      const t = tokens[i];
      // C-1123-39: not after an inverted auxiliary («hvordan skal jeg uttale», «har du sett»): the verb after the subject
      // is then an infinitive or a participle by rule (Lexin example of uttale was refused)
      const inverted = i >= 2 && INVERTED_AUX.has(tokens[i-2].value);
      if (finite.size && !inverted && ['jeg','du','han','hun','vi','dere'].includes(tokens[i-1].value) &&
          /^\s+$/.test(text.slice(tokens[i-1].end,t.start)) && allowed.has(t.value) && !finite.has(t.value)) {
        error = 'AI_EXAMPLE_FINITE_FORM_MISMATCH: this source form is not a finite verb after the subject.';
      }
    }
  }
  // Align known components in order, allowing other words between them. Unknown inflections stay uncertain.
  const matched: number[] = []; let at = 0; let aligned = true; let proven = true;
  for (let n = 0; n < pattern.length; n++) {
    const part = pattern[n];
    if (part.kind === 'slot') { proven = false; continue; }
    const alternatives = new Set(part.forms);
    if (n === headIndex && usable) for (const f of forms) alternatives.add(norm(f.value));
    for (const f of otherForms.get(n) ?? []) alternatives.add(f);
    let found: number[] = [];
    for (const alternative of alternatives) {
      const sequence = words(alternative).map(t => t.value);
      if (!sequence.length) continue;
      const index = tokens.findIndex((_,i) => i >= at && sequence.every((value,j) => tokens[i+j]?.value === value));
      if (index >= 0 && (!found.length || index < found[0])) found = sequence.map((_,j) => index+j);
    }
    if (found.length) { matched.push(...found); at=found[found.length-1]+1; continue; }
    if (part.optional) continue;
    aligned = false;
    const certain = part.kind === 'reflexive' || (n === headIndex && usable && morph!.complete) || part.forms.every(f => fixedWords.has(f));
    if (requested && input.pos === 'expression' && certain) error ??= 'AI_EXAMPLE_TARGET_NOT_REALIZED: a required component of this expression is absent.';
    proven = false;
  }
  return { status: !requested ? 'not_requested' : error ? 'absent' : (word && hits.length) || (aligned && proven) ? 'present' : 'uncertain',
    reason: error, pattern, morphology: usable ? morph : { status: 'unavailable', reason: morph?.reason ?? 'no_source_forms' },
    // Internal positions are not a proposed highlight and never repair the text.
    matched, aligned, proven, tokens };
}

export function exampleTargetError(input: Parameters<typeof exampleTarget>[0]): string | null {
  return input.missing.includes('example') ? exampleTarget(input).reason : null;
}

// C-1207-06 (D): the code check of the Norwegian highlight geometry, with three outcomes. proven_ok / proven_error only
// when every word of the expression is located in the sentence (aligned, proven, no slot): then the positions, order and
// grouping (adjacent words one fragment, separated words separate fragments) are facts the code decides. Otherwise
// unknown: the model judges, as before.
export type TargetHighlightCheck = { status: 'proven_ok' | 'proven_error' | 'unknown'; error: string | null };
export function targetHighlightCheck(input: Parameters<typeof exampleTarget>[0]): TargetHighlightCheck {
  const unknown: TargetHighlightCheck = { status: 'unknown', error: null };
  if (!input.missing.includes('example')) return unknown;
  const target = exampleTarget(input);
  // C-1218-02: a word card. Where the source gives the forms of the word and the sentence contains one, a fragment without any of
  // them marks another word (foreta: «foreta» and «tankeeksperiment»). What else a fragment may hold (the other gender in
  // parentheses, a repetition) stays with the reviewer.
  if (input.pos !== 'expression' && target.pattern.length === 1) {
    const own = new Set([norm(input.lemma), ...((target.morphology as SourceMorphology).forms ?? []).map((f) => norm(f.value))]);
    const hits = target.tokens.filter((t) => own.has(t.value));
    const ranges = hits.length && target.morphology.status === 'available'
      ? fragmentRanges(String(input.answer?.example_nb ?? ''), input.answer?.example_highlights_nb) : null;
    return ranges?.some((r) => !hits.some((t) => r.start <= t.start && r.end >= t.end))
      ? { status: 'proven_error', error: 'target_words_or_slots_mismatch' } : unknown;
  }
  // Slots or uncertain inflections need model review. Do not invent slot boundaries in code.
  if (input.pos !== 'expression' || !target.aligned || !target.proven || target.pattern.some(p => p.kind === 'slot')) return unknown;
  const ranges = fragmentRanges(String(input.answer?.example_nb ?? ''), input.answer?.example_highlights_nb);
  if (!ranges?.length) return unknown; // structural check owns malformed fragments
  const marked = target.tokens.flatMap((t,i) => ranges.some(r => r.start <= t.start && r.end >= t.end) ? [i] : []);
  if (marked.length !== target.matched.length || marked.some(i => !target.matched.includes(i))) {
    return { status: 'proven_error', error: 'target_words_or_slots_mismatch' };
  }
  const groups: Array<{start:number;end:number;last:number}> = [];
  for (const i of target.matched) {
    const last=groups[groups.length-1];
    if(last && last.last+1===i) {last.end=target.tokens[i].end;last.last=i;}
    else groups.push({start:target.tokens[i].start,end:target.tokens[i].end,last:i});
  }
  return ranges.length!==groups.length || ranges.some((r,i)=>r.start!==groups[i].start || r.end!==groups[i].end)
    ? { status: 'proven_error', error: 'adjacent_target_words_split' } : { status: 'proven_ok', error: null };
}
export function targetHighlightError(input: Parameters<typeof exampleTarget>[0]): string | null {
  const check = targetHighlightCheck(input);
  return check.status === 'proven_error' ? check.error : null;
}
// C-1207-06 (D): the highlight decision. The reviewer judges the Norwegian and the Ukrainian highlights separately.
// Norwegian: the code decides when it can prove the geometry (proven_ok / proven_error); otherwise the model's
// Norwegian verdict. Ukrainian: always the model (the counterpart is a question of meaning). An answer without the two
// separate verdicts falls back to the joint one (older callers). The parts are kept for the evidence.
export function highlightDecision(input: Parameters<typeof exampleTarget>[0],
  model: { nb?: unknown; uk?: unknown; all?: unknown }) {
  const check = targetHighlightCheck(input);
  const split = typeof model.nb === 'boolean' && typeof model.uk === 'boolean';
  const nb = check.status === 'proven_ok' ? true : check.status === 'proven_error' ? false
    : split ? model.nb === true : model.all === true;
  const uk = split ? model.uk === true : model.all === true;
  return { supported: nb && uk, checks: { code: check.status, code_error: check.error,
    model_nb: typeof model.nb === 'boolean' ? model.nb : null, model_uk: typeof model.uk === 'boolean' ? model.uk : null,
    model_all: typeof model.all === 'boolean' ? model.all : null, nb, uk } };
}
export const HIGHLIGHT_SPLIT_RULE = `C-1207-06: return highlights_nb (ONLY example_highlights_nb marks the target words) and highlights_uk
(ONLY example_highlights_uk marks the actual Ukrainian counterpart) separately; highlights = highlights_nb AND highlights_uk.
Word positions, order and adjacency in the Norwegian sentence are checked by code: read the sentence carefully before
calling fragments adjacent - words with another word between them are not adjacent and need separate fragments.`;

export const EXAMPLE_TARGET_VERSION = 'd10_example_target_v2';
const stable = (x: any): any => Array.isArray(x) ? x.map(stable) : x && typeof x === 'object'
  ? Object.fromEntries(Object.keys(x).sort().map(k => [k,stable(x[k])])) : x;
function targetIdentity(context: string): string {
  const s = JSON.parse(context);
  return JSON.stringify(stable({lemma:s.lemma,pos:s.pos,pattern:examplePattern(s.lemma,s.pos==='expression'),morphology:s.example_morphology ?? null}));
}
const FORM_WORDS = new Set('å har hadde ha er var være blir ble blitt bli skal skulle vil ville kan kunne må måtte seg meg deg oss dere ikke'.split(' '));
/** C-1218-03: fragments of a word card with a content word beside the target; the code does not judge them. */
export function wideHighlights(input: Parameters<typeof exampleTarget>[0]): string[] {
  if (input.pos === 'expression' || !Array.isArray(input.answer?.example_highlights_nb)) return [];
  const target = exampleTarget(input), own = new Set([norm(input.lemma), ...((target.morphology as SourceMorphology).forms ?? []).map((f) => norm(f.value))]);
  return input.answer.example_highlights_nb.map(String).filter((h: string) => { const w = h.match(/[\p{L}\p{M}-]+/gu)?.map(norm) ?? [];
    return w.some((x) => own.has(x)) && w.some((x) => !own.has(x) && !FORM_WORDS.has(x)); });
}
export function exampleTargetEvidence(input: Parameters<typeof exampleTarget>[0]) {
  const t = exampleTarget(input);
  return { version:EXAMPLE_TARGET_VERSION, identity:targetIdentity(input.context),status:t.status,reason:t.reason,
    morphology_status:t.morphology.status,pattern:t.pattern,highlight_error:targetHighlightError(input) };
}

export function highlightScopeEvidence(input: Parameters<typeof exampleTarget>[0]) {
  const pattern = examplePattern(input.lemma, input.pos === 'expression');
  return {
    explicit_slots: pattern.flatMap((part, index) => part.kind === 'slot' ? [{index,forms:part.forms}] : []),
    complement_policy: 'Only explicit_slots authorize highlighting an object or complement. An empty list means none.',
  };
}
export function assertCurrentExampleReview(context: string, answer: any, review: any): void {
  const input={lemma:JSON.parse(context).lemma,pos:JSON.parse(context).pos,context,missing:['example'],answer};
  const error=exampleTargetError(input);
  if(error) throw new Error(error);
  if(review?.status!=='accepted' || review.example_target?.version!==EXAMPLE_TARGET_VERSION ||
      review.example_target.identity!==targetIdentity(context) || review.example_target.status==='not_requested' ||
      JSON.stringify(stable(review.approved_proposal?.context))!==JSON.stringify(stable(JSON.parse(context))) ||
      review.approved_proposal?.answer?.example_nb!==answer.example_nb ||
      review.approved_proposal?.answer?.example_translation_ua!==answer.example_translation_ua) {
    throw new Error('AI_EXAMPLE_CURRENT_SOURCE_REVIEW_REQUIRED');
  }
  if(review.highlight_review?.status==='accepted' && targetHighlightError(input))
    throw new Error('AI_EXAMPLE_TARGET_HIGHLIGHTS_NOT_REVIEWED');
}

export const EXAMPLE_TARGET_RULE = `The example_target pattern describes ONLY the exact input lemma, not a gloss.
Its fixed words and explicit slots define the studied unit. Never add a noen/noe slot from a dictionary explanation.
An example must USE that unit (or its own attested inflection), not a synonym, definition or a sentence ABOUT the word.
Set target_realized=false when the Norwegian example does not use it. Check form_supported separately:
source example_morphology lists forms AND grammatical roles from the source snapshot, not old card data.
A form valid as an adjectival participle is not thereby a valid finite past tense.
Unavailable morphology means no paradigm was supplied; it is NOT a failed grammar check.
The literal lexical components are already given by the exact lemma and example_target pattern: they need no extra paradigm
to be recognized. Exact source examples/citations also attest their actual wording. Check grammar and meaning independently.
Judge the TARGET expression's words, not an auxiliary or another verb (fikk henne til å fare sammen targets fare, not fikk).
Infinitives after å, modal verbs and constructions such as fikk ... til å are not finite past-tense forms.
For expressions, morphology of the head word can support its inflection without a separate paradigm of the entire phrase.
example_morphology.other_components lists the paradigms of other words of the same expression; they support the inflection of
those words in the same way, each word as the part of speech it has in this expression.
An expression may be nominal, adjectival or fixed; never require a verb paradigm merely because pos is expression.
For an otherwise unknown inflection with no source support, reject with the exact target form and concrete missing evidence;
never invent forms or borrow a homonym. A missing paradigm alone must not set example_sense/example_translation false.
These are example checks only: a bad example must not reject an independently correct equivalent.
For highlights, never mark an intervening object unless the exact pattern has a corresponding explicit slot.`;
