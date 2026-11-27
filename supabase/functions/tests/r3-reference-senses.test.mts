// R3 (27.11.2026): a sense defined only by a synonym reference keeps its place, id and examples ("= <word>");
// "jf. X" / "se X" stay "see also"; an explanation with its own text and a reference stays whole.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { articleContext } from '../ai-enrichment-worker/pos-sense-guard.ts';

const ref = (lemma: string) => ({ type_: 'article_ref', article_id: 1, lemmas: [{ lemma, type_: 'lemma' }] });
const expl = (content: string, items: unknown[] = []) => ({ type_: 'explanation', content, items });
const ex = (content: string) => ({ type_: 'example', quote: { content, items: [] } });
const def = (id: number, elements: unknown[]) => ({ type_: 'definition', id, elements });
const article = (id: string, lemma: string, defs: unknown[]) => ({ article_id: Number(id), dict_id: 'bm', word_class: 'NOUN',
  lemmas: [{ lemma, paradigm_info: [{ tags: ['NOUN', 'Masc'] }] }], body: { definitions: [def(1, defs)] } });
const ctx = (a: any, id: string, lemma: string) => JSON.parse(articleContext(a, id, lemma, 'noun', 'bm'));

test('korrespondanse: the synonym sense = brevveksling keeps its id, place and own example; the transport sense follows', () => {
  const a = article('31675', 'korrespondanse', [def(3, [
    def(2, [expl('$', [ref('brevveksling')]), ex('stå i korrespondanse med noen')]),
    def(4, [expl('tilpasning av rutetider mellom samferdselsmidler')]),
    def(5, [expl('$, $', [ref('sammenheng'), ref('samsvar')])]),
  ])]);
  const c = ctx(a, '31675', 'korrespondanse');
  assert.deepEqual(c.senses.map((s: any) => s.sense_id), ['31675:2', '31675:4', '31675:5']);
  assert.equal(c.senses[0].definition, '= brevveksling');
  assert.deepEqual(c.senses[0].examples, ['stå i korrespondanse med noen']);
  assert.equal(c.senses[2].definition, '= sammenheng, samsvar');
  assert.ok(c.definitions.includes('= brevveksling'));
  assert.ok(c.definitions.includes('tilpasning av rutetider mellom samferdselsmidler'));
});

test('si (noun): "jf. ti" stays see-also, never a sense or a definition', () => {
  const a = article('50000', 'si', [def(2, [expl('$ $', [{ type_: 'entity', id: 'jf' }, ref('ti')])]),
    def(3, [expl('tone i musikk')])]);
  const c = ctx(a, '50000', 'si');
  assert.deepEqual(c.senses.map((s: any) => s.sense_id), ['50000:3']);
  assert.ok(!c.definitions.some((d: string) => /\bti\b/.test(d)));
});

test('textual "se X" stays a reference; an explanation with text and a reference stays whole', () => {
  const a = article('60000', 'ord', [def(2, [expl('se $', [ref('annet')])]),
    def(3, [expl('enkelt språklig enhet, jamfør $', [ref('glose')])])]);
  const c = ctx(a, '60000', 'ord');
  assert.deepEqual(c.senses.map((s: any) => s.sense_id), ['60000:3']);
  assert.equal(c.senses[0].definition, 'enkelt språklig enhet, jamfør glose');
  assert.ok(!c.definitions.some((d: string) => d.startsWith('se ') || d.startsWith('= ')));
});

test('a sense with its own text keeps exactly its text; synonym refs beside it stay see-also (lyse 36321:5 shape)', () => {
  const a = article('36321', 'lyse', [def(5, [expl('kunngjøre offentlig'), expl('$', [ref('erklære')]), expl('$', [ref('tillyse')])])]);
  const c = ctx(a, '36321', 'lyse');
  assert.equal(c.senses[0].definition, 'kunngjøre offentlig');
  assert.ok(!c.definitions.some((d: string) => d.startsWith('= ')));
});
