// C-1216-13 / M327: old and new translation refused -> the old one stays, marked; nothing is removed on the model's opinion.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const index = read('../ai-enrichment-worker/index.ts');
const sql = read('../../migrations/20261216190000_d10_c1216_13_unconfirmed_old_translation.sql');
const between = (s: string, a: string, b: string) => { const i = s.indexOf(a); assert.ok(i >= 0, a); return s.slice(i, s.indexOf(b, i)); };

// the two functions and the branch of the worker, run as they are written there
function branch() {
  const strip = (s: string) => s.replace(/\(\n  supabase: [^)]*\): Promise<void> \{/, '(supabase, candidate, REST) {').replace(/ as any/g, '');
  const mark = strip(between(index, 'async function markOldTranslationUnconfirmed(', '\n}\n') + '\n}').replace('REST', 'errors');
  const retire = strip(between(index, 'async function retireRefusedAiContent(', '\n}\n') + '\n}').replace('REST', 'reason, errors');
  const step = between(index, '        const keepMarked =', '        processed.push({ kind: p.candidate.kind');
  return new Function('guardFailureOf', 'applyRefreshed', 'G7_DOUBLE_REFUSAL',
    `${mark}\n${retire}\nreturn async (supabase, p, retireReason, errors) => { ${step} };`)(
    (e: unknown) => /AI_BASIS_CHANGED/.exec(String(e))?.[0] ?? null, () => {}, 'G7_OLD_AND_NEW_REFUSED');
}
const run = async (kind: string, reason: string | null, error: any = null) => {
  const calls: any[] = [], errors: any[] = [];
  await branch()({ rpc: async (name: string, args: any) => { calls.push({ name, args }); return { data: { refreshed: [] }, error }; } },
    { candidate: { kind, id: 'x1', lexemeId: 'card', lemma: 'som et tent lys', jobId: 'j', basisManifest: [{ kind: 'card_ai_content' }],
      g7Old: { rows: [{ id: 'uk1' }, { id: 'en1' }], reason: 'literal', code: 'AI_POS_SENSE_REVIEW_REJECTED' } } }, reason, errors);
  return { calls, errors };
};

test('a double refusal marks exactly the refused rows and removes nothing', async () => {
  for (const kind of ['expression', 'lexeme']) {
    const { calls } = await run(kind, 'G7_OLD_AND_NEW_REFUSED');
    assert.deepEqual(calls.map((c) => c.name), ['d10_mark_old_translation_unconfirmed_guarded_v1']);
    assert.deepEqual(calls[0].args.p_ids, ['uk1', 'en1']);
    assert.equal(calls[0].args.p_expression_id, kind === 'expression' ? 'x1' : null);
    assert.equal(calls[0].args.p_lexeme_id, kind === 'expression' ? 'card' : 'x1');
  }
});
test('a confirmed refusal still retires; no reason does nothing', async () => {
  for (const code of ['NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN', 'NOT_A_FIXED_EXPRESSION'])
    assert.deepEqual((await run('lexeme', code)).calls.map((c) => c.name), ['d10_retire_refused_ai_content_guarded_v1']);
  assert.equal((await run('lexeme', null)).calls.length, 0);
});
test('a changed basis marks nothing and is reported', async () => {
  const { errors } = await run('expression', 'G7_OLD_AND_NEW_REFUSED', { message: 'AI_BASIS_CHANGED: card_ai_content' });
  assert.match(errors[0].error, /^G7_MARK_DEFERRED: AI_BASIS_CHANGED/);
});
test('SQL: guarded mark without updated_at, service role only; listed as not final', () => {
  const mark = between(sql, 'CREATE FUNCTION public.d10_mark_old_translation_unconfirmed_guarded_v1', 'END $fn$;');
  assert.match(mark, /PERFORM private\.d10_basis_guard_v1\(p_manifest, false\);\n  UPDATE/);
  assert.doesNotMatch(mark, /updated_at|DELETE/);
  assert.match(sql, /REVOKE ALL ON FUNCTION public\.d10_mark_old_translation_unconfirmed_guarded_v1\([^)]*\) FROM PUBLIC, anon, authenticated;/);
  assert.match(read('../../../constants/reviewReasons.ts'), /old_translation_unconfirmed: \{ ua: /);
});
