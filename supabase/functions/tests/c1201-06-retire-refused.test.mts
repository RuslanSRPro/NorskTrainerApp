// C-1201-06: a confirmed "no own meaning" refusal retires the card's AI content instead of keeping it as "≈" (G7)
// node --experimental-transform-types --test supabase/functions/tests/c1201-06-retire-refused.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const index = read('../ai-enrichment-worker/index.ts');
const sql = read('../../migrations/20261201200000_d10_c1201_06_retire_refused_ai_content_v1.sql');

test('only the two confirmed refusals retire content (not MEANING_UNKNOWN, not failures)', () => {
  const m = index.match(/const OWN_MEANING_REFUSALS = new Set\(\[([^\]]*)\]\)/);
  assert.ok(m);
  assert.deepEqual(m![1].split(',').map((x) => x.trim().replace(/'/g, '')).sort(), ['NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN']);
  assert.match(sql, /p_reason NOT IN \('NO_OWN_MEANING_FOR_POS', 'ONLY_OTHER_POS_KNOWN'\)/);
});
test('retire replaces the G7 mark for these refusals; G7 stays for every other refusal', () => {
  const i = index.indexOf('if (ownMeaningRefusal) await retireRefusedAiContent(');
  const j = index.indexOf('else if (p.candidate.g7Old && !p.candidate.diagnoseOnly) await markOldTranslationUnconfirmed(');
  assert.ok(i > 0 && j > i && j - i < 400);
  assert.match(index, /candidate\.kind !== 'lexeme' \|\| candidate\.diagnoseOnly\) return null/);
});
test('SQL retires only AI rows of the card and keeps them in the backup', () => {
  assert.match(sql, /DELETE FROM public\.entity_translations t\s+WHERE t\.lexeme_id = p_lexeme_id AND lower\(coalesce\(t\.source, ''\)\) = 'ai_fallback'/);
  assert.match(sql, /DELETE FROM public\.entity_examples x\s+WHERE x\.lexeme_id = p_lexeme_id AND lower\(coalesce\(x\.source, ''\)\) = 'ai_fallback'/);
  assert.equal((sql.match(/INSERT INTO private\.d10_retired_ai_content_v1/g) ?? []).length, 2);
});
