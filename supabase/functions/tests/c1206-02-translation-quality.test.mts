import test from 'node:test';
import assert from 'node:assert/strict';
import { reviewExpressions } from '../ai-enrichment-worker/expression-ai.ts';
import { reviewGenerated, noArticleContext, ARTICLE_WITHOUT_EXPLANATION } from '../ai-enrichment-worker/pos-sense-guard.ts';
import { highlightScopeEvidence, targetHighlightError } from '../ai-enrichment-worker/example-target.ts';

const quality = {uk_scope_supported:true,en_scope_supported:true,uk_well_formed:true,
  same_selected_sense:true,quality_reason:'', translation_pairs:[{index:0,sense_ref:'',uk_supported:true,uk_well_formed:true,en_supported:true,same_sense:true,reason:''}] /* C-1207-06: the reviewer's pair verdict */};
const expression = {
  ref:0,lemma:'en sterk en',pos:'expression',missing:['translation_ua','translation_en'],
  context:JSON.stringify({basis:'expression',expression_id:'expr',lemma:'en sterk en',pos:'expression',
    definitions:['en (sterk) dram'],sources:[{provider:'NAOB',slug:'en_2'}]}),
  answer:{translation_ua:['міцний шнапс'],translation_en:['a strong shot of liquor']},
};
const expressionVerdict = {ref:0,lemma:expression.lemma,meaning_uk:true,meaning_en:true,natural_uk:true,
  example_sense:true,example_translation:true,target_realized:true,form_supported:true,highlights:true,
  reason:'',translation_reason:'',example_reason:'',...quality};

async function withResponse(verdict: any, run: () => Promise<void>) {
  const fetch = globalThis.fetch;
  const deno = (globalThis as any).Deno;
  (globalThis as any).Deno = {env:{get:() => 'test-key'}};
  globalThis.fetch = async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    const response = body.contents
      ? {candidates:[{finishReason:'STOP',content:{parts:[{text:JSON.stringify([verdict])}]}}]}
      : {status:'completed',output:[{content:[{type:'output_text',text:JSON.stringify({items:[verdict]})}]}]};
    return new Response(JSON.stringify(response));
  };
  try { await run(); } finally { globalThis.fetch=fetch; (globalThis as any).Deno=deno; }
}

for (const criterion of ['uk_scope_supported','en_scope_supported','uk_well_formed','same_selected_sense']) {
  test('expression review rejects an otherwise positive verdict with failed '+criterion, async () => {
    let evidence: any;
    await withResponse({...expressionVerdict,[criterion]:false,quality_reason:'Specific quality failure'},async () => {
      const result = await reviewExpressions([expression],undefined,(_ref,e) => {evidence=e;});
      assert.equal(result.get(0),'AI_POS_SENSE_REVIEW_REJECTED');
      assert.match(evidence.checks.translation_reason,new RegExp(criterion));
    });
  });
}

test('old or malformed model responses cannot silently approve a requested translation', async () => {
  const {uk_scope_supported: _missing,...verdict} = expressionVerdict;
  await withResponse(verdict,async () => {
    assert.equal((await reviewExpressions([expression])).get(0),'AI_POS_SENSE_REVIEW_REJECTED');
  });
});

test('unrequested translations do not block an example-only review', async () => {
  await withResponse({...expressionVerdict,uk_scope_supported:false,uk_well_formed:false,same_selected_sense:false},
    async () => {
      const input={...expression,lemma:'en sterk en',missing:['example'],answer:{
        example_nb:'Vil du ha en sterk en?',example_translation_ua:'Чи бажаєш чарку міцного?',
        example_highlights_nb:['en sterk en'],example_highlights_uk:['чарку міцного']}};
      assert.equal((await reviewExpressions([input])).get(0),null);
    });
});

