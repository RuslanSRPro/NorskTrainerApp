import test from 'node:test';
import assert from 'node:assert/strict';
import { readingOccurrence, readingOccurrences } from '../services/readingOccurrences.ts';
import { tokenize } from '../supabase/functions/_shared/nlp/normalize.ts';
import { buildIntakeRows } from '../supabase/functions/analyze-text/intake-rows.ts';

function row(surface_form:string, start:number, end:number, id:string, components?:unknown, strategy?:string) {
  return readingOccurrence({surface_form,token_start:start,token_end:end,match_strategy:strategy,
    match_type:start===end?'token':'expression',usage_context:{component_positions:components}},id?{id}:null);
}
const ids=(text:string,...rows:ReturnType<typeof row>[]) =>
  readingOccurrences(text,rows,tokenize).map(x=>x.card?.id??'-').join(' ');
const phrase=row('fikk til',5,6,'manage');
const word=row('fikk',1,1,'get');
test('same spelling in different sentences',()=>{
  for(const data of [[word,phrase],[phrase,word]])
    assert.equal(ids('Jeg fikk en gave. Jeg fikk til oppgaven.',...data),'- get - - - manage manage -');
});
test('the second preposition does not inherit the phrase',()=>{
  assert.equal(ids('Jeg fikk til oppgaven. Jeg gikk til skolen.',row('fikk til',1,2,'manage')),'- manage manage - - - - -');
});
test('separated object stays independent, including repeated Det',()=>{
  const gap=row('fikk det til',1,3,'manage',[1,3]);
  const text='Jeg fikk det til. Det var lett.';
  assert.equal(ids(text,gap),'- manage - manage - - -');
  assert.equal(ids(text,gap,row('det',2,2,'object'),row('Det',4,4,'subject')),'- manage object manage subject - -');
});
test('server tokenizer handles attached punctuation, standalone punctuation and line breaks',()=>{
  const result=readingOccurrences('«Fikk»,fikk !\nfikk–til.',[row('Fikk',0,0,'a'),row('fikk',1,1,'b'),row('fikk til',2,3,'c')],tokenize);
  assert.deepEqual(result.map(x=>x.raw),['«Fikk»,','fikk','fikk–','til.']);
  assert.deepEqual(result.map(x=>x.card?.id),['a','b','c','c']);
});
test('ranked homonyms do not replace earlier rows; same form elsewhere can differ',()=>{
  assert.equal(ids('lys lys',row('lys',0,0,'noun'),row('lys',0,0,'adj'),row('lys',1,1,'adj')),'noun adj');
});
test('unknown, missing and shifted spans never borrow a card',()=>{
  assert.equal(ids('fikk fikk',row('fikk',0,0,'get'),row('fikk',1,1,''),row('får',1,1,'other'),row('fikk',3,3,'other')),'get -');
});
test('catalog lookup candidate cannot override a direct parser match or bind half of an overlap',()=>{
  assert.equal(ids('a b c',row('b c',1,2,'bc',undefined,'candidate_generator_catalog_lookup'),row('a b',0,1,'ab')),'ab ab -');
});
test('network and probe rows do not annotate text',()=>{
  assert.equal(ids('a b',row('a b',0,1,'ab',undefined,'lexeme360_network_candidate'),row('b',1,1,'b',undefined,'surface_as_lemma_probe')),'- -');
});
test('invalid component indices do not consume the pronoun',()=>{
  for(const c of [null,[],[1,1,3],[1,4],[1,3,2],[1,2.5,3],'1,3'])
    assert.equal(ids('Jeg fikk det til',row('fikk det til',1,3,'x',c),row('det',2,2,'obj')),'- - obj -');
});
test('usage_context survives serialization of the audit item',()=>{
  const planned={match_type:'expression',normalized_lemma:'få til',surface_form:'fikk det til',token_start:1,token_end:3,
    usage_context:{component_positions:[1,3]}};
  const {rows}=buildIntakeRows([planned],'test','probe','probe');
  assert.equal(rows[0].check_query,'få til');
  const occurrence=readingOccurrence({...rows[0],...rows[0].result_summary},{id:'manage'});
  assert.equal(ids('Jeg fikk det til',occurrence),'- manage - manage');
});
