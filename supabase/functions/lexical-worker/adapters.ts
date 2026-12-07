import type {
  SourceCheck,
  LookupResult,
} from './types.ts';

import type {
  SourceLookupResult,
} from '../verification/adapters/shared.ts';

import { checkNAOBLive } from '../verification/adapters/naob.ts';
import { checkOrdbokeneLive } from '../verification/adapters/ordbokene.ts';
import { checkWiktionaryLive } from '../verification/adapters/wiktionary.ts';
import { checkSpraakradetLive } from '../verification/adapters/sprakradet.ts';
import { checkLexinLive, type LexinCheckOptions } from '../verification/adapters/lexin.ts';
import { posScope, type PosScopedLookup } from '../verification/adapters/pos-scope.ts';

export async function lookupSource(
  check: SourceCheck,
  // C-1117-17: where the Lexin check hands its full Ukrainian answer (the Lexin response cache)
  lexinOptions: LexinCheckOptions = {},
  onExpressionArticle?: (payload: any, articleId: string) => Promise<Record<string, unknown>>,
): Promise<LookupResult> {
  if (check.stage !== 'lemma') {
    return {
      status: 'failed',
      quality: 'error',
      found: false,
      error: `Unsupported stage in worker v1: ${check.stage}`,
    };
  }

  try {
    const query = check.query;

    // D10 07.11.2026 (D10_naob_family_v4): NAOB uttrykk of the head word's article.
    // C-1207-04 (decided 07.12.2026): the expression proof did not read all its candidate articles in this attempt. A
    // positive registration of the live check still counts; anything else is an incomplete check (retried, then
    // SOURCE_CHECK_INCOMPLETE) - a search known to be incomplete never answers "not in NAOB" (D73).
    const proofState = check.naob_registered_expression as any;
    if (check.source === 'NAOB' && proofState?.incomplete === true) {
      const live = await checkNAOBLive(query, query, check.pos);
      if (live.found && live.registered_entry && live.whole_unit_match) return normalizeSourceLookupResult(live);
      return normalizeSourceLookupResult({
        source: 'NAOB', checked: false, found: false, quality: 'not_checked',
        registered_entry: false, whole_unit_match: false, component_match: false, usage_match: false, urls: [],
        evidence_label: 'NAOB: candidate articles of the expression not all read in this attempt; check incomplete',
        raw_preview: { check_incomplete: true, incomplete_reason: 'naob_proof_candidates_not_read',
          read_slugs: proofState.read_slugs ?? [], unread_slugs: proofState.unread_slugs ?? [] },
        pos_scope: posScope(null, [], null),
      } as PosScopedLookup);
    }
    if (check.source === 'NAOB' && (check.naob_registered_expression as any)?.slugs?.length) {
      if ((check.naob_registered_expression as any).proof_kind === 'usage') {
        const proof=check.naob_registered_expression as any;
        return normalizeSourceLookupResult({source:'NAOB',checked:true,found:true,quality:'usage_example_match',
          registered_entry:false,whole_unit_match:true,component_match:false,usage_match:true,
          urls:proof.url?[proof.url]:[],evidence_label:'NAOB: exact expression in source example or citation (2 stars)',
          raw_preview:{usage_records:proof.usage_records??[],naob_slugs:proof.slugs},pos_scope:posScope(null,[],null)} as PosScopedLookup);
      }
      const registered = check.naob_registered_expression as any;
      return normalizeSourceLookupResult({
        source: 'NAOB',
        checked: true,
        found: true,
        quality: 'registered_entry',
        registered_entry: true,
        whole_unit_match: true,
        component_match: false,
        usage_match: false,
        urls: registered.url ? [registered.url] : [],
        evidence_label: 'NAOB uttrykk in the head word article',
        note: 'D10_naob_family_v4: expression registered as uttrykk of NAOB article(s) ' + registered.slugs.join(', '),
        raw_preview: { naob_slugs: registered.slugs, naob_uttrykk: true, records: registered.records ?? [] },
        pos_scope: posScope(null, [], null),
      } as PosScopedLookup);
    }

    const result =
      check.source === 'NAOB'
        ? await checkNAOBLive(query, query, check.pos)
        : check.source === 'Ordbokene'
          ? await checkOrdbokeneLive(query, query, check.pos, check.expected_expression_article, check.bound_token_article_ids,
              check.cached_search_article_ids?.length
                ? { articleIds: check.cached_search_article_ids, checkedAt: check.cached_search_checked_at ?? null }
                : null, onExpressionArticle)
          : check.source === 'Wiktionary'
            ? await checkWiktionaryLive(query, query, check.pos)
            : check.source === 'Språkrådet'
              ? await checkSpraakradetLive(
                  query,
                  query,
                )
              : check.source === 'Lexin'
                ? await checkLexinLive(
                    query,
                    query,
                    check.pos,
                    lexinOptions,
                  )
                : null;

    if (!result) {
      return {
        status: 'failed',
        quality: 'error',
        found: false,
        error: `Unknown source: ${check.source}`,
      };
    }

    // D10 15.10.2026 (step B): Ordbøkene filters by the card POS itself, so a
    // found article is a POS match. Språkrådet shows no POS.
    const scoped: PosScopedLookup = result as PosScopedLookup;
    if (!scoped.pos_scope) {
      scoped.pos_scope = check.source === 'Ordbokene' && check.query_type === 'token' && result.found === true && check.pos
        ? posScope(check.pos, [check.pos], 'ordbokene_pos_filter')
        : posScope(check.query_type === 'token' ? check.pos : null, [], null);
    }
    return normalizeSourceLookupResult(scoped);
  } catch (error) {
    return {
      status: 'failed',
      quality: 'error',
      found: false,
      error:
        error instanceof Error
          ? error.message
          : String(error),
    };
  }
}

