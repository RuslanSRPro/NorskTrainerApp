// C-1216-05 (decided 16.12.2026). Lexin: a READY translation is chosen by the link of its entry to the selected sense.
// NAOB / Ordbøkene: a translation is a short natural equivalent; the reviewer refuses an addition and a lost distinguishing
// feature, never a left-out detail that only explains. Whole job: c1215-02-job-verdict-memory.test.mts (C-1216-05, ...).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <this file>
import { test } from 'node:test';
import assert from 'node:assert/strict';

(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
const prompts: string[] = []; let items: any[] = [];
(globalThis as any).fetch = async (_url: any, init: any) => { prompts.push(String(JSON.parse(String(init.body)).input));
  return new Response(JSON.stringify({ status: 'completed', usage: {}, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items }) }] }] })); };
const L = await import('../ai-enrichment-worker/lexin-entry-binding.ts');
const P = await import('../ai-enrichment-worker/translation-review-policy.ts');
const G = await import('../ai-enrichment-worker/pos-sense-guard.ts');
const E = await import('../ai-enrichment-worker/expression-ai.ts');
const J = await import('../ai-enrichment-worker/openai-json.ts');
const flat = (s: string) => s.replace(/\s+/g, ' ');

const stevne = JSON.stringify({ article_id: '57086', dictionary: 'bm', lemma: 'stevne', pos: 'verb', definitions: ['sette kurs, styre', 'innkalle til rettsmøte'],
  senses: [{ sense_id: '57086:2', definition: 'sette kurs, styre', examples: ['båten stevnet mot land'] }, { sense_id: '57086:3', definition: 'innkalle til rettsmøte' }] });
const evidence = { Lexin: { evidence: { senses: [
  { kind: 'entry', entry_id: '17491', definition: 'gå til rettssak mot; kall inn som vitne', examples: [] },
  { kind: 'entry', entry_id: '31079', definition: 'seile eller gå framover', examples: ['skipet stevner ut fjorden'] },
  { kind: 'idiom', address: { parent_entry_id: '31278', gloss: 'gå galt' }, definition: null }] } } };
const rows = [{ source_entry_id: 17491 }, { source_entry_id: 31079 }];

test('the selected sense: an article, an expression, a word described by its source text; none -> nothing to compare', () => {
  const s = L.selectedSense(stevne)!;
  assert.equal(s.explanation, 'sette kurs, styre'); assert.deepEqual(s.others, ['innkalle til rettsmøte']); assert.deepEqual(s.examples, ['båten stevnet mot land']);
  assert.equal(L.selectedSense(JSON.stringify({ basis: 'expression', definitions: ['komme ut av kontroll'], sources: [{ provider: 'Ordbokene' }] }))!.explanation, 'komme ut av kontroll');
  for (const c of [{ no_definition: true, definitions: ['x'] }, { usage_context_only: true, definitions: ['x'] }, { definitions: [] }, { definitions: ['a', 'b'] }]) assert.equal(L.selectedSense(JSON.stringify(c)), null);
  assert.equal(L.selectedSense('not json'), null);
});

test('the entries with their explanations: an idiom by its parent entry; no record -> no explanation', () => {
  assert.deepEqual(L.lexinEntriesOf([...rows, { source_entry_id: 31278 }, { source_entry_id: 9 }, { source_entry_id: null }], evidence).map((e) => [e.entry_id, e.explanation]),
    [['17491', 'gå til rettssak mot; kall inn som vitne'], ['31079', 'seile eller gå framover'], ['31278', 'gå galt'], ['9', '']]);
});

test('stevne: only the entry of «sette kurs» is accepted; the order of the rows changes neither the question nor the key', async () => {
  const s = L.selectedSense(stevne)!, entries = L.lexinEntriesOf(rows, evidence), back = L.lexinEntriesOf([...rows].reverse(), evidence);
  assert.deepEqual(entries, back); assert.equal(await L.bindingKey(s, entries), await L.bindingKey(s, back));
  assert.notEqual(await L.bindingKey(s, entries), await L.bindingKey({ ...s, explanation: 'innkalle til rettsmøte' }, entries), 'another selected sense is another question');
  assert.equal(L.verdictsByCode(s, entries, []).size, 0);
  items = [{ ref: 0, entries: [{ entry_id: '17491', verdict: 'other', reason: '' }, { entry_id: '31079', verdict: 'same', reason: '' }] }];
  const found = await L.compareEntries([{ ref: 0, lemma: 'stevne', pos: 'verb', sense: s, entries }]);
  assert.deepEqual(L.bindingOf('k', s, found.get(0)!).accepted, ['31079']);
});

