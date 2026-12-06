-- live definition (pg_get_functiondef), overloads: 1

-- args: p_root_pos text, p_root_lexeme_id uuid, p_expression_id uuid
CREATE OR REPLACE FUNCTION private.d10_family_member_ok_v1(p_root_pos text, p_root_lexeme_id uuid, p_expression_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  -- C-1118-05 (agreed 18.11.2026, queries 625 / 626): a NOUN root takes its family like a verb root - every expression
  -- bound from its own dictionary article (Ordbøkene sub-article of the article, NAOB «uttrykk» of its page). The AI
  -- answer "the noun is the core" (C-1117-11) is no longer required: 1065 of 1116 own expressions were "core", the
  -- "not core" ones were proverbs (category «Прислів'я», shown by the setting) and mostly wrong answers (vann i kneet,
  -- stifte familie, ta plass). The verdicts stay in private.d10_expr_noun_core_v1 (unused). Other parts of speech: no family.
  RETURN p_root_pos IN ('verb', 'noun', 'adjective');  -- C-1201-18: adjective roots too
END $function$
