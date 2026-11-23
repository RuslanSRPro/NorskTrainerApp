import { throwIfSourceDeferred } from '../_shared/source-request.ts';
import type {
  AuthoritativeRelationCandidate,
  SourceCheck,
  LookupResult,
} from './types.ts';

import { saveLookupCache } from './cache.ts';
import { lookupSource } from './adapters.ts';

function sanitizeEvidence(
  raw: Record<string, unknown> | null | undefined,
) {
  const evidence = {
    ...(raw ?? {}),
  } as Record<string, unknown>;

  delete evidence.registered_entry;
  delete evidence.whole_unit_match;
  delete evidence.component_match;
  delete evidence.usage_match;

  return evidence;
}

function entityForCheck(
  check: SourceCheck,
): { type: 'lexeme' | 'expression'; id: string } | null {
  if (check.expression_id) {
    return {
      type: 'expression',
      id: check.expression_id,
    };
  }

  if (check.lexeme_id) {
    return {
      type: 'lexeme',
      id: check.lexeme_id,
    };
  }

  return null;
}

function normalizeRelationTarget(value: string): string {
  return value
    .toLowerCase()
    .trim()
    .replace(/\s+/g, ' ');
}

function validRelationCandidate(
  candidate: AuthoritativeRelationCandidate,
): boolean {
  const target = normalizeRelationTarget(
    candidate.target_text ?? '',
  );

  if (!target) return false;
  if (target.length < 2) return false;
  if (target.length > 80) return false;
  if (target.split(' ').length > 8) return false;

  return true;
}

async function saveAuthoritativeRelations(
  supabase: any,
  check: SourceCheck,
  result: LookupResult,
): Promise<void> {
  const entity = entityForCheck(check);

  if (!entity) return;

  const relations = result.authoritative_relations ?? [];

  if (!relations.length) return;

  for (const relation of relations) {
    if (!validRelationCandidate(relation)) {
      continue;
    }

    const rpcResult = await supabase.rpc(
      'save_authoritative_semantic_relation',
      {
        p_source_entity_type: entity.type,
        p_source_entity_id: entity.id,

        p_relation_type: relation.relation_type,

        p_target_text: normalizeRelationTarget(
          relation.target_text,
        ),

        p_source: relation.source,
        p_confidence: relation.confidence,

        p_status: 'candidate',

        p_evidence: {
          source_check_id: check.id,
          job_id: check.job_id,
          item_id: check.item_id,
          query: check.query,
          query_type: check.query_type,
          evidence_label: relation.evidence_label ?? null,
          version: 'authoritative-relation-persistence-v1',
        },

        p_urls: relation.url ? [relation.url] : [],

        p_target_entity_type: null,
        p_target_entity_id: null,
      },
    );

    if (!rpcResult) {
      throw new Error(
        `save_authoritative_semantic_relation returned undefined for check ${check.id}`,
      );
    }

    if (rpcResult.error) {
      throw new Error(
        `save_authoritative_semantic_relation failed for ${check.id}: ${rpcResult.error.message}`,
      );
    }
  }
}

export async function processSourceCheck(
  supabase: any,
  check: SourceCheck,
): Promise<void> {
  // Current production mode is audit: always ask the source again. The
  // cache receives fresh evidence for later read-mode use, but is never
  // treated as a completed audit check.
  // C-1117-17: the Lexin check keeps its full Ukrainian answer in the Lexin response cache (read by the translation
  // worker of the same job instead of a second request); a failed write never stops the check
  const result: LookupResult = await lookupSource(check, {
    onUkrainianResponse: async (data: unknown) => {
      const { error } = await supabase.rpc('d10_lexin_cache_put_v1', {
        p_query: check.query, p_lang: 'bokmål-ukrainsk', p_include_eng: true, p_response: data,
      });
      if (error) console.warn('lexical-worker: Lexin cache write failed', check.query, error.message);
    },
  }, async (payload, articleId) => {
    const { error } = await supabase.rpc('save_ordbokene_article_cache', {
      p_article_id: Number(articleId), p_dictionary_code: 'bm',
      p_lemma: payload.lemmas?.[0]?.lemma ?? check.query,
      p_word_class: payload.word_class ?? null, p_payload: payload,
    });
    if (error) throw new Error('ORDBOKENE_EXPRESSION_CACHE_WRITE_FAILED: ' + error.message);
    const { data: stored, error: readError } = await supabase.from('ordbokene_article_cache')
      .select('payload,fetched_at').eq('article_id', Number(articleId)).eq('dictionary_code', 'bm').single();
    if (readError || !stored?.payload) throw new Error('ORDBOKENE_EXPRESSION_CACHE_READ_FAILED');
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(stored.payload)));
    return { fetched_at: stored.fetched_at,
      json_sha256: Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, '0')).join('') };
  });
  // D10 15.10.2026: a failed lookup (source down) and an outage-fallback
  // result (articles fetched by known numbers, not a real search) no longer
  // overwrite the last good cached search; that search is the cache level of
  // the outage fallback (d10_last_ordbokene_search_v1).
  const outageFallback = Boolean((result.evidence as any)?.raw_preview?.lookup_fallback);
  if (result.status !== 'failed' && !outageFallback) await saveLookupCache(supabase, check, result);

  throwIfSourceDeferred();
  const evidence = {
    ...sanitizeEvidence(result.evidence),

    registered_entry: result.registered_entry ?? false,
    whole_unit_match: result.whole_unit_match ?? false,
    component_match: result.component_match ?? false,
    usage_match: result.usage_match ?? false,

    surface_form: check.surface_form ?? null,
    canonical_query: check.query,
  };

  const rpcResult = await supabase.rpc(
    'update_lexeme_source_check_status',
    {
      p_check_id: check.id,

      p_status: result.status,

      p_quality: result.quality,

      p_found: result.found,

      p_error_code: result.error ? 'lookup_error' : null,

      p_error_message: result.error ?? null,

      p_evidence: evidence,

      p_urls: result.urls ?? [],

      p_authoritative_relations:
        result.authoritative_relations ?? [],
    },
  );

  if (!rpcResult) {
    throw new Error(
      `update_lexeme_source_check_status returned undefined for check ${check.id}`,
    );
  }

  if (rpcResult.error) {
    throw new Error(
      `update_lexeme_source_check_status failed for ${check.id}: ${rpcResult.error.message}`,
    );
  }

  await saveAuthoritativeRelations(
    supabase,
    check,
    result,
  );
}
