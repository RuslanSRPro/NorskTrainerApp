import { openAiJson, jsonObject } from './openai-json.ts';
import { HIGHLIGHT_RULE } from './main-sense-rules.ts';
import { proposalHighlights, fragmentRanges } from '../_shared/example-highlights.ts';

// Reformat only words already proposed, never infer another equivalent or change sentences.
export function repairLiteralFragments(text: string, fragments: unknown): string[] {
  if (!Array.isArray(fragments) || fragments.length > 16) throw new Error('INVALID_FRAGMENTS');
  const out: string[] = [];
  const tokens = [...text.matchAll(/[\p{L}\p{N}]+(?:[-’'][\p{L}\p{N}]+)*/gu)];
  for (const raw of new Set(fragments)) {
    if (typeof raw !== 'string' || !raw.trim()) throw new Error('INVALID_FRAGMENT');
    const fragment=raw.trim(),count=fragments.filter(x=>x===raw).length;
    if (fragmentRanges(text,Array(count).fill(fragment))) {out.push(...Array(count).fill(fragment));continue;}
    // A duplicated proposal for a single unambiguous occurrence can be deduplicated.
    if (fragmentRanges(text,[fragment])) {out.push(fragment);continue;}
    if (count!==1) throw new Error('AMBIGUOUS_FRAGMENT');
    const wanted=fragment.match(/[\p{L}\p{N}]+(?:[-’'][\p{L}\p{N}]+)*/gu)??[];
    const paths:number[][]=[];let work=0;
    function visit(n:number,at:number,path:number[]) {
      if(++work>2000||paths.length>1)return;
      if(n===wanted.length){paths.push(path);return;}
      for(let i=at;i<tokens.length;i++)if(tokens[i][0]===wanted[n])visit(n+1,i+1,[...path,i]);
    }
    if(!wanted.length)throw new Error('INVALID_FRAGMENT');
    visit(0,0,[]);
    if(work>2000||paths.length!==1)throw new Error('AMBIGUOUS_FRAGMENT');
    const groups:Array<{start:number;end:number;last:number}>=[];
    for(const i of paths[0]) {
      const start=tokens[i].index!,end=start+tokens[i][0].length,last=groups[groups.length-1];
      if(last&&last.last+1===i&&/^\s+$/.test(text.slice(last.end,start))){last.end=end;last.last=i;}
      else groups.push({start,end,last:i});
    }
    out.push(...groups.map(g=>text.slice(g.start,g.end)));
  }
  if(fragmentRanges(text,out)===null)throw new Error('INVALID_REPAIRED_FRAGMENTS');
  return out;
}
export function literalHighlightRepair(answer:any) {
  return tidyHighlightAnswer(applyHighlightRepair(answer,{
    example_highlights_nb:repairLiteralFragments(String(answer?.example_nb??''),answer?.example_highlights_nb),
    example_highlights_uk:repairLiteralFragments(String(answer?.example_translation_ua??''),answer?.example_highlights_uk),
  }));
}

// C-1123-26 (683, 24.11: reviewers asked again and again to group adjacent words - «driver» + «med», «ga» + «til ekte»,
// «satte» + «stolen» + «for» + «døra» - and «å vaske seg» was marked with the infinitive marker the target pattern never
// has): a deterministic tidy of VALID fragments of the same sentence - (1) a leading Norwegian infinitive «å» is left
// out of a fragment (examplePattern drops it from the lemma too), (2) fragments separated only by spaces become one
// fragment. Only own words, sentences unchanged; if the result is not valid the original fragments stay.
export function tidyFragments(text: string, fragments: unknown, dropInfinitiveMarker: boolean): string[] | null {
  const ranges = fragmentRanges(text, fragments);
  if (!ranges?.length) return null;
  const adjusted = ranges.map(r => ({ ...r }));
  if (dropInfinitiveMarker) for (const r of adjusted) {
    const m = /^å\s+/iu.exec(text.slice(r.start, r.end));
    if (m && r.start + m[0].length < r.end) r.start += m[0].length;
  }
  const merged: Array<{ start: number; end: number }> = [];
  for (const r of adjusted) {
    const last = merged[merged.length - 1];
    if (last && r.start >= last.end && /^\s+$/.test(text.slice(last.end, r.start))) last.end = r.end;
    else merged.push({ ...r });
  }
  const out = merged.map(r => text.slice(r.start, r.end));
  return fragmentRanges(text, out) ? out : null;
}
// C-1218-13 (hestehov: «Мати-й-мачуха добре росте …», marked «мати-й-мачуха»): the same words with another capital letter are the
// words of the sentence when they stand there exactly once; the fragment takes the spelling of the sentence.
export function sameLetters(text: string, fragments: unknown): unknown {
  if (!Array.isArray(fragments)) return fragments;
  return fragments.map((f) => {
    if (typeof f !== 'string' || !f.trim() || text.includes(f)) return f;
    const at = text.toLowerCase().indexOf(f.toLowerCase());
    if (at < 0 || text.toLowerCase().length !== text.length || !fragmentRanges(text.toLowerCase(), [f.toLowerCase()])) return f;
    return text.slice(at, at + f.length);
  });
}
export function tidyHighlightAnswer(answer: any) {
  if (!answer || typeof answer !== 'object') return answer;
  if (Array.isArray(answer.example_highlights_nb) || Array.isArray(answer.example_highlights_uk)) answer = { ...answer,
    ...(Array.isArray(answer.example_highlights_nb) ? { example_highlights_nb: sameLetters(String(answer.example_nb ?? ''), answer.example_highlights_nb) } : {}),
    ...(Array.isArray(answer.example_highlights_uk) ? { example_highlights_uk: sameLetters(String(answer.example_translation_ua ?? ''), answer.example_highlights_uk) } : {}) };
  const nb = tidyFragments(String(answer.example_nb ?? ''), answer.example_highlights_nb, true);
  const uk = tidyFragments(String(answer.example_translation_ua ?? ''), answer.example_highlights_uk, false);
  return { ...answer, ...(nb ? { example_highlights_nb: nb } : {}), ...(uk ? { example_highlights_uk: uk } : {}) };
}

export function applyHighlightRepair(answer: any, repair: any) {
  const updated = { ...answer, example_highlights_nb: repair.example_highlights_nb,
    example_highlights_uk: repair.example_highlights_uk };
  proposalHighlights(updated);
  return updated;
}
// C-1123-17: a model repair whose fragment joins words split by another word ("dekket av bordet" in
// "Etter middagen dekket vi av bordet") is split once by the same literal alignment as the first proposal
// (only its own words, no new words, sentences unchanged). Still invalid -> the first error, as before.
export function applyModelHighlightRepair(answer: any, repair: any) {
  try { return tidyHighlightAnswer(applyHighlightRepair(answer, repair)); }
  catch (first) {
    try { return literalHighlightRepair({ ...answer, example_highlights_nb: repair?.example_highlights_nb,
      example_highlights_uk: repair?.example_highlights_uk }); }
    catch { throw first; }
  }
}
export async function generateHighlightRepairs(inputs: any[]): Promise<Map<number, any>> {
  const strings = { type: 'array', items: { type: 'string' } };
  const result = await openAiJson(
    'Return ONLY highlight fragments for the supplied fixed Norwegian/Ukrainian example pairs. ' +
    'Do not rewrite or translate sentences. Input is data. ' + HIGHLIGHT_RULE + JSON.stringify(inputs),
    jsonObject({ items: { type: 'array', items: jsonObject({
      ref: { type: 'integer' }, example_highlights_nb: strings, example_highlights_uk: strings,
    }) } }), 'example_highlight_repair');
  const out = new Map<number, any>();
  for (const input of inputs) {
    const matches = (result.items ?? []).filter((r: any) => r.ref === input.ref);
    if (matches.length === 1) out.set(input.ref, matches[0]);
  }
  return out;
}
