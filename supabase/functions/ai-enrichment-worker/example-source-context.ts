import { parseNaobArticle } from '../_shared/d10-naob-forms.ts';
import { examplePattern, ordbokeneMorphology, type SourceMorphology } from './example-target.ts';

type Item = { candidate: { id?: string; lemma: string; pos: string | null; selectedContext?: string }; missing: string[] };
const lower = (s: unknown) => String(s ?? '').normalize('NFC').toLocaleLowerCase('nb-NO').trim();
// C-1207-06 (D, decided 07.12.2026): the forms of an expression component with a confirmed identity - a root card bound
// through a NAOB / Ordbøkene parent article, its forms published from its own Ordbøkene article
// (d10_expression_component_forms_v1). Only a root whose lemma is a word of the expression; one candidate (or exactly
// one verb among several), otherwise none. A read failure or no candidate keeps the previous result.
// C-1216-16 (audit 08ac6ffb: stå elg, ligge på egg, ha i sitt brød): the root card is the noun (elg), and only its forms were
// sent - the reviewer refused the right «stod», «ligger», «har» as unsupported. The paradigm of the leading verb comes beside
// the noun's (other_components), never instead of it: «like tall» begins with a word that is no verb there.
export function componentMorphology(lemma: string, rows: any[]): SourceMorphology | null {
  // a confirmed verb root and the fallback verb would compete: decided together, as before
  if (rows.some((r: any) => r?.root_lexeme_id != null && r.pos === 'verb')) return oneComponent(lemma, rows);
  const confirmed = oneComponent(lemma, rows.filter((r: any) => r?.root_lexeme_id != null));
  const leading = oneComponent(lemma, rows.filter((r: any) => r?.root_lexeme_id == null));
  if (!confirmed || !leading) return confirmed ?? leading;
  return { ...confirmed, other_components: [leading] } as SourceMorphology;
}
function oneComponent(lemma: string, rows: any[]): SourceMorphology | null {
  const words = new Set(examplePattern(lemma, true).filter(p => p.kind === 'fixed').flatMap(p => p.forms));
  const byRoot = new Map<string, any[]>();
  for (const r of rows) if (words.has(lower(r?.lemma))) byRoot.set(String(r.root_lexeme_id), [...(byRoot.get(String(r.root_lexeme_id)) ?? []), r]);
  let roots = [...byRoot.values()];
  if (roots.length > 1) {
    const verbs = roots.filter(list => list[0]?.pos === 'verb');
    roots = verbs.length === 1 ? verbs : [];
  }
  if (roots.length !== 1) return null;
  const list = roots[0];
  const forms = list.flatMap((r: any) => [...(r.primary_values ?? []), ...(r.alternative_values ?? [])]
    .filter((v: unknown) => typeof v === 'string' && v.trim()).map((value: string) => ({ value, form_key: String(r.form_key) })));
  if (!forms.length) return null;
  const keys = new Set(forms.map((f: any) => f.form_key));
  const pos = String(list[0].pos);
  const required = pos === 'verb' ? ['infinitive','present','preterite','past_participle','imperative']
    : pos === 'noun' ? ['noun_singular_indefinite','noun_singular_definite','noun_plural_indefinite','noun_plural_definite'] : [];
  return { status: 'available', lemma: lower(list[0].lemma), pos, source: 'Ordbokene', article_id: String(list[0].article_id),
    url: `https://ord.uib.no/bm/article/${list[0].article_id}.json`, forms,
    complete: required.length > 0 && required.every(k => keys.has(k)), via: list[0].root_lexeme_id === null ? 'expression_v2_component' : 'expression_root' } as SourceMorphology;
}
/** The component's paradigm with the NAOB forms added - only for the same word: the same lemma and part of speech, and an
 *  inflected form in common when NAOB gives one (a homonym with another inflection is never merged). */
