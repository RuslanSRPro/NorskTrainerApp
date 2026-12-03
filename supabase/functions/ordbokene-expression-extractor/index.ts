import { serve } from 'https://deno.land/std@0.224.0/http/server.ts';
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { conceptLabel, isLabelItem } from '../_shared/ordbokene-concepts.ts';
import { cleanExpressionText } from '../_shared/clean-expression-text.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
};

function normalizeKey(value: string): string {
  return value.toLowerCase().trim().replace(/\s+/g, ' ');
}

function jsonResponse(body: unknown, status = 200) {
  return Response.json(body, {
    status,
    headers: corsHeaders,
  });
}

export function renderContent(node: any): string | null {
  const content = node?.content;

  if (typeof content !== 'string') return null;

  const items = Array.isArray(node.items) ? [...node.items] : [];

  return content
    .replace(/\$/g, () => {
      const item = items.shift();

      if (!item) return '$';

      if (item.type_ === 'usage') {
        return item.text ?? '$';
      }

      // C-1117-08 (agreed 17.11.2026): a label is read by the concept snapshot (its expansion); an unknown code stays
      // visible as [code], as before. The original code stays in the saved payload of the sub-article.
      if (isLabelItem(item)) {
        if (typeof item.text === 'string') return item.text;
        const label = conceptLabel(String(item.id ?? ''));
        return label.role === 'unknown' ? `[${item.id}]` : label.text;
      }

      if (item.type_ === 'article_ref') {
        return item.lemmas?.[0]?.lemma ?? '$';
      }

      return item.text ?? item.id ?? '$';
    })
    .replace(/\s+/g, ' ')
    .trim();
}

function classifyCandidate(lemma: string): string {
  const value = lemma.trim().toLowerCase();

  if (value.endsWith('?')) return 'question_phrase';
  if (value.endsWith('!')) return 'exclamation_phrase';

  const tokens = value.split(/\s+/);

  if (
    tokens.some((t) =>
      [
        'jeg',
        'du',
        'han',
        'hun',
        'vi',
        'dere',
        'de',
        'det',
        'den',
        'noe',
        'hva',
      ].includes(t),
    )
  ) {
    return 'sentence_phrase';
  }

  return 'expression';
}

function collectSubArticles(node: unknown, out: any[] = []): any[] {
  if (!node || typeof node !== 'object') return out;

  if (Array.isArray(node)) {
    for (const item of node) collectSubArticles(item, out);
    return out;
  }

  const obj = node as Record<string, unknown>;

  if (obj.type_ === 'sub_article') {
    out.push(obj);
  }

  for (const value of Object.values(obj)) {
    collectSubArticles(value, out);
  }

  return out;
}

export function collectExamples(node: unknown, out: string[] = []): string[] {
  if (!node || typeof node !== 'object') return out;

  if (Array.isArray(node)) {
    for (const item of node) collectExamples(item, out);
    return out;
  }

  const obj = node as any;

  if (obj.type_ === 'example' && obj.quote) {
    const rendered = renderContent(obj.quote);
    if (rendered) out.push(rendered);
  }

  for (const value of Object.values(obj)) {
    collectExamples(value, out);
  }

  return out;
}

// C-1117-08: an explanation of only references ("jf." + article refs, or a bare ref) is not a definition
function referenceOnly(node: any): boolean {
  return typeof node?.content === 'string' && Array.isArray(node.items) && node.content.replace(/\$/g, '').trim() === '' &&
    node.items.some((i: any) => i?.type_ === 'article_ref') &&
    node.items.every((i: any) => i?.type_ === 'article_ref' ||
      (isLabelItem(i) && conceptLabel(String(i.id ?? '')).role === 'reference'));
}

// C-1117-08: the expression's OWN first explanation: a nested sub-article (an expression of this expression) is not
// entered, and a reference-only explanation is skipped
export function collectFirstExplanation(node: unknown, nested = false): string | null {
  if (!node || typeof node !== 'object') return null;

  if (Array.isArray(node)) {
    for (const item of node) {
      const found = collectFirstExplanation(item, nested);
      if (found) return found;
    }
    return null;
  }

  const obj = node as any;

  if (obj.type_ === 'sub_article' && nested) return null;

  if (obj.type_ === 'explanation' && !referenceOnly(obj)) {
    const rendered = renderContent(obj);
    if (rendered) return rendered;
  }

  for (const value of Object.values(obj)) {
    const found = collectFirstExplanation(value, true);
    if (found) return found;
  }

  return null;
}

function getSubArticleLemma(subArticle: any): string | null {
  return (
    subArticle?.article?.lemmas?.[0]?.lemma ??
    subArticle?.lemmas?.[0] ??
    null
  );
}

