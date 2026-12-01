SET lock_timeout='5s'; SET statement_timeout='20s';
DO $fix$ DECLARE d text; a text := 'FROM (SELECT lexeme_id,jsonb_agg(DISTINCT reason) fields FROM missing GROUP BY lexeme_id) m'; BEGIN
 d:=replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure),chr(13),'');
 IF position(a in d)=0 THEN RAISE EXCEPTION 'C120103_FOLD_ANCHOR_MISSING'; END IF;
 EXECUTE replace(d,a,'FROM (SELECT q.lexeme_id,jsonb_agg(DISTINCT q.reason) fields FROM missing q GROUP BY q.lexeme_id) m');
END $fix$;