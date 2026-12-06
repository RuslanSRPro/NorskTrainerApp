-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rule_id uuid, p_lexeme_id uuid
CREATE OR REPLACE FUNCTION public.execute_morphological_inflection_rule_v1(p_rule_id uuid, p_lexeme_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; l record; src text; tgt text; op text; source_key text; target_key text; suffix text; endings jsonb; expected text; ok boolean:=false; matched_ending text;
begin
 select * into r from public.grammar_rules where id=p_rule_id;
 if r.id is null then return jsonb_build_object('status','rule_not_found'); end if;
 if r.pattern_type<>'morphological_inflection' then return jsonb_build_object('status','wrong_pattern_type','pattern_type',r.pattern_type); end if;
 select * into l from public.lexemes where id=p_lexeme_id and pos='adjective';
 if l.id is null then return jsonb_build_object('status','no_evidence','reason','adjective_lexeme_not_found'); end if;
 source_key:=r.pattern->>'source_form_key'; target_key:=r.pattern->>'target_form_key'; op:=r.pattern->>'morph_operation'; suffix:=coalesce(r.pattern->>'suffix',''); endings:=coalesce(r.pattern->'source_endings','[]'::jsonb);
 select f.value into src from public.lexeme_form_variants f where f.lexeme_id=l.id and f.form_key=source_key and f.verification_status='source_verified' order by f.is_primary desc nulls last,f.is_main desc nulls last,f.variant_rank nulls last,f.value limit 1;
 select f.value into tgt from public.lexeme_form_variants f where f.lexeme_id=l.id and f.form_key=target_key and f.verification_status='source_verified' order by f.is_primary desc nulls last,f.is_main desc nulls last,f.variant_rank nulls last,f.value limit 1;
 if src is null or tgt is null then return jsonb_build_object('status','no_evidence','reason','source_verified_form_pair_missing','lemma',l.lemma,'source_form',src,'target_form',tgt); end if;
 if op='delete_penultimate_e_then_suffix' then
   select value #>> '{}' into matched_ending from jsonb_array_elements(endings) where src like '%'||(value #>> '{}') order by length(value #>> '{}') desc limit 1;
   if matched_ending is not null and matched_ending in ('el','en','er') then expected:=left(src,length(src)-2)||right(matched_ending,1)||suffix; ok:=expected=tgt; end if;
 elsif op='double_final_m_then_suffix_e' then
   expected:=src||'me'; ok=right(src,1)='m' and expected=tgt;
 elsif op='append_tt_to_final_vowel' then
   expected:=src||'tt'; ok=src ~ '[aeiouyæøå]$' and expected=tgt;
 else
   return jsonb_build_object('status','unsupported_operation','operation',op);
 end if;
 return jsonb_build_object('version','morphological-inflection-operator-v1','status',case when ok then 'matched' else 'no_match' end,'rule_code',r.code,'lemma',l.lemma,'source_form_key',source_key,'source_form',src,'target_form_key',target_key,'target_form',tgt,'expected_target',expected,'source_verified_pair',true,'productive_generation',false,'matched',ok);
end;
$function$
