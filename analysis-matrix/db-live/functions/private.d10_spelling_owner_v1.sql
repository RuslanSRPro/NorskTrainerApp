-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION private.d10_spelling_owner_v1(p_lexeme_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH me AS (SELECT l.id, l.lemma FROM public.lexemes l WHERE l.id = p_lexeme_id),
  cards AS (
    SELECT l.id, l.pos,
           (private.d10_lexin_learner_v1(l.id) OR private.d10_kelly_cefr_v1(l.lemma, l.pos) IS NOT NULL) AS learner,
           CASE l.pos WHEN 'verb' THEN 1 WHEN 'noun' THEN 2 WHEN 'adjective' THEN 3 WHEN 'adverb' THEN 4 ELSE 5 END AS ord
    FROM me JOIN public.lexemes l ON lower(l.lemma) = lower(me.lemma)
    WHERE coalesce(l.is_learning_lexeme, true) AND private.d10_is_main_homograph_v1(l.id)),
  pick AS (
    SELECT c.id FROM cards c
    WHERE c.learner OR NOT EXISTS (SELECT 1 FROM cards x WHERE x.learner)
    ORDER BY c.learner DESC, c.ord, c.id)
  SELECT CASE
    WHEN NOT private.d10_is_main_homograph_v1(p_lexeme_id) THEN 'not_owner'
    WHEN (SELECT count(*) FROM cards) <= 1 THEN 'owner'
    WHEN EXISTS (SELECT 1 FROM cards WHERE learner) THEN
      CASE WHEN NOT coalesce((SELECT learner FROM cards WHERE id = p_lexeme_id), false) THEN 'not_owner'
           WHEN (SELECT count(*) FROM cards WHERE learner) > 1 THEN 'co_owner' ELSE 'owner' END
    WHEN (SELECT id FROM pick LIMIT 1) = p_lexeme_id THEN 'owner'
    ELSE 'not_owner' END
$function$
