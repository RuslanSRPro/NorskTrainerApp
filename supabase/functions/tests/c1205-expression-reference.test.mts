import test from 'node:test';
import assert from 'node:assert/strict';
import { expressionContext, expressionEvidence, currentExpressionEvidence, EXPRESSION_SEMANTIC_REVIEW_VERSION,
  naobExpressionReferences, naobReferenceDefinitions } from '../ai-enrichment-worker/expression-quality.ts';
import { QUALITY_VERSION } from '../ai-enrichment-worker/pos-sense-guard.ts';

const pointer = { type: 'direct', naob_form: 'en sterk en', slug: 'sterk', gloss: 'se en sterk/skarp en' };
const row = {
  id: 'expression', lemma: 'en sterk en',
  raw_sources: { source:'NAOB', source_type:'uttrykk', glosses:[pointer] },
  verification_evidence: { NAOB:{status:'done',whole_unit_match:true,registered_entry:true} },
};
const target = { expression_lemma:'en sterk/skarp en', naob_slug:'en_2', anchor_id:'123',
  gloss_type:'direct', gloss_text:'en (sterk) dram', context_label:null };

test('explicit expression reference gives the referred dictionary sense to the generator and G7 context', () => {
  const [reference] = naobExpressionReferences(row);
  assert.equal(reference.target_form, 'en sterk/skarp en');
  const context = JSON.parse(expressionContext({...row,
    naob_reference_glosses:[{...target,resolved_reference:reference}]}));
  assert.deepEqual(context.definitions, ['en (sterk) dram']);
  assert.notEqual(context.no_definition, true);
  assert.equal(context.sources[0].slug, 'en_2');
});

test('an unrelated target and a chained see-reference never become definitions', () => {
  const [reference] = naobExpressionReferences(row);
  assert.deepEqual(naobReferenceDefinitions({...row,naob_reference_glosses:[
    {...target,expression_lemma:'en god en',resolved_reference:reference},
    {...target,gloss_text:'se noe annet',resolved_reference:reference},
  ]}), []);
});

test('a pointer from another expression cannot authorize a target', () => {
  const wrong = {...row,raw_sources:{...row.raw_sources,glosses:[{...pointer,naob_form:'en god en'}]}};
  assert.deepEqual(naobExpressionReferences(wrong), []);
});

test('an unresolved explicit pointer cannot silently become a no-definition guess', () => {
  assert.throws(() => expressionContext(row), /AI_EXPRESSION_NAOB_REFERENCE_READ_FAILED/);
});

test('an older no-definition review must be checked again, while a current review remains reusable', () => {
  const context = expressionContext({...row, raw_sources:{glosses:[]}});
  const review = {status:'accepted',version:QUALITY_VERSION,policy_version:'d10_expression_quality_v2',
    approved_proposal:{context:JSON.parse(context),missing:['translation_ua'],answer:{translation_ua:['тест']}}};
  const content = {language_code:'uk' as const,translation:'тест'};
  const evidence = expressionEvidence(context, review, row.id, content);
  assert.equal(currentExpressionEvidence({...content,enrichment_evidence:evidence},row.id,context),false);
  review.policy_version = EXPRESSION_SEMANTIC_REVIEW_VERSION;
  assert.equal(currentExpressionEvidence({...content,enrichment_evidence:expressionEvidence(context,review,row.id,content)},
    row.id,context),true);
});
