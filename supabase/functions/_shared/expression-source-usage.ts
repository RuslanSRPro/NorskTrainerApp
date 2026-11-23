import {decodeHtmlEntities} from './html-entities.ts';
import {renderOrdbokeneContent} from './d10-ordbokene-examples.ts';
import {parseNaobArticle} from './d10-naob-forms.ts';
import {expressionParentQueries} from './naob-expression-heads.ts';

export type ExpressionUsageRecord={kind:'exact_source_usage';expression_lemma:string;source:string;url:string;
 source_id:string;text:string;matched_expression:string;source_fetched_at:string;source_sha256:string};
const key=(s:string)=>s.normalize('NFC').toLocaleLowerCase('nb-NO').trim().replace(/^å\s+/,'').replace(/\s+/g,' ');
const words=(s:string)=>key(s).match(/[\p{L}\p{N}]+/gu)??[];
// Usage evidence (2 stars) can be a real example in a nested source article.
// It never inherits that article's registration or definition for this unit.
function allSourceExamples(node:unknown,out=new Set<string>()):Set<string>{
 if(Array.isArray(node)){for(const x of node)allSourceExamples(x,out);return out;}
 if(!node||typeof node!=='object')return out;
 const r=node as Record<string,unknown>;
 if(r.type_==='example'){const text=renderOrdbokeneContent(r.quote);if(text)out.add(text);return out;}
 for(const v of Object.values(r))allSourceExamples(v,out);
 return out;
}
export function usageContainsExpression(text:string,expression:string){
 const phrase=words(expression);if(phrase.length<2)return false;
 const escaped=phrase.map(w=>w.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')).join('\\s+');
 // A sentence boundary must not manufacture an expression out of adjacent sentences.
 return new RegExp(`(^|[^\\p{L}\\p{N}])${escaped}(?![\\p{L}\\p{N}])`,'u').test(key(text));
}
export function usageRecords(texts:string[],expression:string,source:string,sourceId:string,url:string,
 fetchedAt:string,hash:string,firstForms:string[]=[]):ExpressionUsageRecord[]{
 const lemma=key(expression),parts=lemma.split(' ');
 const variants=[lemma,...firstForms.map(f=>[key(f),...parts.slice(1)].join(' '))];
 return [...new Set(texts)].filter(t=>t.length<=1200).flatMap(text=>{
  const matched=variants.find(v=>usageContainsExpression(text,v));
  return matched?[{kind:'exact_source_usage' as const,expression_lemma:lemma,source,url,source_id:sourceId,text,
   matched_expression:matched,source_fetched_at:fetchedAt,source_sha256:hash}]:[];
 }).slice(0,3);
}
export function naobUsageRecords(html:string,expression:string,slug:string,url:string,at:string,hash:string){
 const parsed=parseNaobArticle(html);if(parsed.status!=='ok')return [];
 const start=html.indexOf('class="oppslagsord"'),end=html.indexOf('</article>',start);
 if(start<0||end<0)return [];
 const body=html.slice(start,end);
 const texts=[...body.matchAll(/<div class="(?:redeks|sitat) inline-eske">([\s\S]*?)<\/div>/g)]
  .map(m=>decodeHtmlEntities(m[1].replace(/<[^>]*>/g,' ')).replace(/\s+/g,' ').trim());
 const first=key(expression).split(' ')[0];
 const forms=parsed.headword===first&&parsed.pos==='verb'?parsed.forms.filter(f=>!f.derived_rule)
  .flatMap(f=>[...f.primary_values,...f.alternative_values]):[];
 return usageRecords(texts,expression,'NAOB',slug,url,at,hash,forms);
}
export function ordbokeneUsageRecords(payload:any,expression:string,id:string,at:string,hash:string){
 const first=key(expression).split(' ')[0];
 const entries=(payload?.lemmas??[]).filter((e:any)=>key(e.lemma??'')===first);
 const forms=entries.flatMap((e:any)=>(e.paradigm_info??[]).filter((p:any)=>p.to==null&&p.tags?.includes('VERB'))
  .flatMap((p:any)=>(p.inflection??[]).map((f:any)=>f.word_form).filter((f:any)=>typeof f==='string')));
 return usageRecords([...allSourceExamples(payload?.body)],expression,'Ordbokene',id,
  `https://ord.uib.no/bm/article/${id}.json`,at,hash,forms);
}
// Only the explicitly marked source-check contract can enable the 2-star path.
export function expressionUsageEvidence(evidence:any,expression:string):ExpressionUsageRecord[]{
 return ['Ordbokene','NAOB'].flatMap(source=>{
  const e=evidence?.[source];if(e?.status!=='done'||e?.found!==true||e?.usage_match!==true)return [];
  const records=e?.evidence?.raw_preview?.usage_records;
  if(!Array.isArray(records))return [];
  return records.filter(r=>r?.kind==='exact_source_usage'&&r.source===source&&key(r.expression_lemma??'')===key(expression)&&
   typeof r.text==='string'&&typeof r.source_sha256==='string'&&/^[a-f0-9]{64}$/.test(r.source_sha256)&&
   Number.isFinite(Date.parse(r.source_fetched_at))&&
   words(r.matched_expression??'').slice(1).join(' ')===words(expression).slice(1).join(' ')&&
   usageContainsExpression(r.text,r.matched_expression??'')&&
   (source==='NAOB'?/^https:\/\/naob\.no\/ordbok\//:/^https:\/\/ord\.uib\.no\/bm\/article\/\d+\.json$/).test(r.url??''));
 }).slice(0,4);
}

export async function discoverOrdbokeneUsage(expression:string,fetchJson:(url:string)=>Promise<any>,
 save?: (payload:any,id:string)=>Promise<Record<string,unknown>>):Promise<ExpressionUsageRecord[]>{
 const records:ExpressionUsageRecord[]=[];
 for(const parent of expressionParentQueries(expression)){
  let found=await fetchJson(`https://ord.uib.no/api/articles?w=${encodeURIComponent(parent)}&dict=bm&scope=e`);
  let ids=Array.isArray(found?.articles?.bm)?found.articles.bm:[];
  if(!ids.length){found=await fetchJson(`https://ord.uib.no/api/articles?w=${encodeURIComponent(parent)}&dict=bm&scope=i`);
   ids=Array.isArray(found?.articles?.bm)?found.articles.bm:[];}
  if(ids.length>4)continue; // broad/ambiguous parent lookup is not proof
  for(const id of [...new Set<string>((ids as unknown[]).map(String))]){
   if(!/^\d+$/.test(id))continue;
   const payload=await fetchJson(`https://ord.uib.no/bm/article/${id}.json`);
   if(String(payload?.article_id)!==id||!(payload?.lemmas??[]).some((e:any)=>key(e.lemma??'')===parent||
    (e.paradigm_info??[]).some((p:any)=>p.to==null&&(p.inflection??[]).some((f:any)=>key(f.word_form??'')===parent))))continue;
   const texts=[...allSourceExamples(payload.body)];
   // Do not persist unrelated parent articles just to inspect their examples.
   const rough=ordbokeneUsageRecords(payload,expression,id,new Date().toISOString(),'');
   if(!texts.length||!rough.length)continue;
   const snapshot=save?await save(payload,id):null;
   const hash=snapshot?.json_sha256??Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',
    new TextEncoder().encode(JSON.stringify(payload)))),b=>b.toString(16).padStart(2,'0')).join('');
   records.push(...ordbokeneUsageRecords(payload,expression,id,String(snapshot?.fetched_at??new Date().toISOString()),String(hash)));
  }
 }
 return records.slice(0,4);
}
