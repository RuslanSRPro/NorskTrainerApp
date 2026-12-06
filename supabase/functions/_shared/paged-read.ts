// C-1206-06 (decided 06.12.2026, item 5 of the list): the size of a job changes the number of portions and the time,
// never the completeness of the processing or of the report. PostgREST returns at most 1000 rows per request without an
// error (max_rows; `.limit(2000)` returns 1000 too), and `.in(col, list)` travels in the URL (hundreds of UUIDs make it
// too long). These helpers read everything:
//  - readAllByKey: continuation by a stable key (`key > last`, explicit order) in pages smaller than max_rows; a page
//    error is an error (never an empty or partial answer); stops only on a page shorter than the page size.
//  - readAllIn: a long ID list in chunks (the URL stays short), every chunk read completely by readAllByKey (one ID may
//    have many rows: translations, examples, checks).
// A key continuation protects against shifted pages, not against new rows inserted before the cursor: use it on a set
// that does not change while it is read (a finished job, a fixed composition), or with an explicit rule for new rows.

export const PAGE_ROWS = 500;     // below max_rows = 1000: a full page is unambiguous
export const IN_CHUNK = 100;      // ≈ 3.7 KB of UUIDs in the URL

type Res<T> = { data: T[] | null; error: any };

export async function readAllByKey<T>(page: (after: string | null, size: number) => PromiseLike<Res<T>>,
  key: (row: T) => string, pageSize = PAGE_ROWS, maxPages = 10_000): Promise<T[]> {
  const out: T[] = [];
  let after: string | null = null;
  for (let n = 0; n < maxPages; n++) {
    const { data, error } = await page(after, pageSize);
    if (error) throw new Error(`PAGED_READ_FAILED: ${error.message ?? String(error)}`);
    const rows = data ?? [];
    out.push(...rows);
    if (rows.length < pageSize) return out;
    const last = key(rows[rows.length - 1]);
    if (last == null || last === after) throw new Error('PAGED_READ_KEY_NOT_ADVANCING');
    after = last;
  }
  throw new Error('PAGED_READ_TOO_MANY_PAGES');
}

export async function readAllIn<T>(ids: readonly string[],
  page: (chunk: string[], after: string | null, size: number) => PromiseLike<Res<T>>,
  key: (row: T) => string, chunkSize = IN_CHUNK, pageSize = PAGE_ROWS): Promise<T[]> {
  const unique = [...new Set(ids.filter(Boolean))];
  const out: T[] = [];
  for (let i = 0; i < unique.length; i += chunkSize) {
    const chunk = unique.slice(i, i + chunkSize);
    out.push(...await readAllByKey((after, size) => page(chunk, after, size), key, pageSize));
  }
  return out;
}
