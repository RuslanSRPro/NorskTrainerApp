SET lock_timeout='5s'; SET statement_timeout='30s';
DO $patch$ DECLARE d text; BEGIN
 d:=replace(pg_get_functiondef('public.get_job_problem_items_v1(uuid)'::regprocedure),chr(13),'');
 IF position('C-1201-02 v3' in d)>0 THEN RETURN; END IF;
 IF md5(d)<>'c68ea3c4ecc5ed5d00a228ab7b05cdb9' THEN RAISE EXCEPTION 'C1201_REPORT_CHANGED_BEFORE_DEDUP'; END IF;
 IF position($old$      INSERT INTO d10_jp_missing_examples
      SELECT x.lexeme_id,x.id,x.example_text,x.source,x.sense_class
      FROM private.d10_card_example_candidates_v1(v_page) x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated;$old$ in d)=0 THEN RAISE EXCEPTION 'C1201_REPORT_DEDUP_ANCHOR_MISSING'; END IF;
 EXECUTE replace(d,$old$      INSERT INTO d10_jp_missing_examples
      SELECT x.lexeme_id,x.id,x.example_text,x.source,x.sense_class
      FROM private.d10_card_example_candidates_v1(v_page) x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated;$old$,$new$      -- C-1201-02 v3: one sentence is one missing example, independently of source duplicates.
      WITH candidates AS MATERIALIZED (
        SELECT x.*,lower(regexp_replace(btrim(x.example_text),'\s+',' ','g')) normalized_text
        FROM private.d10_card_example_candidates_v1(v_page) x
      )
      INSERT INTO d10_jp_missing_examples
      SELECT DISTINCT ON (x.lexeme_id,x.normalized_text)
        x.lexeme_id,x.id,x.example_text,x.source,x.sense_class
      FROM candidates x
      WHERE x.display_priority IS NOT NULL AND NOT x.translated
        AND NOT EXISTS(SELECT 1 FROM candidates accepted WHERE accepted.lexeme_id=x.lexeme_id
          AND accepted.translated AND accepted.display_priority IN (0,1)
          AND accepted.normalized_text=x.normalized_text)
      ORDER BY x.lexeme_id,x.normalized_text,
        CASE x.source WHEN 'lexin' THEN 0 WHEN 'ordbokene' THEN 1 ELSE 2 END,x.id;$new$);
END $patch$;