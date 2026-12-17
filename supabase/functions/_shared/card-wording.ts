// supabase/functions/_shared/card-wording.ts
// C-1218-09: the sentences that tell the TRANSLATOR to use the card's translation, in one place (the texts are unchanged). The
// reviewer recognises them by what they were built from, never by a search in their text.
export const cardShowsRule = (uk: string, en: string | null): string =>
  `The card shows the translation «${uk}»${en ? ` / «${en}»` : ''}: in the Ukrainian sentence render the target by «${uk}» in a ` +
  'suitable grammatical form; a close synonym of the same sense only where that would be unnatural. A sentence where the ' +
  'target has another sense than the card\'s translation is not a translation of this card\'s example.';
export const cardKeepsRule = (uk: string, en: string): string =>
  `The card keeps its translation «${uk}» / «${en}»: the example and its Ukrainian translation must illustrate exactly that sense.` +
  ` In the Ukrainian example translation render the target by «${uk}» in a suitable grammatical form; a close synonym of the same sense only where that would be unnatural. A fixed phrase or another sense of the article is not an example of this card.`;
