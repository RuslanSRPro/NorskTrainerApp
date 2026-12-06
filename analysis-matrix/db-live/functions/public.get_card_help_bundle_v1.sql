-- live definition (pg_get_functiondef), overloads: 1

-- args: p_ids uuid[]
CREATE OR REPLACE FUNCTION public.get_card_help_bundle_v1(p_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, stars integer, rating jsonb, definition_rows jsonb, context jsonb)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF coalesce(cardinality(p_ids),0) > 100 THEN
    RAISE EXCEPTION 'at most 100 card IDs per help batch' USING ERRCODE='22023';
  END IF;
  RETURN QUERY
  SELECT l.id, s.stars::integer, s.rating,
    coalesce((SELECT jsonb_agg(jsonb_build_object('lang',d.language_code,'text',d.text)
      ORDER BY d.kind,d.entry_order NULLS LAST,d.sense_rank NULLS LAST,d.translation_rank NULLS LAST,d.source_entry_id NULLS LAST,d.id)
      FROM (
        SELECT 0 AS kind,e.id,e.language_code,e.definition AS text,
          NULL::integer AS entry_order,NULL::integer AS sense_rank,NULL::integer AS translation_rank,e.source_entry_id
        FROM public.entity_definitions e WHERE e.lexeme_id=l.id AND e.expression_id IS NULL
        UNION ALL
        SELECT 1,t.id,t.language_code,t.translation,t.entry_order::integer,t.sense_rank::integer,t.translation_rank::integer,NULL::integer
        FROM public.entity_translations t
        WHERE t.lexeme_id=l.id AND t.expression_id IS NULL AND t.translation_type='definition'
      ) d), '[]'::jsonb),
    coalesce(public.get_card_help_context_v1(l.id),'{}'::jsonb) || jsonb_build_object('translation_help',coalesce((
    select jsonb_agg(jsonb_build_object(
      'lang',b.language_code,'value',b.value,'source',b.source,'entry',b.entry_id,'sense',b.sense_ref,
      'step',coalesce(t.enrichment_evidence#>>'{main_sense,basis_step}',ctx.v->>'basis_step'),
      'provider',coalesce(ctx.v->>'basis_source',case when ctx.v->>'dictionary'='bm' then 'Ordbokene' end),
      'gloss',coalesce((select s->>'definition' from jsonb_array_elements(case when jsonb_typeof(ctx.v->'senses')='array' then ctx.v->'senses' else '[]'::jsonb end) s
        where b.sense_ref is not null and b.sense_ref in (s->>'sense_id',s->>'ref') limit 1),
        case when jsonb_typeof(ctx.v->'definitions')='array' then case when jsonb_array_length(ctx.v->'definitions')=1 then ctx.v#>>'{definitions,0}' end end),
      'others',case when b.source='lexin' then (select jsonb_agg(x.val order by x.r,x.val) from (
        select btrim(u.translation) val,min(u.translation_rank) r from public.entity_translations u
        where u.lexeme_id is not distinct from t.lexeme_id and u.expression_id is not distinct from t.expression_id
          and (u.lexeme_id=l.id or u.expression_id=t.expression_id)
          and u.source='lexin' and u.source_entry_id=t.source_entry_id and u.language_code=b.language_code
          and u.translation_type=t.translation_type and u.id<>t.id and btrim(u.translation)<>b.value
        group by btrim(u.translation)) x) end
    ) order by b.language_code desc) from public.d10_card_translation_basis_v1(array[l.id]) b
    join public.entity_translations t on t.id=b.translation_id
    cross join lateral (select t.enrichment_evidence#>'{review,approved_proposal,context}' v) ctx
  ),'[]'::jsonb))
  FROM public.lexemes l
  LEFT JOIN public.verification_stars_v1 s ON s.entity_type='lexeme' AND s.entity_id=l.id
  WHERE l.id=ANY(p_ids);
END;
$function$
