// C-1207-16: the reroute of the AI chains (pipeline-supervisor) for items without a final outcome of their AI chain:
// back to expression_ai_fallback / authoritative_ai_fallback from their first page (coverage sweeps cleared), the other
// chains keep their end offsets, the audit starts again; one reroute per job (the key is set by the caller).
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1207-16-supervisor-reroute.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
(globalThis as any).Deno.env.get = (k: string) => ({ SUPABASE_URL: 'https://fake.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 's' } as Record<string, string>)[k];
(globalThis as any).__fakeSupabase = { from: () => ({}), rpc: async () => ({ data: null, error: null }) };
const S = await import('../pipeline-supervisor/index.ts');

test('reroute: only the AI chains start again; the audit and its heal pass are reset', () => {
  const state: any = { stage: 'audit', audit_offset: 30, enrichment_chain_index: 12, last_error: 'x',
    enrichment_offsets: { expression_ai_fallback: 40, authoritative_ai_fallback: 20, forms: 99, ordbokene: 50,
      '__d10_coverage_sweep__expression_ai_fallback': 1, '__d10_coverage_sweep__forms': 1, '__d10_audit_heal_pass': 1 } };
  S.rerouteAiChains(state);
  assert.equal(state.stage, 'enrichment');
  assert.equal(state.enrichment_chain_index, 8);   // expression_ai_fallback
  assert.equal(state.audit_offset, 0);
  assert.equal(state.enrichment_offsets.expression_ai_fallback, undefined);
  assert.equal(state.enrichment_offsets.authoritative_ai_fallback, undefined);
  assert.equal(state.enrichment_offsets['__d10_coverage_sweep__expression_ai_fallback'], undefined);
  assert.equal(state.enrichment_offsets['__d10_audit_heal_pass'], undefined);
  assert.equal(state.enrichment_offsets.forms, 99, 'other chains keep their end');
  assert.equal(state.enrichment_offsets['__d10_coverage_sweep__forms'], 1);
  assert.equal(state.enrichment_offsets.ordbokene, 50);
});
