// C-1204-04: pure ordering of NAOB proof candidates (no imports, so the test runs in Node without Deno URLs).
export const MAX_NAOB_PROOF_SLUGS = 4;
export function orderNaobProofSlugs(slugs: Iterable<string>, knownSlugs: readonly string[], expression: string,
  max = MAX_NAOB_PROOF_SLUGS): { slugs: string[]; skipped: string[] } {
  const head = expression.trim().replace(/^å\s+/i, '').split(/\s+/)[0]?.toLowerCase() ?? '';
  const known = new Set(knownSlugs);
  const rank = (slug: string) => known.has(slug) ? 0 : slug.toLowerCase().replace(/_\d+$/, '') === head ? 1 : 2;
  const all = [...new Set(slugs)].map((slug, index) => ({ slug, index }))
    .sort((a, b) => rank(a.slug) - rank(b.slug) || a.index - b.index).map((x) => x.slug);
  return { slugs: all.slice(0, max), skipped: all.slice(max) };
}
