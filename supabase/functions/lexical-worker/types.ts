export type SourceName =
  | 'NAOB'
  | 'Ordbokene'
  | 'Lexin'
  | 'Wiktionary'
  | 'Språkrådet';

export type SourceCheck = {
  id: string;
  claimed_at?: string;
  job_id: string;
  item_id: string;

  lexeme_id: string | null;
  expression_id: string | null;

  source: SourceName;

  stage: string;

  query: string;
  query_type: string;
  surface_form?: string | null;
  // Loaded from the processing item for the Ordbøkene check; absent for other sources.
  pos?: string | null;
  expected_expression_article?: { articleId: string; parentArticleId: string; parentArticleIds?: string[] } | null;
  // Bokmål article identity already bound to the resolved token lexeme
  // (lexeme_form_display_v2.article_ids for that lexeme and POS). Used only to
  // choose between several same-POS homonym articles; never for text lookup.
  bound_token_article_ids?: string[] | null;
  // D10 15.10.2026: article numbers of the last successful exact Ordbøkene
  // search for this word and POS (our lookup cache). Used ONLY when the live
  // search fails with a server error and no bound article is known.
  cached_search_article_ids?: string[] | null;
  cached_search_checked_at?: string | null;
  // D10 07.11.2026 (D10_naob_family_v4): the expression is a NAOB "uttrykk" of its head
  // word's article (catalog entry from NAOB + binding to the verb). The NAOB check then
  // answers from this evidence: the live NAOB search finds no own article for an uttrykk.
  naob_registered_expression?: { slugs: string[]; url: string | null; records?: unknown[]; usage_records?: unknown[]; proof_kind?: string }
    // C-1207-04: candidate articles left unread in this attempt -> the check is incomplete, not negative
    | { incomplete: true; read_slugs: string[]; unread_slugs: string[] } | null;

  attempt_count: number;
  max_attempts: number;
};

export type AuthoritativeRelationCandidate = {
  relation_type:
    | 'synonym_candidate'
    | 'related_candidate'
    | 'derived_candidate'
    | 'compound_component_candidate';

  target_text: string;

  source: SourceName;

  confidence: 'high' | 'medium' | 'low';

  evidence_label?: string;
  url?: string;
};

export type LookupResult = {
  status: 'done' | 'partial' | 'failed';

  quality:
    | 'strong'
    | 'medium'
    | 'weak'
    | 'not_found'
    | 'error';

  found: boolean;

  registered_entry?: boolean;
  whole_unit_match?: boolean;
  component_match?: boolean;
  usage_match?: boolean;

  evidence?: Record<string, unknown>;

  urls?: string[];

  authoritative_relations?: AuthoritativeRelationCandidate[];

  error?: string | null;
};
