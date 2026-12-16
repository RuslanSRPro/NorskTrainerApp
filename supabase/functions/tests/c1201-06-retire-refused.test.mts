// C-1201-06: a confirmed "no own meaning" refusal retires the card's AI content instead of keeping it as "≈" (G7)
// node --experimental-transform-types --test supabase/functions/tests/c1201-06-retire-refused.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const index = read('../ai-enrichment-worker/index.ts');
const policy = read('../ai-enrichment-worker/retire-policy.ts');
const sql = read('../../migrations/20261201200000_d10_c1201_06_retire_refused_ai_content_v1.sql');

test('only the two confirmed refusals retire a word card (not MEANING_UNKNOWN, not failures)', () => {
  // C-1201-07: the rule moved to retire-policy.ts (behaviour tested in c1201-07); the v1 SQL keeps its two codes
  assert.match(policy, /export const OWN_MEANING_REFUSALS = new Set\(\['NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN'\]\)/);
  assert.match(sql, /p_reason NOT IN \('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN'\)/);
});
test('a confirmed refusal retires; C-1216-13: a doubly refused old row is marked, never retired', () => {
  assert.match(index, /const reason = retireReasonOf\(p\.candidate, verdict\);\s+const translationOpen = [^\n]+\n\s+const retireReason = reason === G7_DOUBLE_REFUSAL && !translationOpen \? null : reason;\s+const keepMarked = retireReason === G7_DOUBLE_REFUSAL;\s+if \(keepMarked\) await markOldTranslationUnconfirmed\([^\n]+\n\s+else if \(retireReason\) await retireRefusedAiContent\(/);
});
test('SQL retires only AI rows of the card and keeps them in the backup', () => {
  assert.match(sql, /DELETE FROM public\.entity_translations t\s+WHERE t\.lexeme_id = p_lexeme_id AND lower\(coalesce\(t\.source, ''\)\) = 'ai_fallback'/);
  assert.match(sql, /DELETE FROM public\.entity_examples x\s+WHERE x\.lexeme_id = p_lexeme_id AND lower\(coalesce\(x\.source, ''\)\) = 'ai_fallback'/);
  assert.equal((sql.match(/INSERT INTO private\.d10_retired_ai_content_v1/g) ?? []).length, 2);
});
