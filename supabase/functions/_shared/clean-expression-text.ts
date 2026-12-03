// C-1203-02: the text of an expression (lemma / display form) is stored without leading, trailing or double spaces and
// without no-break spaces. The same rule runs in the database before every write (trigger a0_d10_expression_text_clean_v1),
// so a path that forgets it still cannot store a stray space; this helper cleans the text earlier, where it is read
// from a dictionary answer (Ordbøkene sub-article lemma) or taken from a candidate row.
export function cleanExpressionText(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const text = value.replace(/ /g, ' ').replace(/\s+/g, ' ').trim();
  return text === '' ? null : text;
}
