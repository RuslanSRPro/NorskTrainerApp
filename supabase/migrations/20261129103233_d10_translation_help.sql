BEGIN;
DO $patch$
DECLARE
  src text := pg_get_functiondef('public.get_card_help_bundle_v1(uuid[])'::regprocedure);
  anchor text := 'public.get_card_help_context_v1(l.id)';
  replacement text := $body$coalesce(public.get_card_help_context_v1(l.id),'{}'::jsonb) || jsonb_build_object('translation_help',coalesce((
    select jsonb_agg(jsonb_build_object(
      'lang',b.language_code,'value',b.value,'source',b.source,'entry',b.entry_id,'sense',b.sense_ref,
      'step',coalesce(t.enrichment_evidence#>>'{main_sense,basis_step}',ctx.v->>'basis_step'),
      'provider',coalesce(ctx.v->>'basis_source',case when ctx.v->>'dictionary'='bm' then 'Ordbøkene' end),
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
  ),'[]'::jsonb))$body$;
BEGIN
  IF strpos(src,'''translation_help''')>0 THEN RETURN; END IF;
  IF array_length(string_to_array(src,anchor),1)<>2 THEN RAISE EXCEPTION 'Unexpected help bundle definition'; END IF;
  EXECUTE replace(src,anchor,replacement);
END;
$patch$;
COMMIT;
