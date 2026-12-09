-- Close the direct Data API surface from the December 2026 access audit.
-- The client reads explicit columns, including the direct example reads in older builds.
do $harden$
declare
  audited_tables constant text[] := array[
    '_job_delete_audit',
    'canonical_dependency_action_activation_authority_v1',
    'dictionary_admission_rules',
    'entity_definitions',
    'entity_examples',
    'entity_translations',
    'expression_source_evidence',
    'grammar_golden_test_runs',
    'grammar_golden_tests',
    'grammar_kb_import_runs',
    'grammar_knowledge_candidates',
    'grammar_representative_rule_suite_v1',
    'grammar_runtime_compiler_plans_v1',
    'grammar_runtime_manifest_sources',
    'grammar_runtime_manifests',
    'grammar_shadow_analysis_runs',
    'grammar_shadow_v2_corpus_cases',
    'grammar_sources',
    'kelly_import_staging',
    'lexeme_compound_analyses',
    'lexeme_compound_components',
    'lexeme_form_variants_backup_20260720',
    'lexin_gloss_candidates',
    'pipeline_enrichment_chains',
    'translation_aspect_priority',
    'verification_history',
    'word_frequency_reference'
  ];
  client_read_tables constant text[] := array[
    'dictionary_admission_rules', 'entity_examples', 'entity_translations'
  ];
  internal_views constant text[] := array[
    'grammar_knowledge_candidate_execution_v',
    'grammar_knowledge_candidate_model_v',
    'grammar_shadow_v2_evaluation_detail_v'
  ];
  relation_name text;
  relation_oid oid;
  client_role text;
  previous_role constant text := current_setting('role');
begin
  perform pg_catalog.set_config('lock_timeout', '2s', true);
  perform pg_catalog.set_config('search_path', '', true);

  foreach relation_name in array audited_tables loop
    execute format('alter table public.%I enable row level security', relation_name);
    execute format(
      'revoke all on table public.%I from public, anon, authenticated',
      relation_name
    );
  end loop;

  grant select (normalized_value, rule_type, is_active, pos)
    on public.dictionary_admission_rules to authenticated;
  create policy app_read_active_function_word_rules
    on public.dictionary_admission_rules for select to authenticated
    using (is_active and rule_type = 'function_word' and pos is null);

  grant select (id, lexeme_id, expression_id, language_code, example_text, translation_uk, source, created_at)
    on public.entity_examples to authenticated;
  create policy app_read_norwegian_examples
    on public.entity_examples for select to authenticated
    using (language_code = 'nb');

  grant select (lexeme_id, expression_id, language_code, translation, sense_rank, translation_rank, source, translation_type)
    on public.entity_translations to authenticated;
  create policy app_read_card_translations
    on public.entity_translations for select to authenticated
    using (translation_type in ('primary', 'expression_primary', 'definition'));

  foreach relation_name in array internal_views loop
    execute format(
      'revoke all on table public.%I from public, anon, authenticated',
      relation_name
    );
  end loop;

  -- The existing read-only RPC returns the card help projection from fully qualified
  -- relations. Its callers can read all lexemes, but do not need raw evidence or definitions.
  alter function public.get_card_help_bundle_v1(uuid[]) security definer;
  alter function public.get_card_help_bundle_v1(uuid[]) set search_path = '';
  revoke all on function public.get_card_help_bundle_v1(uuid[]) from public, anon;
  grant execute on function public.get_card_help_bundle_v1(uuid[]) to authenticated, service_role;

  -- Close the owner-rights write path into the protected verification history.
  revoke all on function public.record_verification_change(text, uuid, text, text, text, text, jsonb)
    from public, anon, authenticated;
  grant execute on function public.record_verification_change(text, uuid, text, text, text, text, jsonb)
    to service_role;

  -- A privilege or object mismatch aborts the entire migration.
  foreach relation_name in array audited_tables || internal_views loop
    relation_oid := to_regclass(format('public.%I', relation_name));
    if relation_name = any(audited_tables) then
      if not exists (
        select 1 from pg_class
        where oid = relation_oid and relkind in ('r', 'p') and relrowsecurity
      ) then
        raise exception 'RLS is not enabled on %', relation_name;
      end if;
      if exists (
        select 1 from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) as server_privilege(name)
        where not has_table_privilege('service_role', relation_oid, server_privilege.name)
      ) then
        raise exception 'Service role lost a required permission on %', relation_name;
      end if;
    elsif not has_table_privilege('service_role', relation_oid, 'SELECT') then
      raise exception 'Service role lost read access to %', relation_name;
    end if;

    foreach client_role in array array['anon', 'authenticated'] loop
      if has_table_privilege(client_role, relation_oid, 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
        or has_any_column_privilege(client_role, relation_oid, 'INSERT,UPDATE,REFERENCES')
      then
        raise exception 'Unexpected % write access on %', client_role, relation_name;
      end if;
      if has_any_column_privilege(client_role, relation_oid, 'SELECT')
        is distinct from (client_role = 'authenticated' and relation_name = any(client_read_tables))
      then
        raise exception 'Unexpected % read access on %', client_role, relation_name;
      end if;
    end loop;
  end loop;

  if has_function_privilege('anon', 'public.get_card_help_bundle_v1(uuid[])', 'EXECUTE')
    or not has_function_privilege('authenticated', 'public.get_card_help_bundle_v1(uuid[])', 'EXECUTE')
    or not has_function_privilege('service_role', 'public.get_card_help_bundle_v1(uuid[])', 'EXECUTE')
    or has_function_privilege('anon', 'public.record_verification_change(text,uuid,text,text,text,text,jsonb)', 'EXECUTE')
    or has_function_privilege('authenticated', 'public.record_verification_change(text,uuid,text,text,text,text,jsonb)', 'EXECUTE')
    or not has_function_privilege('service_role', 'public.record_verification_change(text,uuid,text,text,text,text,jsonb)', 'EXECUTE')
  then
    raise exception 'Unexpected card help or verification history RPC privileges';
  end if;
  -- Check the actual query projections as the application role before committing.
  perform pg_catalog.set_config('role', 'authenticated', true);
  perform language_code, translation, sense_rank, translation_rank, source, translation_type
    from public.entity_translations
    where lexeme_id is null and translation_type in ('primary', 'expression_primary', 'definition')
      and false
    order by source, sense_rank nulls last, translation_rank;
  perform expression_id, language_code, translation, translation_rank, source
    from public.entity_translations
    where expression_id is null and source = 'ai_fallback' and translation_type = 'expression_primary'
      and false;
  perform id, lexeme_id, expression_id, language_code, example_text, translation_uk, source
    from public.entity_examples where language_code = 'nb' and false order by created_at;
  perform normalized_value
    from public.dictionary_admission_rules
    where is_active and rule_type = 'function_word' and pos is null and false;
  perform * from public.get_card_help_bundle_v1(array[]::uuid[]);
  perform pg_catalog.set_config('role', previous_role, true);
end;
$harden$;