// C-1206-03 (decided 06.12.2026): a check the source did not finish (quality not_checked, raw_preview.check_incomplete:
// NAOB pages / article not opened, Språkrådet page not recognized, a Wiktionary domain or a Lexin dictionary not read)
// is a FAILED check: update_lexeme_source_check_status retries it (3 attempts, Ordbøkene server errors 4); after the
// attempts it stays failed and the promotion reports the unit as SOURCE_CHECK_INCOMPLETE (problem list, re-run from
// there). Before: stored as 'partial' like a complete "not found", never retried, and read as absence in the source.
export function sourceCheckIncomplete(result: PosScopedLookup): string | null {
  const preview = result.raw_preview as Record<string, unknown> | null | undefined;
  if (preview && typeof preview === 'object' && preview.check_incomplete === true) {
    return String(preview.incomplete_reason ?? 'check_incomplete');
  }
  return result.quality === 'not_checked' ? 'not_checked' : null;
}

export function normalizeSourceLookupResult(
  result: PosScopedLookup,
): LookupResult {
  const incomplete = result.quality === 'error' ? null : sourceCheckIncomplete(result);
  if (incomplete) {
    return {
      status: 'failed',
      quality: 'error',
      found: false,
      registered_entry: false,
      whole_unit_match: false,
      component_match: false,
      usage_match: false,
      urls: result.urls,
      authoritative_relations: [],
      evidence: {
        source: result.source,
        original_quality: result.quality,
        evidence_label: result.evidence_label,
        note: result.note,
        raw_preview: result.raw_preview,
        check_incomplete: true,
        incomplete_reason: incomplete,
        requested_pos: result.pos_scope?.requested_pos ?? null,
        found_pos: result.pos_scope?.found_pos ?? [],
        pos_match: result.pos_scope?.pos_match ?? 'not_applicable',
        pos_basis: result.pos_scope?.pos_basis ?? null,
      },
      error: `CHECK_INCOMPLETE:${incomplete}` + (result.error ? `: ${String(result.error).slice(0, 300)}` : ''),
    };
  }
  return {
    status:
      result.quality === 'error'
        ? 'failed'
        : result.quality === 'not_found' ||
            result.quality === 'not_checked'
          ? 'partial'
          : 'done',

    quality:
      result.quality ===
        'registered_entry' ||
      result.quality ===
        'structured_entry_match'
        ? 'strong'
        : result.quality ===
              'exact_expression_match' ||
            result.quality ===
              'learner_dictionary' ||
            result.quality ===
              'normative_reference'
          ? 'medium'
          : result.quality ===
                'not_found'
            ? 'not_found'
            : result.quality === 'error'
              ? 'error'
              : 'weak',

    found: result.found === true,

    registered_entry:
      result.registered_entry,

    whole_unit_match:
      result.whole_unit_match,

    component_match:
      result.component_match,

    usage_match:
      result.usage_match,

    urls: result.urls,

    authoritative_relations:
      result.authoritative_relations,

    evidence: {
      source: result.source,

      original_quality:
        result.quality,

      evidence_label:
        result.evidence_label,

      note: result.note,

      raw_preview:
        result.raw_preview,

      // C-1116-19 (translation basis, step 4): the source's senses as records, when the adapter parsed them
      ...(Array.isArray((result as any).senses) && (result as any).senses.length
        ? { senses: (result as any).senses } : {}),

      // D10 15.10.2026 (step B): additive, read by the server tier.
      requested_pos: result.pos_scope?.requested_pos ?? null,
      found_pos: result.pos_scope?.found_pos ?? [],
      pos_match: result.pos_scope?.pos_match ?? 'not_applicable',
      pos_basis: result.pos_scope?.pos_basis ?? null,
    },

    error: result.error ?? null,
  };
}
