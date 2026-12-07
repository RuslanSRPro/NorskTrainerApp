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

// C-1207-04 (decided 07.12.2026): the candidates in the order current publication -> head word articles -> stored
// addresses (each once), without the addresses already read in this analysis; one portion of `max` per attempt and the
// rest as `unread` (the caller reports an incomplete check, never a negative, while something is unread).
export function orderNaobProofCandidates(groups: { current: readonly string[]; search: readonly string[]; stored: readonly string[] },
  read: readonly string[] = [], max = MAX_NAOB_PROOF_SLUGS): { all: string[]; slugs: string[]; unread: string[] } {
  const seen = new Set<string>();
  const all: string[] = [];
  for (const slug of [...groups.current, ...groups.search, ...groups.stored]) {
    if (slug && !seen.has(slug)) { seen.add(slug); all.push(slug); }
  }
  const done = new Set(read);
  const pending = all.filter((slug) => !done.has(slug));
  return { all, slugs: pending.slice(0, max), unread: pending.slice(max) };
}
