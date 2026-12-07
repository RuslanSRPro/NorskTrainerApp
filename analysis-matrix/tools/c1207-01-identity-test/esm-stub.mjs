// C-1207-01: lets Node load modules that import https:// URLs (esm.sh, deno.land) in a test: each such import becomes a
// stub (createClient throws, serve does nothing). Used with --import for naob-expression-proof.test.mts.
import { register } from 'node:module';
register('data:text/javascript,' + encodeURIComponent(`export async function resolve(s,c,n){ if(s.startsWith('https://')) return {url:'data:text/javascript,export const createClient=()=>{throw new Error("stub")};export const serve=()=>{};export default {}',shortCircuit:true}; return n(s,c);}`));