for (const provider of ['gemini','openai'] as const) {
  test(provider+' word review rejects bad Ukrainian independently of the general positive verdict',async () => {
    const input={ref:0,lemma:'romslig',pos:'adjective',missing:['translation_ua'],
      context:JSON.stringify({dictionary:'bm',article_id:'1',lemma:'romslig',pos:'adjective',definitions:['som har god plass']}),
      answer:{translation_ua:['просторій']}};
    const verdict={ref:0,lemma:'romslig',pos:'adjective',translation_supported:true,example_supported:true,
      target_realized:true,form_supported:true,highlights_supported:true,language_pair_supported:true,supported:true,
      reason:'',...quality,uk_well_formed:false,quality_reason:'Wrong Ukrainian citation form'};
    await withResponse(verdict,async () => {
      let evidence: any;
      const decisions=await reviewGenerated([input],undefined,(_ref,e)=>{evidence=e;},provider);
      assert.equal(decisions.get(0),'AI_POS_SENSE_REVIEW_REJECTED');
      assert.match(evidence.reason,/uk_well_formed/);
    });
  });
}

test('ha godt av has no explicit object slot, and source-attested inflection defines the highlighted words', () => {
  const input={ref:0,lemma:'ha godt av',pos:'expression',missing:['example'],
    context:JSON.stringify({lemma:'ha godt av',pos:'expression',example_morphology:{
      status:'available',lemma:'ha',pos:'verb',complete:true,forms:[{value:'hatt',form_key:'perfect_participle'}]}}),
    answer:{example_nb:'Han kunne hatt godt av å slappe litt av.',example_translation_ua:'Він міг би мати користь від відпочинку.',
      example_highlights_nb:['hatt godt av'],example_highlights_uk:['мати користь від']}};
  assert.deepEqual(highlightScopeEvidence(input).explicit_slots,[]);
  assert.equal(targetHighlightError(input),null);
  assert.equal(targetHighlightError({...input,answer:{...input.answer,example_highlights_nb:['hatt godt av å slappe litt av']}}),
    'target_words_or_slots_mismatch');
  assert.equal(highlightScopeEvidence({...input,lemma:'ta noen med det gode'}).explicit_slots.length,1);
});

test('a confirmed word without a definition can pass the approximate translation review',async () => {
  const input={ref:0,lemma:'vente',pos:'verb',missing:['translation_ua','translation_en'],
    context:noArticleContext('vente','verb',{},{
      allowEmpty:true,note:ARTICLE_WITHOUT_EXPLANATION,articleIds:['123']}),
    answer:{translation_ua:['чекати'],translation_en:['wait']}};
  const verdict={ref:0,lemma:'vente',pos:'verb',translation_supported:true,example_supported:true,
    target_realized:true,form_supported:true,highlights_supported:true,language_pair_supported:true,supported:true,
    reason:'Ordinary meaning of the confirmed verb',...quality};
  await withResponse(verdict,async () => {
    assert.equal((await reviewGenerated([input])).get(0),null);
  });
});

for (const provider of ['gemini','openai'] as const) {
  for (const supported of [true,false]) {
    test(provider+' approximate POS-only review '+(supported?'accepts reliable meaning':'preserves semantic refusal'),async () => {
      const input={ref:0,lemma:'vente',pos:'verb',missing:['translation_ua','translation_en'],
        context:noArticleContext('vente','verb',{}, {allowEmpty:true,note:ARTICLE_WITHOUT_EXPLANATION,articleIds:['123']}),
        answer:{translation_ua:['чекати'],translation_en:['wait']}};
      const verdict={ref:0,lemma:'vente',pos:'verb',translation_supported:supported,example_supported:true,
        target_realized:true,form_supported:true,highlights_supported:true,language_pair_supported:true,supported,
        reason:supported?'Ordinary meaning':'No reliable meaning for the requested POS',...quality};
      await withResponse(verdict,async () => {
        assert.equal((await reviewGenerated([input],undefined,undefined,provider)).get(0),
          supported?null:'AI_POS_SENSE_REVIEW_REJECTED');
      });
    });
  }
}
