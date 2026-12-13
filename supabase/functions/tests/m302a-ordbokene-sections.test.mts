import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {expressionGroups,expressionSourceRows,addressCode} from '../_shared/ordbokene-expression-groups.ts';
import {unpinnedExpressionSnapshot,ownExpressionSnapshot} from '../ai-enrichment-worker/ordbokene-expression-context.ts';
import {expressionContext} from '../ai-enrichment-worker/expression-quality.ts';
import {planKeptPairs} from '../ai-enrichment-worker/main-sense-plan.ts';
import {sourceSenseError} from '../ai-enrichment-worker/pos-sense-guard.ts';

const gloss=(content:string)=>({type_:'explanation',content,items:[]});
const ex=(content:string)=>({type_:'example',quote:{content,items:[]}});
const def=(id:number,...elements:any[])=>({type_:'definition',id,elements});
const lemma='slå av';
const body={definitions:[def(10,def(1,gloss('stanse'),gloss('skru av'),ex('slå av lyset'),ex('shared')),
  def(3,gloss('prate'),ex('slå av en prat'),ex('shared')),gloss('Se: bok'),
  {type_:'sub_article',article:{body:{definitions:[def(5,gloss('foreign'),ex('wrong'))]}}})]};
const payload={article_id:42,lemmas:[{lemma,paradigm_info:[{standardisation:'REGISTERED',tags:['EXPR']}]}],body};
const cache={payload,fetched_at:'2026-12-01'};
const snapshot=await unpinnedExpressionSnapshot(cache,'42',lemma);
const ctx=JSON.parse(expressionContext({lemma,id:'c',ordbokene_snapshot:snapshot,
  verification_evidence:{Ordbokene:{status:'done',whole_unit_match:true,article_id:42}}}));
