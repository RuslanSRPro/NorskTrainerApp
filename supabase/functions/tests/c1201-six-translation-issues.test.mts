import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { planItems } from '../analyze-text/grammar-parser.ts';
import { noArticleContext, ARTICLE_WITHOUT_EXPLANATION, senseRefusalDiagnostic, unchangedFormCheck, reviewDecisions, reviewGenerated, sourceSenseError } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { selectNorwegianExample } from '../_shared/example-evidence.ts';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8');
const context = (lemma='bare',pos='adverb') => JSON.stringify({dictionary:'bm',article_id:'1',lemma,pos,definitions:['bare'],examples:[]});
const input = (overrides:any={}) => ({ref:0,lemma:'bare',pos:'adverb',context:context(),missing:['example'],answer:{example_nb:'det er bare å stige på',example_translation_ua:'просто заходьте',example_highlights_nb:['bare'],example_highlights_uk:['просто']},...overrides});
const verdict = (overrides:any={}) => ({ref:0,lemma:'bare',pos:'adverb',translation_supported:true,example_supported:true,target_realized:true,form_supported:true,highlights_supported:true,supported:true,reason:'Fits.',...overrides});
test('1: a known whole expression without a card is planned as one expression, not three tokens',async()=>{
 const key='først og fremst',id='db147a8d-75cb-4fe4-881d-7504fc58147f';
 const rows=new Map([[key,{id,lemma:key,display_form:key,normalized_key:key,pos:'expression',expression_subtype:'ordbokene_sub_article',token_len:3}]]);
 const items=await planItems(key,rows,{presensToInfinitiv:new Map(),perfektumToInfinitiv:new Map()},async()=>[],{isolatedMode:true});
 assert.equal(items.length,1);assert.equal(items[0].expression_id,id);assert.equal(items[0].match_type,'expression');
 const src=read('../analyze-text/index.ts');assert.ok(src.includes(".or('lexeme_id.not.is.null,ordbokene_status.eq.sub_article')"));
});
test('2: unchanged adverb needs no inflection table',()=>assert.equal(unchangedFormCheck(input()),'supported'));
test('2: missing target and related verb form do not pass',()=>{
 assert.equal(unchangedFormCheck(input({answer:{example_nb:'det er lett'}})),'unsupported');
 assert.equal(unchangedFormCheck(input({lemma:'lyse',context:context('lyse'),answer:{example_nb:'Sola lyser klart.'}})),'unsupported');
});
test('2: exact form never overrides the semantic reviewer or a negative form verdict',()=>{
 assert.notEqual(reviewDecisions([input()],[verdict({example_supported:false})]).get(0),null);
 assert.notEqual(reviewDecisions([input()],[verdict({form_supported:false})]).get(0),null);
});
test('2: reviewer receives form-only evidence and an explicit rule, without a live model call',async()=>{
 const before=globalThis.fetch,deno=(globalThis as any).Deno;let prompt='';
 try{
  (globalThis as any).Deno={env:{get:(k:string)=>k==='GEMINI_API_KEY'?'test':undefined}};
  globalThis.fetch=async(_url:any,init:any)=>{prompt=JSON.parse(init.body).contents[0].parts[0].text;return new Response(JSON.stringify({candidates:[{finishReason:'STOP',content:{parts:[{text:JSON.stringify([verdict()])}]}}]}));};
  const d=await reviewGenerated([input()]);assert.equal(d.get(0),null);assert.match(prompt,/absence of an inflection table is NOT/);assert.match(prompt,/"unchanged_form_check":"supported"/);
 }finally{globalThis.fetch=before;(globalThis as any).Deno=deno;}
});
test('3: frisk refusal retains confirmed article IDs and separately scoped expression usage',()=>{
 const usage=[{expression:'på ny frisk',explanations:['på nytt','med nye krefter'],examples:['begynne på ny frisk']}];
 const c=noArticleContext('frisk','noun',{}, {allowEmpty:true,note:ARTICLE_WITHOUT_EXPLANATION,articleIds:['18087'],subArticleUsage:usage});
 const d=senseRefusalDiagnostic(input({lemma:'frisk',pos:'noun',context:c,missing:['translation_ua'],answer:{translation_ua:[],refusal_code:'NO_OWN_MEANING_FOR_POS'}}));
 assert.equal(d.article_id,null);assert.deepEqual(d.article_without_explanation_ids,['18087']);assert.deepEqual(d.usage_in_expressions,usage);assert.equal(d.basis_kind,'none');assert.deepEqual(JSON.parse(c).definitions,[]);
});
const paired=(field='kept_english_translation')=>input({context:JSON.stringify({...JSON.parse(context()),[field]:'only'}),missing:['translation_ua'],answer:{translation_ua:['лише']}});
test('4: another language cannot approve an incompatible or unchecked main sense',()=>{
 for(const key of ['kept_english_translation','kept_ukrainian_translation']){
  assert.equal(reviewDecisions([paired(key)],[verdict({language_pair_supported:false})]).get(0),'AI_EXISTING_LANGUAGE_SENSE_MISMATCH');
  assert.notEqual(reviewDecisions([paired(key)],[verdict()]).get(0),null);
  assert.equal(reviewDecisions([paired(key)],[verdict({language_pair_supported:true})]).get(0),null);
 }
});
test('4: retaining one language never permits an unpaired second translation',()=>{
 assert.equal(sourceSenseError(paired()),null);
 assert.equal(sourceSenseError({...paired(),answer:{translation_ua:['лише','просто']}}),'AI_SINGLE_TRANSLATION_REQUIRED');
 assert.ok(!read('../ai-enrichment-worker/index.ts').includes('Translate from this existing English meaning, not directly from Norwegian'));
});
test('5: app already uses canonical SQL output; evidence rows must not be deleted to deduplicate text',()=>{
 assert.match(read('../../../services/api.ts'),/get_canonical_lexeme_translations_v1/);
});
test('6: English examples never become Norwegian candidates',()=>{
 const english=['fresh air','keen wind','just walk in','first and foremost'].map((example_text,i)=>({id:String(i),example_text,language_code:'en',translation_uk:null,source:'lexin'}));
 assert.equal(selectNorwegianExample(english),null);
 const nb={id:'nb',language_code:'nb',example_text:'frisk luft',translation_uk:'свіже повітря',source:'lexin'};
 assert.equal(selectNorwegianExample([...english,nb]),nb);
});
test('6: pending highlights do not retroactively invalidate accepted example semantics',()=>{
 assert.equal(reviewDecisions([input()],[verdict({highlights_supported:false})]).get(0),null);
});
import { ENRICHMENT_REVIEW_PATTERN } from '../_shared/d10-review-decisions.ts';
test('4: language mismatch is a card review outcome, never an unknown job failure',()=>{
 assert.equal(ENRICHMENT_REVIEW_PATTERN.test('AI_EXISTING_LANGUAGE_SENSE_MISMATCH'),true);
 assert.match(read('../ai-enrichment-worker/index.ts'),/await attachRetainedLanguage\(supabase, p\.candidate, p\.missing\)/);
 assert.match(read('../ai-enrichment-worker/index.ts'),/await attachRetainedLanguage\(supabase, candidate, missing\)/);
 assert.ok(!read('../ai-enrichment-worker/index.ts').includes('translate FROM that English'));
});
test('invalid source context remains a classified refusal rather than throwing',()=>{
 assert.equal(reviewDecisions([input({context:'not json'})],[verdict()]).get(0),'AI_SOURCE_CONTEXT_INVALID');
});
test('unchanged form check applies to each supported invariant POS, never guesses noun or verb forms',()=>{
 for(const pos of ['adverb','preposition','conjunction','subjunction','interjection'])
  assert.equal(unchangedFormCheck(input({pos,context:context('bare',pos)})),'supported');
 for(const pos of ['noun','verb','adjective']) assert.equal(unchangedFormCheck(input({pos})),'not_applicable');
});

test('unchanged multiword lemma is not rejected merely because tokenisation splits it',()=>{
 assert.equal(unchangedFormCheck(input({lemma:'i dag',context:context('i dag'),answer:{example_nb:'Jeg kommer i dag.'}})),'supported');
});
