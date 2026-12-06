-- live definition (pg_get_functiondef), overloads: 1

-- args: p_surface text, p_selected_lemma text, p_required_pos text
CREATE OR REPLACE FUNCTION public.resolve_lexeme_for_surface_v1(p_surface text, p_selected_lemma text DEFAULT NULL::text, p_required_pos text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare a jsonb; cnt int;
begin
 if p_selected_lemma is not null then select jsonb_build_object('lexeme_id',l.id,'lemma',l.lemma,'pos',l.pos,'resolution','selected_lemma') into a
 from public.lexemes l where lower(l.lemma)=lower(p_selected_lemma) and (p_required_pos is null or l.pos=p_required_pos)
 order by public.d10_homograph_rank_v1(l.id),case when l.verification_status='source_verified' then 0 else 1 end,l.id limit 1; if a is not null then return a; end if; end if;
 select count(distinct f.lexeme_id) into cnt from public.lexeme_form_variants f join public.lexemes l on l.id=f.lexeme_id
 where f.verification_status='source_verified' and lower(f.normalized_value)=lower(p_surface) and (p_required_pos is null or l.pos=p_required_pos);
 if cnt=1 then select jsonb_build_object('lexeme_id',l.id,'lemma',l.lemma,'pos',l.pos,'resolution','unique_source_verified_surface') into a
 from public.lexeme_form_variants f join public.lexemes l on l.id=f.lexeme_id where f.verification_status='source_verified' and lower(f.normalized_value)=lower(p_surface)
 and (p_required_pos is null or l.pos=p_required_pos) order by f.is_primary desc nulls last,f.is_main desc nulls last,f.variant_rank nulls last,f.value limit 1; return a; end if;
 return jsonb_build_object('lexeme_id',null,'lemma',null,'pos',p_required_pos,'resolution',case when cnt=0 then 'not_found' else 'ambiguous_surface' end,'candidate_count',cnt);
end;$function$
