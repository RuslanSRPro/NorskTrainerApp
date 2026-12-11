/** The Ukrainian endpoint also returns metadata arrays (resArray, ordbankList).
 * Only result contains the source entries used to authorize cleanup. */
export function completeHomonymAnswer(value: unknown): boolean {
  if (value === null || typeof value !== 'object') return false;
  const response = value as Record<string, unknown>;
  if (['error', 'errors', 'message', 'status'].some((key) => key in response)) return false;
  const sections = Array.isArray(value) ? value : response.result;
  return Array.isArray(sections) && sections.every((section) =>
    Array.isArray(section) && section.length > 0 && section.every((node) =>
      node && Number.isInteger(node.id) && typeof node.type === 'string' && node.type.trim() &&
      (node.text == null || typeof node.text === 'string')
    ) && section.some((node) => ['E-lem', 'N-lem'].includes(node.type)) &&
    section.some((node) => ['E-kat', 'N-kat', 'B-kat'].includes(node.type))
  );
}
