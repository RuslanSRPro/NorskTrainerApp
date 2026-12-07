// C-1207-01 (decided 07.12.2026): a NAOB «se X» reference names its target only in the link: the text «se ane» has
// no homograph number, href="/ordbok/ane_1#53285175" has the article and the anchor of the expression there.
// Pure (no imports), so the test runs in Node.
// The first NAOB article link of a reference block -> its address (as NAOB writes it: Norwegian letters
// plain or percent-encoded, decoded and lower-cased like the cache key) and the anchor after "#", if any.
export function referenceLink(blockHtml: string): { slug: string | null; anchor: string | null } {
  const m = blockHtml.match(/href="\/ordbok\/([^"#?]+)(?:#(\d+))?"/);
  if (!m) return { slug: null, anchor: null };
  let slug = m[1];
  try { slug = decodeURIComponent(slug); } catch { /* keep as written */ }
  slug = slug.toLowerCase().trim().replace(/\s+/g, ' ');
  return { slug: /^[\p{L}\p{N}._-]+$/u.test(slug) ? slug : null, anchor: m[2] ?? null };
}