serve(async (req) => {
  try {
    if (req.method === 'OPTIONS') {
      return new Response('ok', { headers: corsHeaders });
    }

    const body = await req.json().catch(() => ({}));

    const articleId = Number(body.article_id);
    const dictionaryCode = String(body.dictionary_code ?? 'bm');
    // D10 13.11.2026 (C-1113-20, M010): prune_stale — after this extraction of a FRESH article (Audit, force_refresh),
    // candidates of this parent article that the article no longer has are removed with their 360 bindings
    // (d10_ordbokene_candidates_prune_v1). Default: no pruning.
    const pruneStale = body.prune_stale === true;

    if (!Number.isFinite(articleId) || articleId <= 0) {
      return jsonResponse(
        {
          ok: false,
          error: 'article_id is required',
        },
        400,
      );
    }

    if (!['bm', 'nn'].includes(dictionaryCode)) {
      return jsonResponse(
        {
          ok: false,
          error: 'dictionary_code must be bm or nn',
        },
        400,
      );
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse(
        {
          ok: false,
          error: 'Missing Supabase env vars',
        },
        500,
      );
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey);

    const { data: cachedArticle, error: cacheError } = await supabase
      .from('ordbokene_article_cache')
      .select('article_id, dictionary_code, lemma, payload')
      .eq('article_id', articleId)
      .eq('dictionary_code', dictionaryCode)
      .maybeSingle();

    if (cacheError) {
      return jsonResponse(
        {
          ok: false,
          stage: 'load_article_cache',
          error: cacheError.message,
          details: cacheError,
        },
        500,
      );
    }

    if (!cachedArticle?.payload) {
      return jsonResponse(
        {
          ok: false,
          stage: 'load_article_cache',
          error: 'article payload not found in cache',
          article_id: articleId,
          dictionary_code: dictionaryCode,
        },
        404,
      );
    }

    const payload = cachedArticle.payload;

    const parentLemma =
      cachedArticle.lemma ??
      payload?.lemmas?.[0]?.lemma ??
      payload?.lemmas?.[0]?.final_lexeme ??
      null;

    const subArticles = collectSubArticles(payload);

    const results = [];
    const skipped = [];

    for (const sub of subArticles) {
      const candidateArticleId = Number(
        sub.article_id ?? sub.article?.article_id,
      );

      // C-1203-02: Ordbøkene gives a lemma like «gripe til » with a trailing space: clean before the candidate is saved
      const lemma = cleanExpressionText(getSubArticleLemma(sub));
      const candidateDictionaryCode = sub.article?.dict_id ?? dictionaryCode;

      if (
        !Number.isFinite(candidateArticleId) ||
        !lemma ||
        typeof lemma !== 'string'
      ) {
        skipped.push({
          reason: 'missing candidate article_id or lemma',
        });
        continue;
      }

      const definitionPreview =
        collectFirstExplanation(sub.article?.body) ??
        collectFirstExplanation(sub) ??
        null;

      const examples = collectExamples(sub.article?.body).slice(0, 10);

      const normalizedKey = normalizeKey(lemma);
      const candidateKind = classifyCandidate(lemma);

      const { error: saveError } = await supabase.rpc(
        'save_ordbokene_expression_candidate',
        {
          p_parent_article_id: articleId,
          p_parent_dictionary_code: dictionaryCode,
          p_parent_lemma: parentLemma,

          p_candidate_article_id: candidateArticleId,
          p_candidate_dictionary_code: candidateDictionaryCode,

          p_lemma: lemma,
          p_normalized_key: normalizedKey,

          p_word_class: sub.article?.word_class ?? null,
          p_article_type: sub.article?.article_type ?? null,

          p_definition_preview: definitionPreview,
          p_examples: examples,
          p_payload: sub,
          p_candidate_kind: candidateKind,
        },
      );

      if (saveError) {
        return jsonResponse(
          {
            ok: false,
            stage: 'save_candidate',
            candidate_article_id: candidateArticleId,
            lemma,
            error: saveError.message,
            details: saveError,
          },
          500,
        );
      }

      results.push({
        candidate_article_id: candidateArticleId,
        lemma,
        normalized_key: normalizedKey,
        candidate_kind: candidateKind,
        word_class: sub.article?.word_class ?? null,
        article_type: sub.article?.article_type ?? null,
        definition_preview: definitionPreview,
        examples,
      });
    }

    let pruned: unknown = undefined;
    if (pruneStale && results.length > 0) {
      const { data: pruneData, error: pruneError } = await supabase.rpc('d10_ordbokene_candidates_prune_v1', {
        p_parent_article_id: articleId,
        p_dictionary_code: dictionaryCode,
        p_keep: results.map((r) => r.candidate_article_id),
      });
      if (pruneError) {
        return jsonResponse({ ok: false, stage: 'prune_stale_candidates', error: pruneError.message,
          details: pruneError }, 500);
      }
      pruned = pruneData;
    }

    return jsonResponse({
      ok: true,
      parent_article_id: articleId,
      parent_dictionary_code: dictionaryCode,
      parent_lemma: parentLemma,
      found: subArticles.length,
      saved: results.length,
      skipped: skipped.length,
      pruned,
      results,
    });
  } catch (err) {
    return jsonResponse(
      {
        ok: false,
        stage: 'unhandled_exception',
        error: err instanceof Error ? err.message : String(err),
        stack: err instanceof Error ? err.stack : null,
      },
      500,
    );
  }
});