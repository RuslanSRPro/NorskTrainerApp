import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { componentMorphology } from '../ai-enrichment-worker/example-source-context.ts';

const source = readFileSync(new URL('../pipeline-supervisor/index.ts',import.meta.url),'utf8');
const start = source.indexOf('async function updateJobStatus(');
const body = source.slice(start,source.indexOf('\n}',start)+2);
for (const [status,phase,fail,terminal] of [
  ['completed','provisional',false,false], ['completed','final',false,true],
  ['processing','final',false,false], ['needs_manual_review','final',false,true],
  ['completed','final',true,false],
] as const) test([status,phase,fail].join(' '), async () => {
  const calls:string[]=[];
  let saved:any;
  const db={
    from:()=>({update:(p:any)=>({eq:async()=>{if(!fail)saved=p;return {error:fail};}})}),
    rpc:async(name:string)=>{calls.push(name);return {data:0};},
  };
  const update = Function('supabase','drainLexeme360Queue','safeStringify','console',
    stripTypeScriptTypes(body)+'; return updateJobStatus')(db,async()=>{},String,{error(){},warn(){}});
  assert.equal(await update('job',status,undefined,phase),!fail);
  assert.equal(Boolean(saved?.finished_at),terminal);
  assert.equal(calls.includes('d10_frequency_enqueue_job_v1'),terminal);
  assert.equal(calls.includes('d10_log_job_content_changes_v1'),terminal);
});
test('component evidence keeps source and avoids competing verbs',()=>{
  const row={lemma:'ha',pos:'verb',root_lexeme_id:null,article_id:21804,form_key:'past_participle',primary_values:['hatt']};
  const result:any=componentMorphology('ha godt av',[row]);
  assert.equal(result.via,'expression_v2_component');
  assert.equal(result.forms[0].value,'hatt');
  assert.equal((componentMorphology('ha godt av',[{...row,root_lexeme_id:'root'}]) as any).via,'expression_root');
  assert.equal(componentMorphology('ha godt av',[row,{...row,root_lexeme_id:'other'}]),null);
});
