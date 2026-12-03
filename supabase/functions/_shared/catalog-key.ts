// C-1203-03: «glad laks» and «en glad laks» are one expression (a leading en/ei/et does not make another one).
// Before a writer creates an expression_catalog row it asks the database which key to look up: the exact key if it exists,
// else the key of the one row that is the same expression with / without the article (and has an active card), else the
// key as given. Only the LOOKUP changes; the key of a new row is written as before. If the function is not there yet
// (migration not applied) or fails, the key stays as given, i.e. the old behaviour.
type RpcClient = {
  rpc: (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: unknown }>;
};

export async function resolveCatalogKey(client: RpcClient, key: string): Promise<string> {
  if (!key) return key;
  try {
    const { data, error } = await client.rpc('d10_catalog_resolve_key_v1', { p_key: key });
    if (error || typeof data !== 'string' || data.trim() === '') return key;
    return data;
  } catch {
    return key;
  }
}
