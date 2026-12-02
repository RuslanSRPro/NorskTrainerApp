-- 20261202230000_d10_c1201_18_adjective_family_v1.sql  (C-1201-18, decided 02.12.2026)
-- Family 360 of an ADJECTIVE, as for verbs and nouns (C-1117-11 / C-1118-05): by source (Ordbøkene sub-articles of its
-- article + NAOB «uttrykk» of its NAOB article "adjektiv"), in stage 2 of the same analysis, no AI "core" answer.
-- An adjective is handled like a noun: every «uttrykk» of its own NAOB article; in a referenced article («se ...») only
-- expressions with a form of the adjective (its forms from lexeme_form_display_v2 + the lemma).
-- Anchored patches of the LIVE texts (each anchor must occur exactly as often as expected, else nothing changes);
-- every function text is backed up first. Verbs and nouns are unchanged. Safe to run again.
--   private.d10_family_member_ok_v1          root part of speech verb / noun -> + adjective
--   public.d10_family_dictionary_roots_page_v3   roots of the job: + adjective
--   public.d10_inject_verified_job_family_page_v1  (2 places) roots: + adjective
--   public.d10_naob_family_bind_v3           adjective root; forms filter and "every uttrykk" as for a noun; own rule name
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS private.d10_c120118_backup_v1(key text PRIMARY KEY, payload text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON TABLE private.d10_c120118_backup_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION pg_temp.c120118_patch(p_fn regprocedure, p_pairs text[][], p_counts integer[])
RETURNS text LANGUAGE plpgsql AS $p$
DECLARE d text; n integer; i integer;
BEGIN
  d := replace(pg_get_functiondef(p_fn), chr(13), '');
  IF position('C-1201-18' in d) > 0 THEN RETURN p_fn::text || ': already patched'; END IF;
  INSERT INTO private.d10_c120118_backup_v1(key, payload) VALUES ('fn:' || p_fn::text, d) ON CONFLICT (key) DO NOTHING;
  FOR i IN 1 .. array_length(p_pairs, 1) LOOP
    n := (length(d) - length(replace(d, p_pairs[i][1], ''))) / length(p_pairs[i][1]);
    IF n <> p_counts[i] THEN
      RAISE EXCEPTION 'C120118_ANCHOR % in %: found %, expected %', i, p_fn::text, n, p_counts[i];
    END IF;
    d := replace(d, p_pairs[i][1], p_pairs[i][2]);
  END LOOP;
  EXECUTE d;
  RETURN p_fn::text || ': patched';
END $p$;

CREATE TEMP TABLE IF NOT EXISTS c120118_out(step text);
TRUNCATE c120118_out;

-- one block: all four patches or none
DO $do$ BEGIN
INSERT INTO c120118_out SELECT pg_temp.c120118_patch('private.d10_family_member_ok_v1(text,uuid,uuid)'::regprocedure,
  ARRAY[ARRAY[$a$RETURN p_root_pos IN ('verb', 'noun');$a$,
              $b$RETURN p_root_pos IN ('verb', 'noun', 'adjective');  -- C-1201-18: adjective roots too$b$]], ARRAY[1]);
INSERT INTO c120118_out SELECT pg_temp.c120118_patch('public.d10_family_dictionary_roots_page_v3(uuid,integer)'::regprocedure,
  ARRAY[ARRAY[$a$l.pos IN ('verb', 'noun')$a$, $b$l.pos IN ('verb', 'noun', 'adjective') /* C-1201-18 */$b$]], ARRAY[1]);
INSERT INTO c120118_out SELECT pg_temp.c120118_patch('public.d10_inject_verified_job_family_page_v1(uuid,integer)'::regprocedure,
  ARRAY[ARRAY[$a$l.pos IN ('verb', 'noun')$a$, $b$l.pos IN ('verb', 'noun', 'adjective') /* C-1201-18 */$b$]], ARRAY[2]);
INSERT INTO c120118_out SELECT pg_temp.c120118_patch('public.d10_naob_family_bind_v3(uuid,text[])'::regprocedure,
  ARRAY[
    ARRAY[$a$WHERE l.id = p_root_lexeme_id AND l.pos IN ('verb', 'noun');$a$,
          $b$WHERE l.id = p_root_lexeme_id AND l.pos IN ('verb', 'noun', 'adjective');  -- C-1201-18: adjective roots too$b$],
    ARRAY[$a$v_rule := CASE WHEN v_pos = 'verb' THEN 'd10_naob_family_v1' ELSE 'd10_naob_family_noun_v1' END;$a$,
          $b$v_rule := CASE WHEN v_pos = 'verb' THEN 'd10_naob_family_v1' WHEN v_pos = 'adjective' THEN 'd10_naob_family_adjective_v1' ELSE 'd10_naob_family_noun_v1' END;$b$],
    ARRAY[$a$IF v_pos = 'noun' THEN$a$, $b$IF v_pos IN ('noun', 'adjective') THEN  -- C-1201-18: forms of the adjective too$b$],
    ARRAY[$a$WHERE (v_pos = 'noun' OR g.raw LIKE v_lemma || ' %')$a$,
          $b$WHERE (v_pos IN ('noun', 'adjective') OR g.raw LIKE v_lemma || ' %')$b$]],
  ARRAY[1, 1, 1, 1]);
END $do$;

-- Check (read-only)
SELECT step AS part, '' AS detail FROM c120118_out
UNION ALL
SELECT 'member check: adjective', private.d10_family_member_ok_v1('adjective', gen_random_uuid(), gen_random_uuid())::text
UNION ALL
SELECT 'member check: adverb (no family)', private.d10_family_member_ok_v1('adverb', gen_random_uuid(), gen_random_uuid())::text;
