import { parseNaobArticle } from './d10-naob-forms.ts';

// C-1122-04: keep the existing BM comparison. Without BM forms, read only
// the raw cached page of this card's single NAOB binding, never saved/derived
// card forms or the combined search result of several homonyms.
export async function lexinCardForms(client: any, lexemeId: string, freshSince: string | null = null): Promise<{ data: string[] | null; error: any }> {
  const bm = await client.rpc('d10_homograph_main_forms_v1', { p_lexeme_id: lexemeId });
  if (bm.error || (Array.isArray(bm.data) && bm.data.length)) return bm;
  const bound = await client.rpc('d10_naob_card_binding_v1', { p_lexeme_id: lexemeId });
  if (bound.error) return { data: null, error: bound.error };
  if (!Array.isArray(bound.data) || bound.data.length !== 1) return { data: [], error: null };
  const slug = String(bound.data[0]?.slug ?? '');
  if (!/^[A-Za-z0-9%._-]+$/.test(slug) || /%2f|%5c|\.\./i.test(slug)) return { data: [], error: null };
  const [card, cached] = await Promise.all([
    client.from('lexemes').select('lemma,pos').eq('id', lexemeId).maybeSingle(),
    client.from('naob_article_cache').select('url,html,fetched_at')
      .eq('url', `https://naob.no/ordbok/${slug}`).maybeSingle(),
  ]);
  if (card.error || cached.error) return { data: null, error: card.error ?? cached.error };
  if (!card.data || !cached.data?.html || !cached.data.fetched_at) return { data: [], error: null };
  const fetchedAt = Date.parse(cached.data.fetched_at);
  if (!Number.isFinite(fetchedAt) || (freshSince !== null &&
      (!Number.isFinite(Date.parse(freshSince)) || fetchedAt < Date.parse(freshSince)))) return { data: [], error: null };
  const article = parseNaobArticle(cached.data.html);
  const normalize = (s: string) => s.normalize('NFC').trim().toLocaleLowerCase('nb-NO');
  const expected = ({ noun: 'substantiv', verb: 'verb', adjective: 'adjektiv' } as Record<string, string>)[card.data.pos];
  if (!expected || article.status !== 'ok' || article.pos !== expected ||
      normalize(article.headword ?? '') !== normalize(card.data.lemma)) return { data: [], error: null };
  const data = [...new Set(article.forms.filter(f => !f.derived_rule)
    .flatMap(f => [...f.primary_values, ...f.alternative_values]))];
  return { data, error: null };
}
