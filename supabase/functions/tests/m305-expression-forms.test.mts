import { expandExpressionVariants } from '../_shared/expression-variants.ts';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { planItems } from '../analyze-text/grammar-parser.ts';
import { toSurfaceResolution } from '../analyze-text/surface-resolver-v2.ts';
import { generateExpressionCandidates } from '../analyze-text/candidate-generator.ts';
import { sentenceEndTokens } from '../analyze-text/grammar-parser.ts';

const maps = {presensToInfinitiv: new Map([['får','få']]), perfektumToInfinitiv: new Map([['fått','få']])};
function verb(lemma='få', form='preterite') {
  return toSurfaceResolution({lexeme_id:lemma, lemma, pos:'verb', form_types:[form],
    base_priority:null, sources:['ordbokene'], candidate_count:1, resolution_status:'resolved', base_confidence:'high', evidence:[]});
}
const entries = ['få øye på','få til','få det','ta med','skrive ned','slå av','få tak i'];
async function run(text:string, rows=[verb()], keys=entries) {
  const dict = new Map(keys.map(key=>[key,{id:key,lemma:key,display_form:key,normalized_key:key,
    pos:'expression',expression_subtype:null,token_len:key.split(' ').length}] as const));
  const calls:string[]=[];
  const items=await planItems(text,dict,maps,async word=>{
    calls.push(word);
    return /^(fikk|tok|skriv|slås|skrev)$/i.test(word) ? rows : [];
  });
  return {items,calls,ids:items.filter(x=>x.match_type==='expression').map(x=>x.expression_id)};
}
test('V2 preterite resolves a registered expression once with original span',async()=>{
  const {items,calls,ids}=await run('Jeg fikk øye på en bil.');
  assert.deepEqual(ids,['få øye på']);
  assert.deepEqual(calls,['Jeg','fikk','en','bil']);
  assert.deepEqual(items.map(x=>[x.token_start,x.token_end]),[[0,0],[1,3],[4,4],[5,5]]);
  assert.equal(items[1].raw_input,'fikk øye på');
  assert.equal(generateExpressionCandidates(items,sentenceEndTokens('Jeg fikk øye på en bil.')).length,0);
});
for(const [text,key,lemma,form] of [
  ['Jeg fikk tak i ham.','få tak i','få','preterite'],
  ['Jeg tok med mat.','ta med','ta','preterite'],
  ['Jeg skrev ned svaret.','skrive ned','skrive','preterite'],
  ['Skriv ned svaret.','skrive ned','skrive','imperative'],
  ['Lyset slås av.','slå av','slå','present_passive'],
  ['Jeg får øye på en bil.','få øye på','få','present'],
  ['Jeg har fått øye på en bil.','få øye på','få','past_participle'],
  ['Jeg kan få det.','få det','få','infinitive'],
  ['Jeg fikk det.','få det','få','preterite'],
]) test(text,async()=>assert.deepEqual((await run(text,[verb(lemma,form)])).ids,[key]));
for(const text of ['Jeg fikk en gave.','Jeg fikk det til.','Jeg fikk. Øye på en bil.','Jeg fikk tak. I morgen.','Jeg fikk.'])
  test(text,async()=>assert.deepEqual((await run(text)).ids,[]));
test('no guessing on missing evidence, nonverb or ambiguity',async()=>{
  for(const rows of [[],[verb(),verb('se')],[{...verb(),pos:'noun'}],[{...verb(),grammatical_features:{}}]])
    assert.deepEqual((await run('Jeg fikk øye på en bil.',rows)).ids,[]);
});
test('exact dictionary entry wins',async()=>{
  assert.deepEqual((await run('Jeg fikk tak i ham.',[verb()],[...entries,'fikk tak i'])).ids,['fikk tak i']);
});
test('a single winner after contextual ranking can still hide homonyms',async()=>{
  const row=verb();
  row.grammatical_features.v2_candidate_count=2;
  assert.deepEqual((await run('Jeg fikk tak i ham.',[row])).ids,[]);
});
test('both spellings retain the same catalog identity and notation',async()=>{
  const lemma='få [tak|fatt] i';
  const entry={id:'catalog',lemma,normalized_key:lemma,display_form:lemma,pos:'expression',token_len:3,expression_subtype:null};
  const dict=new Map(expandExpressionVariants(lemma,{slash:true,edgeOptional:'both'}).map(k=>[k,entry] as const));
  for(const noun of ['tak','fatt']) {
    const items=await planItems('Jeg fikk '+noun+' i ham.',dict,maps,async w=>w==='fikk'?[verb()]:[]);
    assert.equal(items[1].expression_id,'catalog');
    assert.equal(items[1].normalized_lemma,lemma);
  }
});
test('a dictionary prefix plus competing particle never claims the object on the new path',async()=>{
  assert.deepEqual((await run('Jeg tok den med.',[verb('ta')],['ta den','ta med'])).ids,[]);
});
