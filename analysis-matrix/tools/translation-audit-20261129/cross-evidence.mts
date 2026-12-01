import {chooseFallbackSource} from 'file:///C:/Users/subbo/NorskTrainerApp/supabase/functions/ai-enrichment-worker/source-cascade.ts';
import {noArticleBlocker,twoTranslationsAllowed} from 'file:///C:/Users/subbo/NorskTrainerApp/supabase/functions/ai-enrichment-worker/pos-sense-guard.ts';
import {expressionContext,expressionSourceSenses,sameNaobExpression} from 'file:///C:/Users/subbo/NorskTrainerApp/supabase/functions/ai-enrichment-worker/expression-quality.ts';
import {planKeptPairs} from 'file:///C:/Users/subbo/NorskTrainerApp/supabase/functions/ai-enrichment-worker/main-sense-plan.ts';
type Case={group:string,id:string,input:unknown,expected:unknown,actual:unknown,passed:boolean};
const out:Case[]=[];
const record=(group:string,id:string,input:unknown,expected:unknown,actual:unknown)=>out.push({group,id,input,expected,actual,passed:JSON.stringify(expected)===JSON.stringify(actual)});
// Independent declarative contract: an own structured record beats an excerpt; Lexin with UK wins over Wiki.
for(const lexin of [null,'own lexin definition','own lexin definition; Lexin uk translation: переклад'])
 for(const wiki of [null,'own wiki definition'])for(const wx of [null,'wiki excerpt'])for(const lx of [null,'lexin excerpt']) {
  const offers={lexinSenses:lexin,wiktionarySenses:wiki,wiktionaryExcerpt:wx,lexinExcerpt:lx};
  const priority=[{step:'lexin',text:lexin,rank:lexin?.includes('translation:')?1:3},{step:'wiktionary',text:wiki,rank:2},
   {step:'wiktionary',text:wx,rank:4},{step:'lexin',text:lx,rank:5}].filter(x=>x.text).sort((a,b)=>a.rank-b.rank);
  const chosen=chooseFallbackSource(offers);record('word_fallback',String(out.length),offers,
   priority.length?{step:priority[0].step,text:priority[0].text}:{step:'none',text:null},{step:chosen.step,text:chosen.text});
 }
// Admission is tested at its actual exported boundary, not by reimplementing a pipeline.
const states=[
 {name:'missing',value:null,reason:'NO_ARTICLE_ORDBOKENE_NOT_ANSWERED'},
 {name:'pending',value:{status:'pending'},reason:'NO_ARTICLE_ORDBOKENE_NOT_ANSWERED'},
 {name:'failed',value:{status:'failed',quality:'error'},reason:'NO_ARTICLE_ORDBOKENE_NOT_ANSWERED'},
 {name:'negative_partial',value:{status:'partial',found:false,quality:'not_found'},reason:null},
 {name:'negative_done',value:{status:'done',found:false,quality:'not_found'},reason:null},
 {name:'own_article',value:{status:'done',found:true},reason:'NO_ARTICLE_ARTICLE_EXISTS'},
 {name:'registered',value:{status:'done',registered_entry:true},reason:'NO_ARTICLE_ARTICLE_EXISTS'},
 {name:'ambiguous',value:{status:'partial',quality:'not_found',evidence:{raw_preview:{candidate_article_ids:['1','2']}}},reason:'NO_ARTICLE_AMBIGUOUS_ARTICLES'}
];
for(const pos of [null,'noun'])for(const homograph of ['', 'II'])for(const sibling of [false,true])for(const state of states){
 const expected=!pos?'NO_ARTICLE_POS_REQUIRED':homograph?'NO_ARTICLE_NOT_FOR_SECOND_CARD':sibling?'NO_ARTICLE_NOT_FOR_HOMOGRAPH_GROUP':state.reason;
 record('word_admission',String(out.length),{pos,homograph,sibling,source:state.name},expected,noArticleBlocker({Ordbokene:state.value},pos,homograph,sibling));
}
// Every structured learner record varies state, presence, own definition, lemma and Wiki domain.
for(const source of ['Lexin','Wiktionary'])for(const status of ['done','partial','failed','pending'])
 for(const found of [true,false])for(const definition of ['none','nb','uk'])for(const exact of [true,false])
 for(const domain of source==='Wiktionary'?[true,false]:[true]) {
  const sense={kind:'entry',lemma:exact?'ta vare på':'ta del i',pos:'expression',entry_id:'17',sense_id:'17',sense_no:'1',
   definition:definition==='nb'?'passe på noe':'',definition_uk:definition==='uk'?'дбати про щось':''};
  const ev={[source]:{status,found,evidence:{evidence_label:domain?'Wiktionary (no. domain)':'Wiktionary (en. domain)',senses:[sense]}}};
  record('expression_record_gate',String(out.length),{source,status,found,definition,exact,domain},
   status==='done'&&found&&definition!=='none'&&exact&&domain?1:0,expressionSourceSenses(ev,'ta vare på').length);
 }