export function completedMorphology(naob: SourceMorphology, component: SourceMorphology | null): SourceMorphology {
  const c: any = component, n: any = naob;
  if (!c || c.status !== 'available' || lower(c.lemma) !== lower(n.lemma) || c.pos !== n.pos) return naob;
  const base = new Set(['infinitive', 'noun_singular_indefinite', 'positive', 'base']);
  const have = new Set((c.forms ?? []).map((f: any) => lower(f.value)));
  const inflected = (n.forms ?? []).filter((f: any) => !base.has(f.form_key) && lower(f.value) !== lower(n.lemma));
  if (inflected.length && !inflected.some((f: any) => have.has(lower(f.value)))) return naob;
  const extra = (n.forms ?? []).filter((f: any) => !have.has(lower(f.value)));
  return { ...c, forms: [...(c.forms ?? []), ...extra], completed_from: { source: 'NAOB', url: n.url ?? null } } as SourceMorphology;
}
// Batched reads of source caches only. A lexeme_id, a saved card form or old AI approval is never required.
// C-1207-19 stage B: with readerOf every read of a card goes through d10_basis_read_v1 of that card (its manifest), so the
// forms the example review sees are part of the checked basis (stage A read them outside the manifest). NAOB pages are
// read by their key (the slug), not by an address string.
export type ExampleSourceReader = (kind: string, args: Record<string, unknown>, errorCode: string) => Promise<{ rows: any[]; meta: any }>;
export async function attachExampleSourceContext(client: any, items: Item[],
  readerOf?: (candidate: Item['candidate']) => ExampleSourceReader | null): Promise<void> {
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
    const okSlugs = [...slugs].filter(s => /^[\p{L}\p{N}_-]+$/u.test(s));
    return { ...i, context, head, ids: [...ids], slugs: okSlugs, urls: okSlugs.map(s => `https://naob.no/ordbok/${s}`) };
  });
  if (!prepared.length) return;
  if (readerOf && prepared.every(i => readerOf(i.candidate))) {
    for (const item of prepared) {
      const read = readerOf(item.candidate)!;
      const bmRows: any[] = [];
      for (const id of item.ids) {
        const r = await read('ordbokene_article', { dictionary_code: 'bm', article_id: Number(id) }, 'EXAMPLE_SOURCE_READ_FAILED');
        if (r.rows.length && r.meta?.payload) bmRows.push({ article_id: id, payload: r.meta.payload, fetched_at: r.meta.fetched_at });
      }
      const naobRows: any[] = [];
      for (const slug of item.slugs) {
        const r = await read('naob_page', { slug }, 'EXAMPLE_SOURCE_READ_FAILED');
        if (r.rows.length && typeof r.meta?.html === 'string') naobRows.push({ url: `https://naob.no/ordbok/${slug}`, html: r.meta.html, fetched_at: r.meta.fetched_at });
      }
      const component = item.candidate.pos === 'expression' && typeof item.candidate.id === 'string'
        ? (await read('component_forms', { expression_id: item.candidate.id }, 'EXAMPLE_SOURCE_READ_FAILED')).rows : [];
      attachOne(item, { data: bmRows, error: null }, { data: naobRows, error: null }, { data: component, error: null });
    }
    return;
  }
  const ids = [...new Set(prepared.flatMap(i => i.ids))];
  const urls = [...new Set(prepared.flatMap(i => i.urls))];
  // C-1207-06 (D): component forms of the expressions in this batch (one call)
  const expressionIds = [...new Set(prepared.filter(i => i.candidate.pos === 'expression' && typeof i.candidate.id === 'string')
    .map(i => i.candidate.id as string))];
  const componentForms = expressionIds.length
    ? await client.rpc('d10_expression_component_forms_v1', { p_expression_ids: expressionIds.slice(0, 200) })
    : { data: [], error: null };
  if (componentForms.error) console.warn('example-source-context: component forms read failed', String(componentForms.error?.message ?? componentForms.error));
  const [bm, naob] = await Promise.all([
    ids.length ? client.from('ordbokene_article_cache').select('article_id,payload,fetched_at').eq('dictionary_code','bm').in('article_id',ids)
      : { data: [], error: null },
    urls.length ? client.from('naob_article_cache').select('url,html,fetched_at').in('url',urls)
      : { data: [], error: null },
  ]);
  for (const item of prepared) attachOne(item, bm, naob, componentForms);
}

function attachOne(item: any, bm: { data: any[] | null; error: any }, naob: { data: any[] | null; error: any },
  componentForms: { data: any[] | null; error: any }): void {
  {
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
    // C-1207-06 (D): no forms from the basis articles -> the forms of the component with a confirmed root identity
    if (morphology.status !== 'available' && item.candidate.pos === 'expression' && !componentForms.error) {
      const own = (componentForms.data ?? []).filter((r: any) => String(r.expression_id) === item.candidate.id);
      const component = componentMorphology(item.candidate.lemma, own);
      if (component) morphology = component;
    }
    // C-1216-10: a NAOB article lists only its irregular forms (no present tense: 224 of 229 verb expressions), and the reviewer
    // refused «behersker», «sitter» as unsupported. The same word's full paradigm of the confirmed root card completes it.
    else if (item.candidate.pos === 'expression' && morphology.source === 'NAOB' && !componentForms.error) {
      const own = (componentForms.data ?? []).filter((r: any) => String(r.expression_id) === item.candidate.id);
      const component: any = componentMorphology(item.candidate.lemma, own);
      // C-1216-16: the paradigm of the NAOB headword may be the leading verb beside a noun root
      const all = component ? [component, ...(component.other_components ?? [])] : [];
      const same = all.find((c: any) => lower(c.lemma) === lower(morphology.lemma) && c.pos === morphology.pos) ?? component;
      const { other_components: _own, ...paradigm } = same ?? {};
      const others = all.filter((c: any) => lower(c.lemma) !== lower(morphology.lemma)).map(({ other_components: _o, ...c }: any) => c);
      morphology = { ...completedMorphology(morphology, same ? paradigm as SourceMorphology : null), ...(others.length ? { other_components: others } : {}) } as SourceMorphology;
    }
    item.candidate.selectedContext = JSON.stringify({ ...item.context, example_pattern: examplePattern(item.candidate.lemma,item.candidate.pos==='expression'),
      example_morphology: morphology });
  }
}
