-- 1147_audit_export_v1.sql (15.12.2026). READ ONLY. Repeatable. Nothing to edit: the LAST job is taken.
-- Another job: put its id between the quotes in "pin" below.
-- Result: ONE cell "export". SQL Editor -> Export -> Download CSV -> leave it in Downloads. Do not paste it into the chat.
set statement_timeout = '30s';
with pin(v) as (values ('')),
job as materialized (
  select j.* from public.lexeme_processing_jobs j, pin
  where case when pin.v <> '' then j.id::text = pin.v else true end order by j.created_at desc limit 1),
st as materialized (
  select s.* from private.d10_job_enrichment_item_state_v1 s where s.job_id = (select id from job)),
card as materialized (
  select distinct coalesce(s.expression_id, s.lexeme_id) as id, s.expression_id is not null as is_expr
  from st s where s.chain in ('expression_ai_fallback', 'authoritative_ai_fallback')),
name as materialized (
  select c.id, c.is_expr, coalesce(e.lemma, l.lemma) as lemma, case when c.is_expr then 'expression' else l.pos end as pos
  from card c left join public.expression_catalog e on c.is_expr and e.id = c.id
  left join public.lexemes l on not c.is_expr and l.id = c.id)
select jsonb_build_object(
  'v', 1,
  'job', (select jsonb_build_object('id', id, 'status', status, 'created_at', created_at, 'updated_at', updated_at) from job),
  'chains', (select jsonb_object_agg(k, n) from (select chain || ' ' || status || '/' || coalesce(outcome_code, '-') as k, count(*) as n from st group by 1) x),
  'items', (select jsonb_agg(jsonb_build_object('id', coalesce(s.expression_id, s.lexeme_id), 'chain', s.chain, 'status', s.status,
      'code', s.outcome_code, 'attempts', s.attempt_count, 'waits', s.wait_count,
      'reason', case when s.status in ('failed', 'no_data', 'retry') then coalesce(s.result_evidence #>> '{failure,reason}', left(s.last_error, 500)) end,
      'history', case when s.attempt_count > 0 then (select jsonb_agg(left(h ->> 'error', 300)) from jsonb_array_elements(s.result_evidence -> 'attempt_history') h) end))
    from st s where s.chain in ('expression_ai_fallback', 'authoritative_ai_fallback') or s.attempt_count > 0 or s.wait_count > 0 or s.status = 'failed'),
  'usage', (select jsonb_agg(jsonb_build_array(u.created_at, u.stage, u.model, u.effort, u.outcome, u.items, u.input_tokens, u.output_tokens) order by u.created_at)
    from private.d10_ai_usage_v1 u where u.job_id = (select id from job)),
  'verdicts', (select jsonb_agg(jsonb_build_object('id', v.entity_id, 'path', v.path, 'missing', v.missing, 'status', v.status,
      'refusal', v.refusal_code, 'note', v.close_note, 'key', md5(v.continuation_key), 'timeouts', v.timeout_count, 'at', v.created_at,
      'uk', v.proposal -> 'translation_ua', 'en', v.proposal -> 'translation_en', 'nb', v.proposal ->> 'example_nb',
      'reason', left(coalesce(v.review_evidence ->> 'reason', v.review_evidence #>> '{checks,reason}'), 400)) order by v.created_at)
    from private.d10_ai_review_continuation_v1 v where v.job_id = (select id from job)),
  'cards', (select jsonb_agg(jsonb_build_object('id', n.id, 'lemma', n.lemma, 'pos', n.pos,
      'tr', (select jsonb_agg(jsonb_build_array(t.language_code, t.translation, t.source, t.translation_rank, t.source_entry_id,
                t.enrichment_evidence #>> '{job_publication,job_id}' = (select id::text from job)) order by t.language_code, t.translation_rank)
             from public.entity_translations t where (n.is_expr and t.expression_id = n.id) or (not n.is_expr and t.lexeme_id = n.id and t.expression_id is null)),
      'ex', (select jsonb_agg(jsonb_build_array(x.source, x.example_text, x.translation_uk,
                x.enrichment_evidence #> '{example_highlights,nb,fragments}', x.enrichment_evidence #> '{example_highlights,uk,fragments}'))
             from public.entity_examples x where x.language_code = 'nb' and x.translation_uk is not null
               and ((n.is_expr and x.expression_id = n.id) or (not n.is_expr and x.lexeme_id = n.id and x.expression_id is null)))))
    from name n)
) as export;
