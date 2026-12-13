begin;
set local statement_timeout='6s';
set local search_path = pg_catalog, pg_temp;
create temp table pg_temp.lexeme_processing_jobs(id uuid,created_at timestamptz,input_type text,summary jsonb,status text);
create temp table pg_temp.lexemes(id uuid,is_learning_lexeme boolean);
create temp table pg_temp.lexeme_processing_items(job_id uuid,lexeme_id uuid,expression_id uuid,match_type text,current_stage text);
create temp table pg_temp.m307v2_family(job_id uuid,expression_id uuid);
create temp table pg_temp.d10_entity_frequency_v1(lexeme_id uuid,expression_id uuid);
create temp table pg_temp.d10_frequency_queue_v1(lexeme_id uuid unique,expression_id uuid unique,job_id uuid,status text default 'pending',attempts int default 0,enqueued_at timestamptz default now(),lease_until timestamptz,last_error text,done_at timestamptz);
CREATE OR REPLACE FUNCTION pg_temp.m307v2_enqueue(p_job_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO pg_catalog, pg_temp
AS $function$
-- D10 M307: refresh explicitly audited cards while preserving the existing fill path.
DECLARE v_n integer := 0; v_m integer := 0;
  audit_start timestamptz;
BEGIN
  IF p_job_id IS NULL THEN RETURN 0; END IF;
  SELECT created_at INTO audit_start FROM pg_temp.lexeme_processing_jobs
    WHERE id = p_job_id AND input_type = 'text' AND summary->'isolated_mode' = 'true'::jsonb
      AND status IN ('completed','needs_manual_review');
  IF audit_start IS NOT NULL THEN
    INSERT INTO pg_temp.d10_frequency_queue_v1 AS q (lexeme_id, job_id)
    SELECT DISTINCT i.lexeme_id, p_job_id FROM pg_temp.lexeme_processing_items i
    JOIN pg_temp.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
    WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
      AND (NOT EXISTS (SELECT 1 FROM pg_temp.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
        OR (audit_start IS NOT NULL AND i.match_type = 'token' AND i.current_stage = 'semantic_audit'))
    ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE
      SET job_id = excluded.job_id, status = 'pending', attempts = 0,
          enqueued_at = now(), lease_until = NULL, last_error = NULL, done_at = NULL
      WHERE q.status IN ('done','failed') AND q.job_id IS DISTINCT FROM excluded.job_id
        AND (audit_start IS NULL OR q.enqueued_at < audit_start);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    INSERT INTO pg_temp.d10_frequency_queue_v1 AS q (expression_id, job_id)
    SELECT DISTINCT x.expression_id, p_job_id FROM (
      SELECT i.expression_id FROM pg_temp.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
      UNION SELECT fi.expression_id FROM pg_temp.m307v2_family fi WHERE fi.job_id = p_job_id) x
    WHERE (NOT EXISTS (SELECT 1 FROM pg_temp.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
        OR (audit_start IS NOT NULL AND EXISTS (SELECT 1 FROM pg_temp.lexeme_processing_items ai
          WHERE ai.job_id = p_job_id AND ai.expression_id = x.expression_id
            AND ai.current_stage = 'semantic_audit' AND ai.match_type = 'expression' AND ai.lexeme_id IS NOT NULL)))
    ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE
      SET job_id = excluded.job_id, status = 'pending', attempts = 0,
          enqueued_at = now(), lease_until = NULL, last_error = NULL, done_at = NULL
      WHERE q.status IN ('done','failed') AND q.job_id IS DISTINCT FROM excluded.job_id
        AND (audit_start IS NULL OR q.enqueued_at < audit_start);
    GET DIAGNOSTICS v_m = ROW_COUNT;
    RETURN v_n + v_m;
  END IF;

  INSERT INTO pg_temp.d10_frequency_queue_v1 (lexeme_id, job_id)
  SELECT DISTINCT i.lexeme_id, p_job_id FROM pg_temp.lexeme_processing_items i
  JOIN pg_temp.lexemes l ON l.id = i.lexeme_id AND coalesce(l.is_learning_lexeme, true)
  WHERE i.job_id = p_job_id AND i.lexeme_id IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM pg_temp.d10_entity_frequency_v1 f WHERE f.lexeme_id = i.lexeme_id)
  ON CONFLICT (lexeme_id) WHERE lexeme_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN pg_temp.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE pg_temp.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN pg_temp.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE pg_temp.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  INSERT INTO pg_temp.d10_frequency_queue_v1 (expression_id, job_id)
  SELECT DISTINCT x.expression_id, p_job_id FROM (
    SELECT i.expression_id FROM pg_temp.lexeme_processing_items i WHERE i.job_id = p_job_id AND i.expression_id IS NOT NULL
    UNION SELECT fi.expression_id FROM pg_temp.m307v2_family fi WHERE fi.job_id = p_job_id) x
  WHERE NOT EXISTS (SELECT 1 FROM pg_temp.d10_entity_frequency_v1 f WHERE f.expression_id = x.expression_id)
  ON CONFLICT (expression_id) WHERE expression_id IS NOT NULL DO UPDATE SET job_id = excluded.job_id,
    status = CASE WHEN pg_temp.d10_frequency_queue_v1.status = 'failed' THEN 'pending' ELSE pg_temp.d10_frequency_queue_v1.status END,
    attempts = CASE WHEN pg_temp.d10_frequency_queue_v1.status = 'failed' THEN 0 ELSE pg_temp.d10_frequency_queue_v1.attempts END;
  GET DIAGNOSTICS v_m = ROW_COUNT;
  RETURN v_n + v_m;
END
$function$;

do $test$
declare j uuid:=gen_random_uuid(); k uuid:=gen_random_uuid(); w uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); fam uuid:=gen_random_uuid();
begin
insert into pg_temp.lexeme_processing_jobs values(j,now()-interval '1 minute','text','{"isolated_mode":true}','completed');
insert into pg_temp.lexemes values(w,true);
insert into pg_temp.lexeme_processing_items values(j,w,null,'token','semantic_audit'),(j,null,null,'expression','admission_gate'),(j,w,e,'expression','semantic_audit');
insert into pg_temp.d10_entity_frequency_v1 values(w,null),(null,e);
insert into pg_temp.m307v2_family values(j,fam);
insert into pg_temp.d10_frequency_queue_v1(lexeme_id,job_id,status,attempts,enqueued_at) values(w,k,'leased',2,now()-interval '1 hour');
if pg_temp.m307v2_enqueue(j)<>2 then raise exception 'refresh + family';end if;
if not exists(select from pg_temp.d10_frequency_queue_v1 where expression_id=fam and job_id=j) then raise exception 'family missing'; end if;
if not exists(select from pg_temp.d10_frequency_queue_v1 where expression_id=e and job_id=j) then raise exception 'expression missing'; end if;
if pg_temp.m307v2_enqueue(j)<>0 then raise exception 'repeat';end if;
if not exists(select from pg_temp.d10_frequency_queue_v1 where lexeme_id=w and job_id=k and attempts=2 and status='leased') then raise exception 'lease';end if;
update pg_temp.d10_frequency_queue_v1 set status='done' where lexeme_id=w;
if pg_temp.m307v2_enqueue(j)<>1 then raise exception 'word';end if;
update pg_temp.lexeme_processing_jobs set summary = '{}'::jsonb where id=j;
if pg_temp.m307v2_enqueue(j)<>1 then raise exception 'ordinary path changed'; end if;
end $test$;

create temp table pg_temp.expression_catalog(id uuid,normalized_key text);
alter table pg_temp.lexemes add column lemma text, add column pos text, add column dictionary_status text;
create temp table pg_temp.lexeme360_expression_roots_v1(expression_id uuid,root_lexeme_id uuid,source_kind text);
create temp table pg_temp.lexeme_form_display_v2(lexeme_id uuid,dictionary_code text,pos text,article_id bigint,form_key text,primary_values text[],alternative_values text[]);
create function pg_temp.components(p_expression_ids uuid[])
returns table(expression_id uuid,root_lexeme_id uuid,lemma text,pos text,article_id bigint,form_key text,primary_values text[],alternative_values text[])
language plpgsql stable as $fn$
BEGIN
  IF p_expression_ids IS NULL OR cardinality(p_expression_ids) > 200 THEN
    RAISE EXCEPTION 'INVALID_EXPRESSION_COMPONENT_FORMS_REQUEST';
  END IF;
  RETURN QUERY
  SELECT r.expression_id, r.root_lexeme_id, l.lemma, f.pos, f.article_id, f.form_key, f.primary_values, f.alternative_values
  FROM pg_temp.lexeme360_expression_roots_v1 r
  JOIN pg_temp.lexemes l ON l.id = r.root_lexeme_id AND coalesce(l.dictionary_status, 'active') = 'active'
  JOIN pg_temp.lexeme_form_display_v2 f ON f.lexeme_id = r.root_lexeme_id AND f.dictionary_code = 'bm'
  WHERE r.expression_id = ANY (p_expression_ids)
    AND r.source_kind IN ('naob_parent_article', 'ordbokene_parent_article')
  UNION ALL
  -- M307: a component is not a 360 parent. NULL explicitly denotes the fallback.
  SELECT e.id, NULL::uuid, h.lemma, v.pos, v.article_id, v.form_key, v.primary_values, v.alternative_values
  FROM pg_temp.expression_catalog e
  CROSS JOIN LATERAL (
    SELECT candidates.*, count(*) OVER () AS identities FROM (
      SELECT DISTINCT a.id, a.lemma, b.article_id
      FROM pg_temp.lexemes a
      JOIN pg_temp.lexeme_form_display_v2 b ON b.lexeme_id = a.id
        AND b.dictionary_code = 'bm' AND b.pos = 'verb' AND b.article_id IS NOT NULL
      WHERE a.lemma = split_part(regexp_replace(e.normalized_key, '^å +', ''), ' ', 1)
        AND a.pos = 'verb' AND coalesce(a.dictionary_status,'active') = 'active'
    ) candidates
  ) h
  JOIN pg_temp.lexeme_form_display_v2 v ON v.lexeme_id = h.id AND v.article_id = h.article_id
    AND v.dictionary_code = 'bm' AND v.pos = 'verb'
  WHERE e.id = ANY(p_expression_ids) AND h.identities = 1
    AND EXISTS (SELECT FROM pg_temp.lexeme_form_display_v2 inf
      WHERE inf.lexeme_id=h.id AND inf.article_id=h.article_id AND inf.pos='verb'
        AND inf.dictionary_code='bm' AND inf.form_key='infinitive'
        AND h.lemma=ANY(inf.primary_values || inf.alternative_values))
    AND NOT EXISTS (
      SELECT FROM pg_temp.lexeme360_expression_roots_v1 rr
      JOIN pg_temp.lexemes ll ON ll.id=rr.root_lexeme_id
      WHERE rr.expression_id=e.id AND rr.source_kind IN ('naob_parent_article','ordbokene_parent_article')
        AND coalesce(ll.dictionary_status,'active')='active'
        AND (ll.pos='verb' OR ll.lemma=ANY(string_to_array(e.normalized_key,' '))))
  ORDER BY 1,2,6;
END $fn$;
do $test$
declare e uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
begin
insert into pg_temp.expression_catalog values(e,'ha godt av');
insert into pg_temp.lexemes values(a,true,'ha','verb','active'),(b,true,'ha','verb','active');
insert into pg_temp.lexeme_form_display_v2 values
(a,'bm','verb',1,'infinitive','{ha}',null),(a,'bm','verb',1,'past_participle','{hatt}',null),
(b,'nn','verb',2,'infinitive','{ha}',null);
if (select count(*) from pg_temp.components(array[e]))<>2 then raise exception 'unique BM'; end if;
update pg_temp.lexeme_form_display_v2 set dictionary_code='bm' where lexeme_id=b;
if exists(select from pg_temp.components(array[e])) then raise exception 'ambiguous'; end if;
update pg_temp.lexemes set dictionary_status='inactive' where id=b;
insert into pg_temp.lexeme360_expression_roots_v1 values(e,a,'naob_parent_article');
if (select count(*) from pg_temp.components(array[e]))<>2 or exists(select from pg_temp.components(array[e]) where root_lexeme_id is distinct from a)
then raise exception 'root changed'; end if;
delete from pg_temp.lexeme360_expression_roots_v1;
delete from pg_temp.lexeme_form_display_v2 where form_key='infinitive';
if exists(select from pg_temp.components(array[e])) then raise exception 'missing infinitive'; end if;
end $test$;
select 'PASS M307 isolated' as result;
rollback;
