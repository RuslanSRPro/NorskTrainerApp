import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { problemDetailText, reviewReasonLabel } from '../constants/reviewReasons.ts';
test('all untranslated eligible examples can be named even while the main example is accepted',()=>{
 const detail=JSON.stringify({missing_count:1,examples:[{example_nb:'jeg har bare ei krone igjen',source:'lexin'}]});
 assert.equal(problemDetailText('example_no_translation',detail,'ua'),'«jeg har bare ei krone igjen»');
});
test('old reports, malformed details, and empty examples stay readable without errors',()=>{
 for(const d of [null,'old report','{}','{"examples":null}','{"examples":[null]}'])
   assert.equal(problemDetailText('example_no_translation',d,'ua'),null);
});
test('long lists are bounded and do not expose source IDs',()=>{
 const detail=JSON.stringify({examples:[1,2,3,4].map(id=>({id,example_nb:'example '+id}))});
 assert.equal(problemDetailText('example_no_translation',detail,'en'),'«example 1»; «example 2»; «example 3» (+1)');
});
test('unpublished expression has a user-facing explanation in all app languages',()=>{
 for(const lang of ['ua','en','no'] as const) assert.notEqual(reviewReasonLabel('expression_card_unpublished',lang),'expression_card_unpublished');
});
test('completion auditor checks publication before interpreting AI readiness',()=>{
 const s=readFileSync(new URL('../supabase/functions/job-completion-auditor/index.ts',import.meta.url),'utf8');
 assert.ok(s.indexOf("rpc('d10_publish_job_expression_cards_v1'")<s.indexOf('const candidate = checkProcessedById.get(targetId)'));
 assert.match(s,/isExpression && !linkedExpressions.has\(targetId\)/);
});
