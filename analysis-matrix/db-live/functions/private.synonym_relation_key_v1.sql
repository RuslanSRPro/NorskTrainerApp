-- live definition (pg_get_functiondef), overloads: 1

-- args: p_snapshot jsonb, p_target uuid, p_article text
CREATE OR REPLACE FUNCTION private.synonym_relation_key_v1(p_snapshot jsonb, p_target uuid, p_article text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- D10_synonym_stable_v2 (02.11.2026): exactly the fields the relation verifier shows to the AI (pairInput in
  -- verifier-core.ts): source word, part of speech, meaning, context label, sense group (article, path, focus,
  -- group definitions, group examples); target word, part of speech, definitions, article. Not included:
  -- translations and general examples (the AI does not see them).
  SELECT md5(jsonb_build_object('contract', 'relation-v2',
    's_type', p_snapshot->'source'->'entity_type', 's_id', p_snapshot->'source'->'entity_id',
    's_lemma', p_snapshot->'source'->'lemma', 's_pos', p_snapshot->'source'->'part_of_speech',
    's_def', p_snapshot->'source'->'definition_nb', 's_context', p_snapshot->'source'->'context_label',
    's_sense', p_snapshot->'source'->'sense_context',
    't_type', p_snapshot->'target'->'entity_type', 't_id', p_target,
    't_lemma', p_snapshot->'target'->'lemma', 't_pos', p_snapshot->'target'->'part_of_speech',
    't_defs', p_snapshot->'target'->'definitions_nb', 't_article', p_snapshot->'target'->'article_id',
    'article', p_article)::text);
$function$
