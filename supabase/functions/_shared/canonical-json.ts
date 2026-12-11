// C-1211-01: JSON compared by its content. The order of an object's keys does not count (PostgreSQL keeps the keys of a
// jsonb value in its own order, so a review verdict read back from the database never has the order the worker built
// the context in); the order of array elements, a missing field and a changed value do. An undefined property is
// absent, as in JSON.stringify.
export function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.keys(value as any).filter(k => (value as any)[k] !== undefined).sort()
      .map(k => `${JSON.stringify(k)}:${canonicalJson((value as any)[k])}`).join(',')}}`;
  }
  return JSON.stringify(value ?? null);
}
export const sameJson = (a: unknown, b: unknown): boolean => canonicalJson(a) === canonicalJson(b);