// All 32 subsets of the five sources, with and without own definitions.
const sources=['Ordbokene','NAOB','Lexin','Wiktionary','Språkrådet'];
const definedContexts=new Map<number,any>();
for(let mask=0;mask<32;mask++)for(const definitions of [false,true]) {
 const ev:any={};const row:any={id:'fixture-expression',lemma:'ta vare på',pos:'expression',raw_sources:{source:'NAOB',source_type:'uttrykk',glosses:[]}};
 sources.forEach((source,n)=>{if(!(mask&(1<<n)))return;
  ev[source]={status:'done',found:true,registered_entry:true,whole_unit_match:true,article_id:'42',evidence:{original_quality:'registered_entry',evidence_label:'Wiktionary (no. domain)',senses:[]}};
  if(definitions&&source==='Ordbokene') row.ordbokene_own_records=[{id:'own-record',lemma:row.lemma,candidate_article_id:'42',candidate_dictionary_code:'bm',parent_article_id:'1',definition_preview:'passe på'}];
  if(definitions&&source==='NAOB') row.raw_sources.glosses=[{type:'direct',naob_form:row.lemma,slug:'vare',gloss:'beholde'}];
  if(definitions&&['Lexin','Wiktionary'].includes(source)) ev[source].evidence.senses=[{kind:'entry',lemma:row.lemma,pos:'expression',entry_id:'17',sense_id:'17',sense_no:'1',definition:source==='Lexin'?'ta hånd om':'bevare'}];
 });row.verification_evidence=ev;
 let actual:string;try{const c=JSON.parse(expressionContext(row));actual=c.no_definition?'approximate_context':'own_definition_context';if(definitions)definedContexts.set(mask,c);}catch{actual='blocked';}
 const registered=(mask&15)!==0;
 record('expression_source_subsets',String(mask)+':'+definitions,{sources:sources.filter((_,n)=>mask&(1<<n)),definitions},
  !registered?'blocked':definitions?'own_definition_context':'approximate_context',actual);
}
// Cross-source content may be a hint, but a second translation must not come from another basis.
for(let a=0;a<4;a++)for(let b=a+1;b<4;b++) {
 const combined=definedContexts.get((1<<a)|(1<<b));
 record('basis_isolation',sources[a]+' + '+sources[b],{sources:[sources[a],sources[b]],senses:combined.senses??[]},false,
  twoTranslationsAllowed(combined,{sense_refs:(combined.senses??[]).map((s:any)=>s.ref),translation_ua:['дбати','зберігати'],translation_en:['care for','keep']}));
}
for(const [source,card,expected] of [['gå (under) seil','gå seil',true],['gå (under) seil','gå under seil',true],
 ['[kikke|se] på','se på',true],['kikke/se på','se på',true],['se på','[kikke|se] på',false],['ta noe(n) alvorlig','ta noen alvorlig',true]] as const)
 record('variant_proof',source+' -> '+card,{source,card},expected,sameNaobExpression(source,card));
for(const basis of ['Ordbokene','Lexin','expression'])for(const previous of ['1','2']) {
 const refs=basis==='Ordbokene'?['42:1','42:2']:basis==='Lexin'?['lexin:1','lexin:2']:['naob:one','naob:two'];
 const source:any=basis==='Ordbokene'?{dictionary:'bm',article_id:'42',definitions:['one','two'],senses:refs.map(sense_id=>({sense_id}))}:
  basis==='Lexin'?{basis_source:'Lexin',sources:{Lexin:refs.map(ref=>`sense ${ref}: meaning; Lexin uk translation: переклад`).join(' | ')}}:
  {basis:'expression',definitions:['one','two'],senses:refs.map(ref=>({ref,definition:ref}))};
 source.previous_main_sense=refs[Number(previous)-1];
 for(const state of ['first','reverse','foreign','only_second']) {
  const uk=state==='reverse'?[refs[1],refs[0]]:state==='only_second'?[refs[1]]:refs;
  const en=state==='foreign'?['foreign:1','foreign:2']:uk;
  const actual=planKeptPairs(source,uk.map(sense=>({translation:'uk',sense})),en.map(sense=>({translation:'en',sense})));
  record('G7_basis_old_pairs',basis+':'+previous+':'+state,{basis,previous,state},
   state==='first'?'keep':state==='reverse'?'reorder':'regenerate',actual.action);
 }
}
const counts={cases:out.length,passed:out.filter(x=>x.passed).length,failed:out.filter(x=>!x.passed).length};
await Deno.writeTextFile(new URL('cross-results.json',import.meta.url),JSON.stringify({counts,cases:out},null,2));
console.log(JSON.stringify({counts,failures:out.filter(x=>!x.passed)},null,2));
