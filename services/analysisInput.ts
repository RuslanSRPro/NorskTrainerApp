// Explicit comma lists and exact dictionary expressions use the full unit audit.
export function analysisInputEntries(text: string): string[] {
  return [...new Set(text.split(/[,\r\n]+/).map(value => value.trim()).filter(Boolean))];
}
export function isUnitAuditInput(text: string, exactExpression = false): boolean {
  const input = text.trim();
  if (!input || /[.!?;]/.test(input)) return false;
  if (input.includes(',')) return analysisInputEntries(input).length > 0;
  if (/\r|\n/.test(input)) return false;
  return /^(?:å|en|ei|et)?\s*\S+$/.test(input) || exactExpression;
}
export function expressionInputKey(value: string): string {
  return value.normalize('NFC').toLowerCase().trim().replace(/^å\s+/, '').replace(/\s+/g, ' ');
}