test('code decides alone: the entry the card is made from is the sense, the English refused beside the Ukrainian is not, no explanation proves nothing', () => {
  const s = { ...L.selectedSense(stevne)!, entry: '31079' }, entries = [...L.lexinEntriesOf(rows, evidence), { entry_id: '9', explanation: '', examples: [] }];
  const v = L.verdictsByCode(s, entries, [{ retained_language_conflict: { language: 'en', entry_id: '17491', value: 'summons', reason: 'court' } }]);
  assert.equal(v.get('31079')?.verdict, 'same'); assert.equal(v.get('9')?.verdict, 'unproven');
  assert.equal(v.get('17491')?.verdict, 'other', JSON.stringify([...v]));
});

test('an incomplete or doubled answer is a failure, never a verdict; "unclear" is not accepted', async () => {
  const q = [{ ref: 0, lemma: 'stevne', pos: 'verb', sense: L.selectedSense(stevne)!, entries: L.lexinEntriesOf(rows, evidence) }];
  const one = { entry_id: '31079', verdict: 'same', reason: '' };
  for (const bad of [[], [{ ref: 0, entries: [one] }], [{ ref: 0, entries: [one, one, { ...one, entry_id: '17491' }] }], [{ ref: 5, entries: [one, { ...one, entry_id: '17491' }] }]]) {
    items = bad; await assert.rejects(L.compareEntries(q), /AI_REVIEW_SCHEMA_INVALID/); }
  items = [{ ref: 0, entries: [one, { ...one, entry_id: '17491', verdict: 'unclear' }] }];
  const found = await L.compareEntries(q); assert.deepEqual(L.bindingOf('k', q[0].sense, found.get(0)!).accepted, ['31079']); assert.equal(found.get(0)!.get('17491')!.verdict, 'unproven');
});

test('no proven English: one Ukrainian translation, the English the generator adds by itself is dropped', () => {
  const context = JSON.stringify({ ...JSON.parse(stevne), one_translation_only: true });
  const answer = { translation_ua: ['прямувати'], translation_en: ['head for'], sense_ref: '57086:2', sense_refs: ['57086:2'] };
  const out = (G.normalizeSenseAnswer(context, ['translation_ua'], answer) as any);
  assert.deepEqual(out.translation_en, []); assert.deepEqual(out.translation_ua, ['прямувати']);
});

// ---------------------------------------------------------------- the rule for NAOB and Ordbøkene
test('one rule reaches the generators and the reviewers: a detail may go, a distinguishing feature and an addition may not', async () => {
  const rule = flat(P.SHORT_EQUIVALENT_RULE);
  for (const part of ['MAY leave such detail out', 'must keep every feature that DISTINGUISHES the sense', 'never a reason to refuse', 'It must not add anything: an action, posture']) assert.ok(rule.includes(part), part);
  assert.ok(flat(P.TRANSLATION_QUALITY_RULE).includes(rule));
  prompts.length = 0; items = [];
  const input = { ref: 0, lemma: 'beherske markedet', pos: 'expression', missing: ['translation_ua', 'translation_en'], answer: { translation_ua: ['домінувати на ринку'], translation_en: ['dominate the market'] },
    context: JSON.stringify({ basis: 'expression', expression_id: 'c361716a-aaea-49d3-af6b-5b0003101dda', lemma: 'beherske markedet', pos: 'expression', examples: [], translation_constraints: [], definitions: ['være den som kan fastsette prisene; skaffe seg (tilnærmet) monopol'], sources: [{ provider: 'NAOB' }] }) };
  await E.reviewExpressions([input] as any, () => {}, () => {}).catch(() => {}); const reviewed = prompts.length;
  await E.generateExpressions([input] as any).catch(() => {});
  assert.ok(reviewed >= 1 && prompts.length > reviewed, 'both calls were made');
  for (const p of prompts) { assert.ok(flat(p).includes(rule)); assert.ok(!/each required feature of the chosen gloss/.test(p), 'the rule of 14.12 is gone'); }
  prompts.length = 0; await (J as any).generateWordsOpenAI([{ ...input, pos: 'verb', max_variants: 1 }]).catch(() => {});
  assert.ok(prompts.length && flat(prompts[0]).includes(rule));
  assert.ok(!/beherske|домінувати|tent lys/.test(P.SHORT_EQUIVALENT_RULE), 'the acceptance cases are not given away to the model');
});

test('the verdicts themselves: a lost distinguishing feature or an addition is a refusal, an accepted short equivalent passes', () => {
  const v = { uk_scope_supported: true, uk_well_formed: true, en_scope_supported: true, same_selected_sense: true, quality_reason: '' };
  const missing = { missing: ['translation_ua', 'translation_en'] };
  const ok = JSON.stringify(P.translationQualityResult(missing, v)), bad = JSON.stringify(P.translationQualityResult(missing, { ...v, uk_scope_supported: false, quality_reason: 'adds sitting' }));
  assert.notEqual(ok, bad); assert.ok(bad.includes('adds sitting'));
});

