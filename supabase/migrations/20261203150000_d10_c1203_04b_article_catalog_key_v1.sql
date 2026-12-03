-- 20261203150000_d10_c1203_04b_article_catalog_key_v1.sql  (C-1203-04b, 03.12.2026)
-- 936 hid only glad laks; six pairs ("en gang i blant" ...) stopped with own_record_identity_not_proven (query 938): the
-- catalog row of the kept card has lemma "en gang i blant" but key "gang i blant" (upsert_expression_catalog drops the
-- article from the key), while d10_hide_confirmed_duplicate_v1 looks for a row of that card with key "en gang i blant".
-- Fix: when the kept card's key starts with en|ei|et, a row bound to THAT card with the key without the article counts too.
-- Anchored live patch (own marker), nothing is hidden here; then run 936 again. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

DO $do$
DECLARE d text; n integer;
  anchor text := $a$valid:=EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id=v AND e.normalized_key=key_c);$a$;
  repl text := $b$valid:=EXISTS(SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id=v AND (e.normalized_key=key_c
    -- C-1203-04b: the kept card's own row may store the key without the leading article
    OR (key_c ~ '^(en|ei|et) ' AND e.normalized_key=regexp_replace(key_c,'^(en|ei|et) ',''))));$b$;
BEGIN
  d := replace(pg_get_functiondef('public.d10_hide_confirmed_duplicate_v1(uuid,uuid)'::regprocedure), chr(13), '');
  IF position('C-1203-04b' in d) > 0 THEN RAISE NOTICE 'already patched'; RETURN; END IF;
  IF position('C-1203-04:' in d) = 0 THEN RAISE EXCEPTION 'C120304B_NEEDS_935_FIRST'; END IF;
  INSERT INTO private.d10_c120304_backup_v1(key, payload) VALUES ('fn:hide:before-04b', d) ON CONFLICT (key) DO NOTHING;
  n := (length(d) - length(replace(d, anchor, ''))) / length(anchor);
  IF n <> 1 THEN RAISE EXCEPTION 'C120304B_ANCHOR: found %, expected 1', n; END IF;
  EXECUTE replace(d, anchor, repl);
END $do$;

-- Check (read-only): patched, and the pairs left for 936
SELECT 'hide patched (expected true)' AS part,
       (position('C-1203-04b' in pg_get_functiondef('public.d10_hide_confirmed_duplicate_v1(uuid,uuid)'::regprocedure)) > 0)::text AS detail
UNION ALL
SELECT 'pairs left for 936 (expected 6)', count(*)::text FROM (
  SELECT 1 FROM public.lexemes m JOIN public.lexemes a
    ON private.d10_expression_identity_loose_v1(a.lemma) = regexp_replace(private.d10_expression_identity_loose_v1(m.lemma), '^(en|ei|et) ', '')
  WHERE m.pos = 'expression' AND a.pos = 'expression' AND a.id <> m.id
    AND coalesce(m.dictionary_status, 'active') <> 'excluded' AND coalesce(a.dictionary_status, 'active') <> 'excluded'
    AND private.d10_expression_identity_loose_v1(m.lemma) ~ '^(en|ei|et) .+ .+') s;
