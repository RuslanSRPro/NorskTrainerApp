// Hash the exact HTML passed to the extractor, never a newer cache row.
export async function naobSnapshot(html: string, fetchedAt: unknown) {
  if (typeof fetchedAt !== 'string' || !Number.isFinite(Date.parse(fetchedAt))) {
    throw new Error('NAOB_SOURCE_FETCH_TIME_MISSING');
  }
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(html));
  return {
    source_fetched_at: fetchedAt,
    source_html_sha256: Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join(''),
    extracted_at: new Date().toISOString(),
  };
}