// ---------------------------------------------------------------- C-1216-06: the live check refused «домінувати на ринку» 2 of 2
test('C-1216-06: the reviewer names its expected equivalents first and compares with the unit; every reviewer gets the same test', async () => {
  const bodies: any[] = []; const saved = (globalThis as any).fetch;
  (globalThis as any).fetch = async (u: any, i: any) => { bodies.push(JSON.parse(String(i.body))); return saved(u, i); };
  try {
    items = [];
    await E.reviewExpressions([{ ref: 0, lemma: 'gå over styr', pos: 'expression', missing: ['translation_ua', 'translation_en'], answer: { translation_ua: ['вийти з-під контролю'], translation_en: ['get out of control'] },
      context: JSON.stringify({ basis: 'expression', expression_id: 'c361716a-aaea-49d3-af6b-5b0003101dda', lemma: 'gå over styr', pos: 'expression', definitions: ['komme ut av kontroll'], examples: [], sources: [{ provider: 'Ordbokene' }], translation_constraints: [] }) }] as any,
      () => {}, () => {}, { provider: 'openai', model: 'm', effort: 'low', editPrompt: (p: string) => p + 'EDITED' }).catch(() => {});
  } finally { (globalThis as any).fetch = saved; }
  assert.ok(bodies.length >= 1);
  const b = bodies[0]; const keys = Object.keys(b.text.format.schema.properties.items.items.properties);
  assert.deepEqual(keys.slice(0, 4), ['ref', 'lemma', 'expected_equivalents', 'added_content'], 'written before any verdict'); assert.ok(b.text.format.schema.properties.items.items.required.includes('expected_equivalents'));
  assert.ok(b.input.includes(P.LOST_FEATURE_TEST) && b.input.endsWith('EDITED'), 'the edit is for the experiment only');
});
test('C-1216-06: the word reviewer (both providers) declares the field before its verdicts', async () => {
  const { readFileSync } = await import('node:fs'); const src = readFileSync(new URL('../ai-enrichment-worker/pos-sense-guard.ts', import.meta.url), 'utf8');
  for (const provider of ['openai', 'gemini']) { const at = src.indexOf(`...expectedEquivalentsProperty('${provider}')`); assert.ok(at > 0); assert.ok(at < src.indexOf('translation_supported: {', at)); }
  assert.ok(P.TRANSLATION_QUALITY_RULE.includes(P.LOST_FEATURE_TEST)); assert.ok(!/beherske|домінувати|tent lys|berserk|helgen/.test(P.LOST_FEATURE_TEST), 'the check cases are not given away');
});

test('C-1216-07: retold_only needs a right meaning; an entry covering several senses is asked for as same', async () => {
  const v = { uk_scope_supported: true, uk_well_formed: false, en_scope_supported: false, same_selected_sense: true, quality_reason: 'long', refusal_kind: 'retold', added_content: '' };
  const both = { missing: ['translation_ua', 'translation_en'] }; const only = (x: any, m: any = both) => (P.translationQualityResult(m, x) as any).retold_only === true;
  assert.equal(only(v), true); assert.equal(only({ ...v, uk_scope_supported: false }), true, 'C-1216-08: the flag does not decide');
  for (const added_content of ['сидіти', undefined, null]) assert.equal(only({ ...v, added_content }), false, 'something is added or it was not answered');
  assert.equal(only({ ...v, added_content: ' «» ' }), true);
  assert.equal(only({ ...v, same_selected_sense: false }), false);
  assert.equal(only({ ...v, refusal_kind: 'language' }), false); assert.equal(only({ ...v, uk_well_formed: true, en_scope_supported: true }), false, 'nothing is refused');
  assert.equal((P.translationQualityResult(both, v) as any).uk, false, 'a retold translation is still not published');
  prompts.length = 0; items = [{ ref: 0, entries: [{ entry_id: '17491', verdict: 'other', reason: '' }, { entry_id: '31079', verdict: 'same', reason: '' }] }];
  await L.compareEntries([{ ref: 0, lemma: 'stevne', pos: 'verb', sense: L.selectedSense(stevne)!, entries: L.lexinEntriesOf(rows, evidence) }]);
  assert.ok(flat(prompts[0]).includes('One entry may cover several senses at once')); assert.notEqual(L.LEXIN_BINDING_VERSION, 'd10_lexin_english_binding_v1', 'the kept decisions are judged again');
});
