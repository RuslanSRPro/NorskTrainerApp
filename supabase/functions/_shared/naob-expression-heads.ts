import { parseNaobSenses } from './d10-naob-forms.ts';
import { decodeHtmlEntities } from './html-entities.ts';

const key=(s:string)=>decodeHtmlEntities(s.replace(/<[^>]+>/g,' ')).normalize('NFC').toLocaleLowerCase('nb-NO').trim().replace(/^å\s+/,'').replace(/\s+/g,' ');
// An explicit meaning headword is a registered unit; a phrase in a quote is not.
export function naobMeaningHeadRecords(html:string,expression:string) {
  const senses=parseNaobSenses(html);
  const out:Array<{expression_lemma:string;anchor_id:string;definition:string;registration_kind:string}>=[];
  const marks=[...html.matchAll(/<div id="(\d+)">\s*<div>\s*<div class="betydning">/g)];
  for(let i=0;i<marks.length;i++){
    const m=marks[i];const chunk=html.slice(m.index!+m[0].length,marks[i+1]?.index??html.indexOf('</article>',m.index!));
    const own=chunk.split(/class="(?:sitatseksjon|eksempelseksjon|uttrykk)/)[0];
    const head=own.match(/<div class="betydningslemma inline-eske">([\s\S]*?)<\/div>/);
    const sense=senses.find(s=>s.sense_id===m[1]);
    if(head&&key(head[1])===key(expression)&&sense?.definition?.trim())
      out.push({expression_lemma:key(head[1]),anchor_id:m[1],definition:sense.definition,registration_kind:'meaning_headword'});
  }
  return out;
}

export function expressionParentQueries(expression:string):string[]{
  const skip=new Set(['å','seg','det','er','en','ei','et','til','for','med','på','av','etter','i','fra','og','ikke']);
  return [...new Set(key(expression).split(' ').filter(w=>/^[\p{L}-]{3,}$/u.test(w)&&!skip.has(w)))].slice(0,2);
}
