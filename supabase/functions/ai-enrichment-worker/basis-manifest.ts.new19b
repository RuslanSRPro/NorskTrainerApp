// supabase/functions/ai-enrichment-worker/basis-manifest.ts
// C-1207-19 stage A (decided 10.12.2026): every read of an expression basis goes through d10_basis_read_v1, which
// returns the rows AND their fingerprint from one query; the call keeps {kind, args, fp} of every read (the manifest).
// The publication (d10_publish_expression_guarded_v1) rechecks every read inside its transaction, after taking the keys
// and rows of the basis: the basis the review saw must still be the current one.
export type BasisRead = { kind: string; args: Record<string, unknown>; fp: string };
type Rpc = (name: string, args: Record<string, unknown>) => PromiseLike<{ data: any; error: any }>;

/** a reader that records every read in `manifest`; a failed read throws `${errorCode}: <message>` */
export function basisReader(rpc: Rpc, manifest: BasisRead[]) {
  const full = basisReaderFull(rpc, manifest);
  return async (kind: string, args: Record<string, unknown>, errorCode: string): Promise<any[]> =>
    (await full(kind, args, errorCode)).rows;
}

// C-1207-19 stage B: the same read with the content of a snapshot read (meta: Ordbøkene payload, NAOB html, Lexin answer,
// fetch time; outside the fingerprint). record=false: the read is not (yet) part of the basis - recordRead adds it when
// the content decides something (Lexin_ru on the admission path, a snapshot read again after its fetch).
export type BasisReadResult = { rows: any[]; meta: any; entry: BasisRead };
export function basisReaderFull(rpc: Rpc, manifest: BasisRead[]) {
  return async (kind: string, args: Record<string, unknown>, errorCode: string, record = true): Promise<BasisReadResult> => {
    const { data, error } = await rpc('d10_basis_read_v1', { p_kind: kind, p_args: args });
    if (error) throw new Error(`${errorCode}: ${error.message ?? JSON.stringify(error)}`);
    if (!data || typeof data.fp !== 'string' || !Array.isArray(data.rows)) throw new Error(`${errorCode}: AI_BASIS_READ_INVALID`);
    const entry = { kind, args, fp: data.fp };
    if (record) recordRead(manifest, entry);
    return { rows: data.rows, meta: data.meta ?? null, entry };
  };
}

const readKey = (e: { kind: string; args: Record<string, unknown> }) => e.kind + '\u0000' + canonical(e.args);
function canonical(v: unknown): string {
  if (Array.isArray(v)) return '[' + v.map(canonical).join(',') + ']';
  if (v && typeof v === 'object') return '{' + Object.keys(v as any).sort()
    .map((k) => JSON.stringify(k) + ':' + canonical((v as any)[k])).join(',') + '}';
  return JSON.stringify(v ?? null);
}
/** adds a read to the manifest; a read of the same kind + args read again replaces the earlier one (the later read is
 *  what the call uses from then on) */
export function recordRead(manifest: BasisRead[], entry: BasisRead): void {
  const key = readKey(entry);
  const at = manifest.findIndex((e) => readKey(e) === key);
  if (at >= 0) manifest[at] = entry; else manifest.push(entry);
}
/** after a guarded write of this call: the fingerprints of the card reads after the own write (same transaction) */
export function applyRefreshed(manifest: BasisRead[] | undefined, refreshed: unknown): void {
  if (!manifest || !Array.isArray(refreshed)) return;
  for (const r of refreshed as BasisRead[]) {
    if (!r || typeof r.kind !== 'string' || typeof r.fp !== 'string') continue;
    const key = readKey(r);
    for (let i = 0; i < manifest.length; i++) if (readKey(manifest[i]) === key) manifest[i] = { ...manifest[i], fp: r.fp };
  }
}

/** the codes of the guarded publication; null = another failure */
export type GuardFailure = 'basis_changed' | 'not_owner' | 'basis_busy';
export function guardFailureOf(error: unknown): GuardFailure | null {
  const text = error instanceof Error ? error.message : String(error ?? '');
  if (/AI_BASIS_CHANGED/.test(text)) return 'basis_changed';
  if (/AI_CONTINUATION_NOT_OWNER/.test(text)) return 'not_owner';
  if (/AI_BASIS_BUSY/.test(text)) return 'basis_busy';
  return null;
}
export type PublishVariant = 'v2' | 'v3' | 'v4' | 'v5' | 'example_v1';
/** the continuation a kept review verdict is published from (closed by the publication itself) */
export type PublishContinuation = { id: string; token: string; context_sha: string; note: string };
