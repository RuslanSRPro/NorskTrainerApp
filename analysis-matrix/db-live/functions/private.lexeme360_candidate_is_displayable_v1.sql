-- live definition (pg_get_functiondef), overloads: 1

-- args: candidate jsonb
CREATE OR REPLACE FUNCTION private.lexeme360_candidate_is_displayable_v1(candidate jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  select
    candidate ->> 'verification_status' = 'candidate'
    and nullif(btrim(candidate ->> 'lexeme_id'), '') is null
    and nullif(btrim(candidate ->> 'lemma'), '') is not null
    and candidate ->> 'ordbokene_status' = 'sub_article'
    and private.lexeme360_subtype_is_displayable_v1(
      candidate ->> 'expression_subtype',
      false
    )
    and (
      nullif(btrim(candidate ->> 'ordbokene_article_id'), '') is not null
      or coalesce(candidate -> 'verification_evidence', 'null'::jsonb)::text
        ~ '"article_id"[[:space:]]*:[[:space:]]*"?[0-9]+'
    );
$function$
