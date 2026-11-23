// Prepared dictionary help shared by card loading and the popup. No source requests.
export function createCardHelpCache<T>(fetchBatch: (ids: string[]) => Promise<Map<string, T>>, chunkSize = 150) {
  const values = new Map<string, T | null>();
  const pending = new Map<string, Promise<void>>();
  const epochs = new Map<string, number>();
  const failed = new Set<string>();
  const listeners = new Set<() => void>();
  const validIds = (ids: Array<string | null | undefined>) => [...new Set(ids.filter(
    (id): id is string => typeof id === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id),
  ))];
  const notify = () => { for (const fn of [...listeners]) { try { fn(); } catch { /* isolate subscribers */ } } };
  function invalidate(ids: string[]) {
    for (const id of ids) {
      epochs.set(id, (epochs.get(id) ?? 0) + 1);
      values.delete(id); pending.delete(id); failed.delete(id);
    }
    notify();
  }
  async function load(rawIds: Array<string | null | undefined>, force = false): Promise<void> {
    const ids = validIds(rawIds);
    if (force) invalidate(ids);
    const missing = ids.filter(id => !values.has(id) && !pending.has(id));
    for (let offset = 0; offset < missing.length; offset += chunkSize) {
      const chunk = missing.slice(offset, offset + chunkSize);
      const tokens = new Map(chunk.map(id => [id, epochs.get(id) ?? 0]));
      // Defer fetch so the promise is registered before a synchronous rejection.
      const task = Promise.resolve().then(() => fetchBatch(chunk)).then(rows => {
        for (const id of chunk) if ((epochs.get(id) ?? 0) === tokens.get(id)) {
          values.set(id, rows.get(id) ?? null); failed.delete(id);
        }
      }).catch(error => {
        console.warn('Card help batch failed:', error instanceof Error ? error.message : String(error));
        for (const id of chunk) if ((epochs.get(id) ?? 0) === tokens.get(id)) failed.add(id);
      }).finally(() => {
        for (const id of chunk) if (pending.get(id) === task) pending.delete(id);
        notify();
      });
      for (const id of chunk) pending.set(id, task);
    }
    await Promise.all([...new Set(ids.map(id => pending.get(id)).filter(Boolean))]);
  }
  return {
    load, invalidate,
    read: (id?: string | null) => id ? values.get(id) : undefined,
    isFailed: (id?: string | null) => !!id && failed.has(id),
    isLoading: (id?: string | null) => !!id && validIds([id]).length > 0 && !values.has(id) && !failed.has(id),
    keys: () => [...new Set([...values.keys(), ...pending.keys(), ...failed])],
    subscribe: (fn: () => void) => { listeners.add(fn); return () => { listeners.delete(fn); }; },
  };
}
