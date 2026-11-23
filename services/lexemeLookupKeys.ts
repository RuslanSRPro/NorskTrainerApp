// Lookup aliases only. Stored lemma/display_form and card identity are never rewritten.
export function lexemeLookupKeys(query:string, normalize:(s:string)=>string = s=>s.toLowerCase().trim().replace(/\s+/g,' ')):string[] {
  const original=String(query??'').trim();
  if(!original)return [];
  const bare=normalize(original.replace(/^å\s+/i,'').replace(/^(en|ei|et)\s+/i,''));
  return [...new Set([original,normalize(original),bare,...(bare?[`å ${bare}`]:[])].filter(Boolean))];
}

// Prefer the catalog's explicit identity over an older prefix-only duplicate.
// Read-only: no aliases, merges, hidden cards or new records are written.
export async function canonicalExpressionLookup(client:any, key:string, fields:string):Promise<any|null> {
  if(!key.includes(' '))return null;
  const catalog=await client.rpc('d10_lookup_expression_lexeme_v1',{p_key:key});
  if(catalog.error)throw new Error('Expression identity lookup failed: '+catalog.error.message);
  if(typeof catalog.data!=='string'||!catalog.data)return null;
  const card=await client.from('lexemes').select(fields).eq('id',catalog.data).eq('is_learning_lexeme',true).eq('pos','expression').maybeSingle();
  if(card.error)throw new Error('Canonical expression card read failed: '+card.error.message);
  return card.data??null;
}

export async function resolveLookupCardIds(client:any,ids:string[]):Promise<string[]> {
  const unique=[...new Set(ids.filter(Boolean))],out:string[]=[];
  for(let start=0;start<unique.length;start+=200){
    const chunk=unique.slice(start,start+200);
    const {data,error}=await client.rpc('d10_resolve_card_ids_v1',{p_ids:chunk});
    if(error)throw new Error('Card identity resolution failed: '+error.message);
    const rows=new Map<string,string>();
    for(const row of data??[]){
      if(!chunk.includes(row.requested_id)||typeof row.canonical_id!=='string')throw new Error('Unrelated card identity response');
      rows.set(row.requested_id,row.canonical_id);
    }
    for(const id of chunk){if(!rows.has(id))throw new Error('Incomplete card identity response');out.push(rows.get(id)!);}
  }
  return [...new Set(out)];
}
