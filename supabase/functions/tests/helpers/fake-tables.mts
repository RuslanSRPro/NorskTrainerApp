// C-1216-18: tables in memory for handler-level tests: the filters really filter, updates really change the rows.
// A filter this client does not know is an error, never "all rows".
type Row = Record<string, any>;
export function fakeTables(tables: Record<string, Row[]>, opts: { failUpdate?: (table: string, patch: Row, row: Row) => string | null; failSelect?: (table: string) => string | null } = {}) {
  const updates: Array<{ table: string; patch: Row; ids: string[] }> = [];
  const from = (table: string) => {
    const tests: Array<(r: Row) => boolean> = []; let patch: Row | null = null, upsert: { row: Row; keys: string[] } | null = null, remove = false, max = Infinity, sortBy: string | null = null;
    const run = () => {
      const src = tables[table] ??= [];
      if (upsert) { const { row, keys } = upsert; const old = src.find((r) => keys.every((k) => (r[k] ?? null) === (row[k] ?? null)));
        if (old) Object.assign(old, row); else src.push({ id: `new-${src.length + 1}`, ...row }); return { data: null, error: null }; }
      const bad = !patch && !remove ? opts.failSelect?.(table) : null;
      if (bad) return { data: null, error: { message: bad } };
      let rows = src.filter((r) => tests.every((t) => t(r)));
      if (remove) { tables[table] = src.filter((r) => !rows.includes(r)); return { data: null, error: null }; }
      if (patch) { for (const r of rows) { const e = opts.failUpdate?.(table, patch, r); if (e) return { data: null, error: { message: e } }; }
        updates.push({ table, patch, ids: rows.map((r) => r.id) }); for (const r of rows) Object.assign(r, patch); return { data: null, error: null }; }
      if (sortBy) rows = [...rows].sort((a, b) => a[sortBy!] < b[sortBy!] ? -1 : 1);
      return { data: rows.slice(0, max).map((r) => ({ ...r })), error: null, count: rows.length };
    };
    const b: any = {
      select: () => b, order: (c: string) => { sortBy ??= c; return b; }, limit: (n: number) => { max = n; return b; },
      eq: (c: string, v: any) => { tests.push((r) => r[c] === v); return b; }, neq: (c: string, v: any) => { tests.push((r) => r[c] != null && r[c] !== v); return b; },
      in: (c: string, v: any[]) => { tests.push((r) => v.includes(r[c])); return b; }, gt: (c: string, v: any) => { tests.push((r) => r[c] > v); return b; },
      is: (c: string, v: any) => { tests.push((r) => (r[c] ?? null) === v); return b; },
      not: (c: string, op: string, v: any) => { if (op !== 'is') throw new Error('unknown filter not.' + op); tests.push((r) => (r[c] ?? null) !== v); return b; },
      update: (p: Row) => { patch = p; return b; }, delete: () => { remove = true; return b; },
      upsert: (row: Row, o: any) => { upsert = { row, keys: String(o.onConflict).split(',') }; return b; },
      maybeSingle: async () => { const r = run(); return { ...r, data: (r.data as any)?.[0] ?? null }; },
      then: (ok: any, no: any) => Promise.resolve().then(run).then(ok, no),
    };
    return b;
  };
  return { tables, updates, client: { from, rpc: async () => ({ data: null, error: null }) } as any };
}
export const post = (body: unknown) => new Request('https://x/f', { method: 'POST', body: JSON.stringify(body) });