const [a,b]=ctx.senses;
const ref=(s:string)=>'ordbokene:42:'+addressCode(s);
const rows=expressionSourceRows(body,'c',42,'bm',true);
test('one section per owner, sibling and nested article isolation',()=>{
  assert.deepEqual(ctx.definitions,['stanse; skru av','prate']);
  assert.deepEqual(ctx.examples,[]);
  assert.deepEqual(a.examples,['slå av lyset','shared']);
  assert.deepEqual(b.examples,['slå av en prat','shared']);
  assert.deepEqual(a.address.path,['10','1']);
  assert.equal(a.ref,ref('stanse'));assert.deepEqual(a.legacy_refs,[ref('skru av')]);
});
test('shared quote is inserted once with both owners',()=>{
  assert.equal(rows.length,3);
  const binding=rows.find(r=>r.example_text==='shared')!.enrichment_evidence.ordbokene_binding!;
  assert.deepEqual(binding.paths,[['10','1'],['10','3']]);
  assert.deepEqual(binding.refs,[a.ref,...a.legacy_refs,b.ref]);
});
test('ambiguous legacy gloss is never a unique alias',()=>{
  const gs=expressionGroups({definitions:[def(1,gloss('equal')),def(2,gloss('equal'))]},'42');
  assert.notEqual(gs[0].ref,gs[1].ref);
  assert.ok(gs.every(g=>!g.aliases.length && g.ref!==ref('equal')));
});
test('unknown placeholders, outside quotes and references cannot borrow a sibling',()=>{
  const bare=def(0,ex('orphan'),ex('bad $'),gloss('Se: annet'));
  const r=expressionSourceRows({definitions:[bare,...body.definitions]},'c',42,'bm',true);
  assert.deepEqual(r[0].enrichment_evidence.ordbokene_binding?.refs,[]);
  assert.equal(r.some(x=>x.example_text==='bad $'),false);
  assert.deepEqual(expressionGroups({definitions:[bare]},'42'),[]);
});
test('existing ten-quote limit and non-BM scope',()=>{
  const lots={definitions:[def(1,gloss('test'),...Array.from({length:12},(_,i)=>ex('text '+i)))]};
  assert.equal(expressionSourceRows(lots,'c',42,'bm',true).length,10);
  const nn=expressionSourceRows(lots,'c',42,'nn',true)[0];
  assert.equal(nn.language_code,'nn');assert.ok(!nn.enrichment_evidence.ordbokene_binding);
});
test('unpinned requires exact own article and registered expression',async()=>{
  for(const x of [null,{}, {...cache,payload:{...payload,lemmas:[]}}, {...cache,payload:{...payload,article_id:43}}])
    assert.equal(await unpinnedExpressionSnapshot(x,'42',lemma),null);
  assert.equal(await unpinnedExpressionSnapshot(cache,'42','slå på'),null);
  assert.equal(await unpinnedExpressionSnapshot({...cache,payload:{...payload,body:{definitions:[]}}},'42',lemma),null);
});
test('pinned snapshot remains strict and produces the same binding',async()=>{
  const expected=snapshot!.snapshot;
  const pinned=await ownExpressionSnapshot(payload,'42',lemma,cache.fetched_at,expected);
  assert.deepEqual(pinned.groups,snapshot!.groups);
  await assert.rejects(ownExpressionSnapshot({...payload,body:{}},'42',lemma,cache.fetched_at,expected),/SNAPSHOT_CHANGED/);
});
test('G7 reads old aliases without altering the original proof; aligns languages',()=>{
  const uk=[{translation:'вимкнути',sense:ref('skru av')},{translation:'поговорити',sense:b.ref}];
  const en=[{translation:'chat',sense:b.ref},{translation:'switch off',sense:a.ref}];
  const plan=planKeptPairs(ctx,uk,en);
  assert.equal(plan.action,'keep');assert.deepEqual(plan.senseRefs,[a.ref,b.ref]);
  assert.deepEqual(plan.en,['switch off','chat']);assert.equal(uk[0].sense,ref('skru av'));
  assert.equal(planKeptPairs(ctx,[uk[0],{...uk[1],sense:a.ref}],en).action,'regenerate');
});
test('two independent senses may be kept and reordered',()=>{
  const pairs=(x:string,y:string)=>[{translation:x,sense:b.ref},{translation:y,sense:a.ref}];
  const plan=planKeptPairs(ctx,pairs('поговорити','вимкнути'),pairs('chat','turn off'));
  assert.equal(plan.action,'reorder');assert.deepEqual(plan.uk,['вимкнути','поговорити']);
  assert.deepEqual(plan.en,['turn off','chat']);
});
test('exact quote solely from the second section fails main-sense check; shared and new texts still require review',()=>{
  const check=(text:string)=>sourceSenseError({ref:1,lemma,pos:'expression',context:JSON.stringify(ctx),
    missing:['translation_ua','translation_en','example'],answer:{translation_ua:['вимкнути'],translation_en:['turn off'],
    sense_refs:[a.ref],kept_translation:true,example_nb:text,example_translation_ua:'тест'}});
  assert.equal(check('slå av en prat'),'AI_SENSE_AMBIGUOUS');
  for(const t of ['slå av lyset','shared','Du kan slå av lyset.']) assert.equal(check(t),null);
});
test('import uses the exact unique key and never merges a duplicate',()=>{
  const code=readFileSync(new URL('../ordbokene-lexeme-pipeline-worker/index.ts',import.meta.url),'utf8');
  assert.match(code,/entity_examples'\)\.upsert\(rows,\s*\{onConflict:'lexeme_id,expression_id,language_code,source,example_text',ignoreDuplicates:true\}/);
});
test('legacy input without grouped snapshot still supports R4',()=>{
  const old=JSON.parse(expressionContext({id:'x',lemma,ordbokene_snapshot:{article_id:42,definitions:['a','b'],examples:['original']},
    verification_evidence:{Ordbokene:{whole_unit_match:true,status:'done',article_id:42}}}));
  assert.deepEqual(old.examples,['original']);assert.deepEqual(old.senses.map((s:any)=>s.ref),[ref('a'),ref('b')]);
});

test('a matching cache label alone cannot issue a section proof',()=>{
  assert.ok(expressionSourceRows(body,'c',42,'bm',false).every(x=>!x.enrichment_evidence.ordbokene_binding));
});
test('the SQL fixture uses the packaged candidate function, isolated in pg_temp',()=>{
  const migration=readFileSync(new URL('../../migrations/20261213200837_d10_p1_m300_m301_m302a_m302d.sql',import.meta.url),'utf8').replaceAll('\r','');
  const fixture=readFileSync(new URL('../../../scripts/d10/M302a_expression_examples.sql',import.meta.url),'utf8').replaceAll('\r','');
  const start=migration.indexOf('CREATE OR REPLACE FUNCTION private.d10_card_example_candidates_v1');
  const end=migration.indexOf('-- Latest completed analysis of this card',start);
  assert.ok(start>=0 && end>start);
  const fn=migration.slice(start,end).trim();
  assert.ok(fn.startsWith('CREATE OR REPLACE FUNCTION private.d10_card_example_candidates_v1'));
  assert.ok(fixture.includes(fn.replaceAll('public.','pg_temp.').replace('private.','pg_temp.').replace('SECURITY DEFINER','SECURITY INVOKER')));
  assert.ok(fixture.trim().endsWith('ROLLBACK;'));
});
