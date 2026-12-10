// supabase/functions/ai-enrichment-worker/basis-manifest.ts
// C-1207-19 stage A (decided 10.12.2026): every read of an expression basis goes through d10_basis_read_v1, which
// returns the rows AND their fingerprint from one query; the call keeps {kind, args, fp} of every read (the manifest).
// The publication (d10_publish_expression_guarded_v1) rechecks every read inside its transaction, after taking the keys
// and rows of the basis: the basis the review saw must still be the current one.
export type BasisRead = { kind: string; args: Record<string, unknown>; fp: string };
type Rpc = (name: string, args: Record<string, unknown>) => PromiseLike<{ data: any; error: any }>;

/** a reader that records every read in `manifest`; a failed read throws `${errorCode}: <message>` */
export function basisReader(rpc: Rpc, manifest: BasisRead[]) {
  return async (kind: string, args: Record<string, unknown>, errorCode: string): Promise<any[]> => {
    const { data, error } = await rpc('d10_basis_read_v1', { p_kind: kind, p_args: args });
    if (error) throw new Error(`${errorCode}: ${error.message ?? JSON.stringify(error)}`);
    if (!data || typeof data.fp !== 'string' || !Array.isArray(data.rows)) throw new Error(`${errorCode}: AI_BASIS_READ_INVALID`);
    manifest.push({ kind, args, fp: data.fp });
    return data.rows;
  };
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
