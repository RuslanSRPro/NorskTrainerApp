import test from 'node:test';
import assert from 'node:assert/strict';
import { naobDeclaredPos,parseNaobArticle,parseNaobSenses } from '../_shared/d10-naob-forms.ts';
import { selectNaobSenses } from '../ai-enrichment-worker/source-cascade.ts';
import { aiReviewOutcome } from '../_shared/ai-review-outcome.ts';
import { LEXIN_AI_TRANSLATION_VERSION as VERSION,carryLexinAiTranslations,carriedTranslationState } from '../_shared/lexin-ai-translation-carry.ts';
import { removeSupersededTranslationReview } from '../_shared/problem-list-policy.ts';
import { problemDetailText } from '../../../constants/reviewReasons.ts';
(globalThis as any).Deno ??= {env:{get:()=>undefined}};
const html=`<article><span class="oppslagsord">bare</span><div class="ordklasseledd inline-eske"><span>adverb</span>, <span>subjunksjon</span> (tradisjonelt: underordnende konjunksjon)</div>
BETYDNING OG BRUK
<div id="10"><div><div class="betydning"><span class="betydningnr">1</span><div class="betydningsskiller inline-eske">adverb</div></div></div></div>
<div id="11"><div><div class="betydning"><span class="betydningnr">1.1</span><div class="inline-eske">ikke annet enn</div></div></div></div>
<div id="20"><div><div class="betydning"><span class="betydningnr">2</span><div class="betydningsskiller inline-eske">subjunksjon</div></div></div></div>
<div id="21"><div><div class="betydning"><span class="betydningnr">2.1</span><div class="inline-eske">bortsett fra at</div></div></div></div></article>`;
test('NAOB explicit labels are a set; historical conjunction alias is not a third POS',()=>{
 assert.deepEqual(naobDeclaredPos('adverb, subjunksjon (tradisjonelt: underordnende konjunksjon)'),['adverb','subjunction']);
 assert.deepEqual(naobDeclaredPos('verbalsubstantiv'),[]);
 assert.deepEqual(naobDeclaredPos('adverb'),['adverb']);
});
test('multi-POS article keeps the primary morphology label and records both POS',()=>{
 const a=parseNaobArticle(html);assert.equal(a.pos,'adverb');assert.deepEqual(a.pos_bases,['adverb','subjunction']);
});
test('sense ownership follows explicit numbered grammar sections',()=>{
 const senses=parseNaobSenses(html);
 assert.equal(senses.find(s=>s.sense_id==='11')?.pos,'adverb');assert.equal(senses.find(s=>s.sense_id==='21')?.pos,'subjunction');
});
test('AI gets only definitions belonging to its requested POS',()=>{
 const parsed=[{slug:'bare_3',article:parseNaobArticle(html)}];
 const a=selectNaobSenses('bare','adverb',parsed),b=selectNaobSenses('bare','subjunction',parsed);
 assert.equal(a.status,'one');assert.equal(b.status,'one');
 assert.match((a as any).text,/ikke annet enn/);assert.doesNotMatch((a as any).text,/bortsett fra at/);
 assert.match((b as any).text,/bortsett fra at/);assert.doesNotMatch((b as any).text,/ikke annet enn/);
});
test('unscoped multi-POS gloss is never borrowed for another POS',()=>{
 const a=parseNaobArticle(html.replace(/<div class="betydningsskiller inline-eske">[^<]*<\/div>/g,''));
 assert.equal(selectNaobSenses('bare','subjunction',[{slug:'bare_3',article:a}]).status,'none');
});
test('old Lexin review version requires recheck even when its context is unchanged',()=>{
 const row={language_code:'nb',example_text:'Det er bare å stige på.',translation_uk:null,enrichment_evidence:{}};
 const old={...row,translation_uk:'Треба лише зайти.',enrichment_evidence:{ai_translation:{version:'d10_lexin_example_ai_translation_v1',translation_value:'Треба лише зайти.'}}};
 const result=carryLexinAiTranslations([row],[old]);assert.equal(result.recheck,1);assert.equal(result.carried,0);
 assert.ok((result.rows[0].enrichment_evidence as any).ai_translation_recheck);assert.notEqual(VERSION,'d10_lexin_example_ai_translation_v1');
 assert.equal(carriedTranslationState({ai_translation:{version:'d10_lexin_example_ai_translation_v1',carried_over_at:'x',review:{approved_proposal:{context:{}}}}},'{}'),'not_carried');
});
test('current review version and unchanged context can still reuse a translation',()=>{
 assert.equal(carriedTranslationState({ai_translation:{version:VERSION,carried_over_at:'x',review:{approved_proposal:{context:{a:1}}}}},'{"a":1}'),'same_context');
});
test('job ledger stores the internal refusal structurally, including a long diagnostic',()=>{
 const diagnostic={refusal:{code:'NO_OWN_MEANING_FOR_POS',reason:'No own noun sense'},article_without_explanation_ids:['18087'],padding:'x'.repeat(3000)};
 const out:any=aiReviewOutcome([JSON.stringify({error:'AI_NO_TRANSLATION_RETURNED',sense_diagnostic:diagnostic})]);
 assert.deepEqual(out.ai_review.refusal,diagnostic.refusal);assert.equal(out.ai_review.sense_diagnostic.padding.length,3000);
 assert.deepEqual(aiReviewOutcome('not JSON'),{});
});
test('one structured root replaces only its own generic translation-review row',()=>{
 const rows:any[]=[{lexeme_id:'a',code:'TRANSLATION_REVIEW'},{lexeme_id:'b',code:'TRANSLATION_REVIEW'},{lexeme_id:'a',code:'OTHER_ERROR'}];
 removeSupersededTranslationReview(rows,{lexeme_id:'a',reason:'ai_rejected',detail:JSON.stringify({code:'AI_NO_TRANSLATION_RETURNED',refusal:{code:'NO_OWN_MEANING_FOR_POS'}})});
 assert.deepEqual(rows.map(x=>x.code),['TRANSLATION_REVIEW','OTHER_ERROR']);assert.equal(rows[0].lexeme_id,'b');
});
test('root refusal and missing fields have a readable report explanation',()=>{
 const text=problemDetailText('ai_rejected',JSON.stringify({code:'AI_NO_TRANSLATION_RETURNED',refusal:{code:'NO_OWN_MEANING_FOR_POS'},missing_fields:['no_translation','no_example']}),'ua');
 assert.match(text!,/немає власного/);assert.match(text!,/немає прикладу/);
});
test('spare example detail stays visible without an error label',()=>{
 assert.equal(problemDetailText('example_reserve',JSON.stringify({examples:[{example_nb:'jeg har bare ei krone igjen'}]}),'ua'),'«jeg har bare ei krone igjen»');
});
test('NAOB verifier confirms the secondary POS from an opened article, never from a search row alone',async()=>{
 const saved=globalThis.fetch,deno=(globalThis as any).Deno;let failArticles=false;
 (globalThis as any).Deno={env:{get:(key:string)=>key==='SUPABASE_URL'?'https://test.invalid':key==='SUPABASE_SERVICE_ROLE_KEY'?'test':undefined}};
 const listing='<h3><a class="page_wordLink_x" href="/ordbok/bare_3">bare</a></h3><div class="page_shortHtml_x"><div class="shortform"><span class="ordklasse-shortform">adverb, subjunksjon (tradisjonelt: underordnende konjunksjon)</span>Viser treff 1 til 1 av 1 totalt';
 try{globalThis.fetch=async(url:any)=>String(url).includes('/rest/v1/rpc/')?new Response(JSON.stringify({allowed:true})):String(url).includes('/ordbok/')?(failArticles?new Response('',{status:503}):new Response(html)):new Response(listing);
  const {checkNAOBLive}=await import('../verification/adapters/naob.ts');
  const found=await checkNAOBLive('bare','bare','subjunction');assert.equal(found.registered_entry,true,JSON.stringify(found));assert.equal(found.pos_scope?.pos_match,'match');
  assert.deepEqual(found.pos_scope?.found_pos,['adverb','subjunction']);
  assert.ok((found.raw_preview as any).naob_articles[0].senses.every((s:any)=>s.pos==='subjunction'));
  failArticles=true;
  const failed=await checkNAOBLive('bare','bare','subjunction');assert.equal(failed.registered_entry,false);
 }finally{globalThis.fetch=saved;(globalThis as any).Deno=deno;}
});
test('a dictionary usage explanation remains a meaning, while a bare grammar label does not',()=>{
 const a=parseNaobArticle(html.replace('<div class="inline-eske">bortsett fra at</div>','<div class="betydningsskiller inline-eske">brukt for å uttrykke betingelse</div>'));
 const scoped=a.senses_by_pos?.subjunction??[];
 assert.ok(scoped.some(s=>s.definition==='brukt for å uttrykke betingelse' && s.definition_origin==='usage_explanation'));
 assert.ok(!scoped.some(s=>s.definition==='subjunksjon'));
});
