-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.subordinate_connector_inventory_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare items jsonb:='[]'::jsonb; r record; prov jsonb;
begin
  -- Existing manually/lexically curated class members are authoritative inputs.
  for r in
    select distinct m.normalized_lemma as connector
    from public.grammar_lexical_class_members m
    join public.grammar_lexical_classes c on c.id=m.class_id
    where c.code='subjunction_connector' and c.is_active and m.is_active and m.normalized_lemma is not null
    order by m.normalized_lemma
  loop
    select coalesce(jsonb_agg(jsonb_build_object(
      'source_type','lexical_class_member','member_id',m.id,'class_id',c.id,'source',m.source,
      'pos',m.pos,'confidence',m.confidence,'evidence',m.evidence
    ) order by m.id),'[]'::jsonb)
    into prov
    from public.grammar_lexical_class_members m
    join public.grammar_lexical_classes c on c.id=m.class_id
    where c.code='subjunction_connector' and c.is_active and m.is_active and m.normalized_lemma=r.connector;
    items:=items||jsonb_build_array(jsonb_build_object(
      'connector',r.connector,'status','resolved','effective_lexical_class','subjunction_connector',
      'classification_source','existing_lexical_class','provenance',prov
    ));
  end loop;

  -- Release-scoped source overlay: only exact, source-verified details.subjunction facts.
  for r in
    select c.extracted_payload#>>'{details,subjunction}' as connector
    from public.grammar_knowledge_candidates c
    where c.status in ('verified','source_verified')
      and c.extracted_payload#>>'{semantic_block}' like 'subordinate_clause.%'
      and nullif(c.extracted_payload#>>'{details,subjunction}','') is not null
      and not exists(
        select 1 from public.grammar_lexical_class_members m
        join public.grammar_lexical_classes lc on lc.id=m.class_id
        where lc.code='subjunction_connector' and lc.is_active and m.is_active
          and m.normalized_lemma=c.extracted_payload#>>'{details,subjunction}'
      )
    group by c.extracted_payload#>>'{details,subjunction}'
    order by c.extracted_payload#>>'{details,subjunction}'
  loop
    select coalesce(jsonb_agg(jsonb_build_object(
      'source_type','verified_nrg_exact_subjunction','candidate_id',c.id,
      'candidate_code',e.candidate_code,'source_section',c.source_section,'verification_status',c.status,
      'title',c.title,'semantic_block',c.extracted_payload#>>'{semantic_block}'
    ) order by c.source_section,e.candidate_code),'[]'::jsonb)
    into prov
    from public.grammar_knowledge_candidates c
    left join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
    where c.status in ('verified','source_verified')
      and c.extracted_payload#>>'{semantic_block}' like 'subordinate_clause.%'
      and c.extracted_payload#>>'{details,subjunction}'=r.connector;
    items:=items||jsonb_build_array(jsonb_build_object(
      'connector',r.connector,'status','resolved','effective_lexical_class','subjunction_connector',
      'classification_source','verified_nrg_exact_subjunction_overlay','provenance',prov
    ));
  end loop;

  return jsonb_build_object(
    'version','subordinate-connector-inventory-v1','status','ready','items',items,
    'summary',jsonb_build_object(
      'resolved_connector_count',jsonb_array_length(items),
      'global_lexical_class_mutation',false,
      'broad_introducer_lists_promoted',false
    )
  );
end;
$function$
