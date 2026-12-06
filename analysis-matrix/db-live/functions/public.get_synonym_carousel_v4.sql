-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.get_synonym_carousel_v4(p_lexeme_id uuid)
 RETURNS TABLE(card_id uuid, lemma text, pos text, decision text, level text, target_entity_type text, target_entity_id uuid, my_sense text, my_sense_key text, my_sense_uk text, my_sense_en text, their_sense text, their_sense_uk text, their_sense_en text, reason text, my_sense_path text, my_sense_ord integer, pair_id uuid, can_replace_opened boolean, can_replace_target boolean, same_construction boolean, nuance_kind text, nuance_style text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
WITH me AS (
  SELECT 'lexeme'::text t, p_lexeme_id i WHERE p_lexeme_id IS NOT NULL
  UNION SELECT 'expression', x.id FROM public.expression_catalog x WHERE x.lexeme_id = p_lexeme_id
), oriented AS (
  SELECT x.*, m.t = x.head_type AND m.i = x.head_id AS forward,
    p.verification_evidence e
  FROM private.synonym_stored_pair_sides_v1 x
  
  JOIN public.synonym_pair_v1 p ON p.id=x.pair_id AND p.published
  JOIN me m ON (m.t=x.head_type AND m.i=x.head_id) OR (m.t=x.target_type AND m.i=x.target_id)
  WHERE EXISTS (SELECT 1 FROM public.authoritative_semantic_relations r
    WHERE r.source_entity_type=m.t AND r.source_entity_id=m.i
      AND r.target_entity_type=CASE WHEN m.t=x.head_type AND m.i=x.head_id THEN x.target_type ELSE x.head_type END
      AND r.target_entity_id=CASE WHEN m.t=x.head_type AND m.i=x.head_id THEN x.target_id ELSE x.head_id END
      AND r.relation_type='synonym' AND r.status='verified' AND r.source='synonym-verifier')
), info AS (
  SELECT o.*,
    CASE WHEN forward THEN target_type ELSE head_type END tt,
    CASE WHEN forward THEN target_id ELSE head_id END ti,
    CASE WHEN forward THEN head_lemma ELSE target_lemma END ml,
    CASE WHEN forward THEN head_sense ELSE target_sense END ms,
    CASE WHEN forward THEN head_article ELSE target_article END ma,
    CASE WHEN forward THEN target_lemma ELSE head_lemma END tl,
    CASE WHEN forward THEN head_path ELSE target_path END ms_path,
    CASE WHEN forward THEN head_ord ELSE target_ord END ms_ord,
    CASE WHEN forward THEN target_sense ELSE head_sense END ts,
    CASE WHEN forward THEN e->'substitution_forward' ELSE e->'substitution_reverse' END f,
    CASE WHEN forward THEN e->'substitution_reverse' ELSE e->'substitution_forward' END r
  FROM oriented o
)
SELECT
  card.cid, i.tl, coalesce(l.pos, CASE WHEN i.tt='expression' THEN 'expression' END),
  i.decision, CASE WHEN i.verifier_version LIKE 'rule:%' THEN 'dictionary' ELSE 'ai' END,
  i.tt, i.ti, i.ms,
  coalesce(i.ma::text, 'unknown') || ':' || public.d10_synonym_sense_key_v1(i.ml, i.ms),
  -- D10_synonym_stable_v1: sense translations = the pipeline translation chosen for this card+sense (or NULL)
  mf.chosen_uk, mf.chosen_en, i.ts, tf.chosen_uk, tf.chosen_en, i.reason, sp.sense_path, sp.def_ord, i.pair_id,
  CASE WHEN jsonb_typeof(i.f)='boolean' THEN i.f::text::boolean END,
  CASE WHEN jsonb_typeof(i.r)='boolean' THEN i.r::text::boolean END,
  CASE WHEN jsonb_typeof(i.e->'same_construction')='boolean' THEN (i.e->>'same_construction')::boolean END,
  -- D10_synonym_nuance_v1: label of a contextual pair; style of the shown word only when it differs from the opened word
  nu.kind, CASE WHEN nu.shown_reg IS DISTINCT FROM nu.opened_reg THEN nu.shown_reg END
FROM info i
CROSS JOIN LATERAL (SELECT CASE WHEN i.tt='lexeme' THEN i.ti
  ELSE (SELECT x.lexeme_id FROM public.expression_catalog x WHERE x.id=i.ti) END cid) card
JOIN public.lexemes l ON l.id=card.cid


LEFT JOIN LATERAL (SELECT i.ms_path sense_path,i.ms_ord def_ord) sp ON true
LEFT JOIN private.synonym_sense_fit_v1 mf ON mf.fit = 'match'
  AND mf.fit_key = i.e->>(CASE WHEN i.forward THEN 'source_fit_key' ELSE 'target_fit_key' END)
LEFT JOIN private.synonym_sense_fit_v1 tf ON tf.fit = 'match'
  AND tf.fit_key = i.e->>(CASE WHEN i.forward THEN 'target_fit_key' ELSE 'source_fit_key' END)
LEFT JOIN LATERAL (
  SELECT nv.kind,
    CASE WHEN pp.target_entity_type = i.tt AND pp.target_entity_id = i.ti THEN nv.register_target ELSE nv.register_source END AS shown_reg,
    CASE WHEN pp.target_entity_type = i.tt AND pp.target_entity_id = i.ti THEN nv.register_source ELSE nv.register_target END AS opened_reg
  FROM private.synonym_nuance_v1 nv JOIN public.synonym_pair_v1 pp ON pp.id = nv.pair_id
  WHERE nv.pair_id = i.pair_id AND nv.status = 'done' AND nv.snapshot_hash = pp.snapshot_hash) nu ON true
WHERE card.cid <> p_lexeme_id AND l.dictionary_status IS DISTINCT FROM 'excluded'
ORDER BY i.pair_id,card.cid,i.ms;
$function$
