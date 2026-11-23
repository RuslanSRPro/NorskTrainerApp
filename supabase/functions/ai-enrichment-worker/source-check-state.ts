// Source workers use partial for a completed negative lookup as well as weaker evidence.
export function completedNegativeCheck(row: any): boolean {
  return row?.status === 'partial' && row?.found === false && row?.quality === 'not_found' &&
    !row.error_message && !row.error_code && !row.evidence?.verification_incomplete &&
    !row.evidence?.check_incomplete;
}
export function usableExpressionCheck(row: any): boolean {
  return row?.status === 'done' || completedNegativeCheck(row);
}
