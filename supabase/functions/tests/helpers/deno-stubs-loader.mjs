// Test helper: lets Node import an Edge Function module. Remote imports (deno.land std, esm.sh) resolve to small stubs;
// the Deno global has env.get only. Used by tests that call a function of ai-enrichment-worker/index.ts directly.
// Use: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test <test>
import { pathToFileURL } from 'node:url';
const stubs = {
  // C-1207-16: serve keeps the handler (globalThis.__served) and createClient returns globalThis.__fakeSupabase when a test
  // sets it, so a handler-level test can run an Edge Function's request handler against a fake database
  'https://deno.land/std@0.224.0/http/server.ts': 'export const serve = (h) => { globalThis.__served = h; };',
  'https://esm.sh/@supabase/supabase-js@2': 'export const createClient = () => { if (globalThis.__fakeSupabase) return globalThis.__fakeSupabase; throw new Error("createClient stub: not used in unit tests"); };',
};
export async function resolve(specifier, context, nextResolve) {
  if (stubs[specifier]) return { url: 'data:text/javascript,' + encodeURIComponent(stubs[specifier]), shortCircuit: true };
  if (/^(https?:|npm:|jsr:)/.test(specifier)) {
    return { url: 'data:text/javascript,' + encodeURIComponent('export default {}; export const __stub = ' + JSON.stringify(specifier) + ';'), shortCircuit: true };
  }
  return nextResolve(specifier, context);
}
