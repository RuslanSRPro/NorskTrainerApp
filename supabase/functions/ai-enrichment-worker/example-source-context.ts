import { parseNaobArticle } from '../_shared/d10-naob-forms.ts';
import { examplePattern, ordbokeneMorphology, type SourceMorphology } from './example-target.ts';

type Item = { candidate: { lemma: string; pos: string | null; selectedContext?: string }; missing: string[] };
// Batched reads of source caches only. A lexeme_id, a saved card form or old AI approval is never required.
export async function attachExampleSourceContext(client: any, items: Item[]): Promise<void> {
  const prepared = items.filter(i => i.missing.includes('example') && i.candidate.selectedContext).map(i => {
    const context = JSON.parse(i.candidate.selectedContext!);
    const head = examplePattern(i.candidate.lemma,i.candidate.pos==='expression')[0]?.forms[0] ?? i.candidate.lemma;
    const ids = new Set<string>();
    if (/^\d+$/.test(String(context.article_id ?? ''))) ids.add(String(context.article_id));
    const noExplanation = context.article_without_explanation_ids ?? [];
    if (noExplanation.length === 1 && /^\d+$/.test(String(noExplanation[0]))) ids.add(String(noExplanation[0]));
    const slugs = new Set<string>();
    if (Array.isArray(context.sources)) {
      for (const s of context.sources) {
        const provider = s.provider ?? s.source;
        if (provider === 'NAOB') {
          if (typeof s.slug === 'string') slugs.add(s.slug);
          if (typeof s.source_id === 'string' && /^[\p{L}\p{N}_-]+$/u.test(s.source_id)) slugs.add(s.source_id);
          if (typeof s.url === 'string') {
            try { const u=new URL(s.url); if(u.origin==='https://naob.no' && /^\/ordbok\/[^/]+$/.test(u.pathname)) slugs.add(decodeURIComponent(u.pathname.slice(8))); } catch { /* not a source address */ }
          }
        }
        const id = s.article_id ?? s.source_id;
        if (provider === 'Ordbokene' && /^\d+$/.test(String(id ?? ''))) ids.add(String(id));
      }
    } else {
      for (const m of String(context.sources?.NAOB ?? '').matchAll(/NAOB ([^\s"|:()]+) \(/g)) slugs.add(m[1]);
    }
    if (typeof context.naob_choice?.slug === 'string') slugs.add(context.naob_choice.slug);
    return { ...i, context, head, ids: [...ids], urls: [...slugs].filter(s => /^[\p{L}\p{N}_-]+$/u.test(s))
      .map(s => `https://naob.no/ordbok/${s}`) };
  });
  if (!prepared.length) return;
  const ids = [...new Set(prepared.flatMap(i => i.ids))];
  const urls = [...new Set(prepared.flatMap(i => i.urls))];
  const [bm, naob] = await Promise.all([
    ids.length ? client.from('ordbokene_article_cache').select('article_id,payload,fetched_at').eq('dictionary_code','bm').in('article_id',ids)
      : { data: [], error: null },
    urls.length ? client.from('naob_article_cache').select('url,html,fetched_at').in('url',urls)
      : { data: [], error: null },
  ]);
  for (const item of prepared) {
    // A phrase has no universal head POS. Only its own source article may establish it.
    const pos = item.candidate.pos === 'expression' ? null : item.candidate.pos;
    const sources: SourceMorphology[] = [];
    if (!bm.error) for (const row of bm.data ?? []) {
      if (!item.ids.includes(String(row.article_id))) continue;
      const parsed = ordbokeneMorphology(row.payload,String(row.article_id),item.head,pos);
      if (parsed.status === 'available') sources.push({ ...parsed, fetched_at: row.fetched_at });
    }
    // Several own articles are not one paradigm. Never merge a homonym's forms.
    let morphology: SourceMorphology = sources.length === 1 ? sources[0] : {
      status:'unavailable', lemma:item.head, pos, reason: sources.length > 1 ? 'source_identity_ambiguous' : bm.error ? 'source_cache_read_failed' : 'source_forms_missing' };
    if (!sources.length && !naob.error) {
      const matching = (naob.data ?? []).filter((r: any) => item.urls.includes(r.url)).flatMap((row: any) => {
        const article = parseNaobArticle(row.html);
        const actualPos = ({substantiv:'noun',verb:'verb',adjektiv:'adjective'} as Record<string,string>)[article.pos ?? ''];
        if (!actualPos || article.status !== 'ok' || article.headword?.normalize('NFC').toLocaleLowerCase('nb-NO') !== item.head || (pos && actualPos !== pos)) return [];
        const forms = article.forms.filter(f => !f.derived_rule).flatMap(f => [...f.primary_values,...f.alternative_values]
          .map(value => ({value,form_key:f.form_key})));
        return forms.length ? [{status:'available' as const, lemma:item.head,pos:actualPos,source:'NAOB',url:row.url,
          fetched_at:row.fetched_at,forms,accepted_articles:article.articles,complete:false}] : [];
      });
      if (matching.length === 1) morphology=matching[0];
      else if (matching.length > 1) morphology={status:'unavailable',lemma:item.head,pos,reason:'source_identity_ambiguous'};
    }
    item.candidate.selectedContext = JSON.stringify({ ...item.context, example_pattern: examplePattern(item.candidate.lemma,item.candidate.pos==='expression'),
      example_morphology: morphology });
  }
}
