import test from 'node:test';
import assert from 'node:assert/strict';
import { usableExpressionCheck } from '../ai-enrichment-worker/source-check-state.ts';
test('completed negative Ordbokene must allow the NAOB path', () => {
 assert.equal(usableExpressionCheck({status:'partial',found:false,quality:'not_found',error_message:null}), true);
});
test('outages and pending checks remain incomplete', () => {
 assert.equal(usableExpressionCheck({status:'partial',found:false,quality:'not_found',error_message:'timeout'}), false);
 assert.equal(usableExpressionCheck({status:'processing'}), false);
 assert.equal(usableExpressionCheck({status:'failed',found:false,quality:'error'}), false);
 assert.equal(usableExpressionCheck({status:'partial',found:false,quality:'not_found',evidence:{verification_incomplete:true}}), false);
});
