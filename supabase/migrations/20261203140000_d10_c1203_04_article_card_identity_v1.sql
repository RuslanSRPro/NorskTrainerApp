-- 20261203140000_d10_c1203_04_article_card_identity_v1.sql  (C-1203-04, decided 03.12.2026)
-- Rule (user, 03.12): a leading en/ei/et does not make an expression another one; of two cards that differ only by it, the
-- card WITH the article stays and the one without is hidden as a confirmed duplicate (it keeps everything, can be restored).
-- Only that direction is accepted; the base must have at least two words; the kept card must have its own catalog row.
-- Anchored patches of the LIVE texts (both or none; checked on the glad laks pair inside the same block):
--   private.d10_card_identity_proof_v1     R1: new proof 'leading_article' before 'expression_identity_differs'
--   public.d10_hide_confirmed_duplicate_v1 the same pair passes its own whole-unit key check
-- Nothing is hidden here: the merge is the separate script 936. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS private.d10_c120304_backup_v1(key text PRIMARY KEY, payload text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now());
REVOKE ALL ON TABLE private.d10_c120304_backup_v1 FROM PUBLIC;

CREATE OR REPLACE FUNCTION pg_temp.c120304_patch(p_fn regprocedure, p_anchor text, p_new text)
RETURNS text LANGUAGE plpgsql AS $p$
DECLARE d text; n integer;
BEGIN
  d := replace(pg_get_functiondef(p_fn), chr(13), '');
  IF position('C-1203-04' in d) > 0 THEN RETURN p_fn::text || ': already patched'; END IF;
  INSERT INTO private.d10_c120304_backup_v1(key, payload) VALUES ('fn:' || p_fn::text, d) ON CONFLICT (key) DO NOTHING;
  n := (length(d) - length(replace(d, p_anchor, ''))) / length(p_anchor);
  IF n <> 1 THEN RAISE EXCEPTION 'C120304_ANCHOR in %: found %, expected 1', p_fn::text, n; END IF;
  EXECUTE replace(d, p_anchor, p_new);
  RETURN p_fn::text || ': patched';
END $p$;

DO $do$
DECLARE r jsonb;
BEGIN
  PERFORM pg_temp.c120304_patch('private.d10_card_identity_proof_v1(uuid,uuid)'::regprocedure,
    $a$      RETURN jsonb_build_object('ok', false, 'reason', 'expression_identity_differs');$a$,
    $b$      -- R1a (C-1203-04): the same expression with / without a leading en|ei|et; the hidden one is the form WITHOUT
      -- the article, the main one has it and its own catalog row; the base has at least two words ("en gang"/"gang" never)
      IF km ~ '^(en|ei|et) ' AND regexp_replace(km, '^(en|ei|et) ', '') = ka AND ka LIKE '% %'
         AND EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = m.id) THEN
        RETURN jsonb_build_object('ok', true, 'rule', 'R1', 'proof', 'leading_article');
      END IF;
      RETURN jsonb_build_object('ok', false, 'reason', 'expression_identity_differs');$b$);
  PERFORM pg_temp.c120304_patch('public.d10_hide_confirmed_duplicate_v1(uuid,uuid)'::regprocedure,
    $a$ IF key_a<>key_c THEN RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','whole_unit_identity_mismatch');END IF;$a$,
    $b$ -- C-1203-04: hiding the form without a leading en|ei|et in favour of the form with it (base >= 2 words)
 IF a.pos='expression' AND key_a<>key_c AND key_c ~ '^(en|ei|et) ' AND regexp_replace(key_c,'^(en|ei|et) ','')=key_a
    AND key_a LIKE '% %' THEN key_a:=key_c; END IF;
 IF key_a<>key_c THEN RETURN jsonb_build_object('ok',false,'action','needs_manual_review','reason','whole_unit_identity_mismatch');END IF;$b$);
  -- probe on live data (fails the whole block, so neither patch stays)
  r := private.d10_card_identity_proof_v1('3ed0b9b7-16d4-4edb-aaf8-3383a47a3bb2', '6c1c0b3c-542a-47dd-862f-493f13780927');
  IF r->>'proof' IS DISTINCT FROM 'leading_article' THEN RAISE EXCEPTION 'C120304_PROBE_FAILED glad laks -> en glad laks: %', r; END IF;
  r := private.d10_card_identity_proof_v1('6c1c0b3c-542a-47dd-862f-493f13780927', '3ed0b9b7-16d4-4edb-aaf8-3383a47a3bb2');
  IF coalesce((r->>'ok')::boolean, false) THEN RAISE EXCEPTION 'C120304_PROBE_FAILED reverse direction accepted: %', r; END IF;
END $do$;

-- Preview (read-only): every pair, which card stays, what the proof says now, translations of both
WITH c AS (
  SELECT l.id, l.lemma, private.d10_expression_identity_loose_v1(l.lemma) AS k
  FROM public.lexemes l WHERE l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') <> 'excluded'
), pairs AS (
  SELECT m.id AS keep_id, m.lemma AS keep, a.id AS hide_id, a.lemma AS hide
  FROM c m JOIN c a ON a.k = regexp_replace(m.k, '^(en|ei|et) ', '') WHERE m.k ~ '^(en|ei|et) .+ .+' AND a.id <> m.id
), tr AS (
  SELECT p.*, (SELECT string_agg(t.language_code || ': ' || t.translation || ' [' || t.source || ']', '; ' ORDER BY t.language_code)
                 FROM public.entity_translations t WHERE t.lexeme_id = p.keep_id
                    OR t.expression_id IN (SELECT e.id FROM public.expression_catalog e WHERE e.lexeme_id = p.keep_id)) AS keep_tr,
              (SELECT string_agg(t.language_code || ': ' || t.translation || ' [' || t.source || ']', '; ' ORDER BY t.language_code)
                 FROM public.entity_translations t WHERE t.lexeme_id = p.hide_id
                    OR t.expression_id IN (SELECT e.id FROM public.expression_catalog e WHERE e.lexeme_id = p.hide_id)) AS hide_tr
  FROM pairs p
)
SELECT keep, hide, private.d10_card_identity_proof_v1(hide_id, keep_id)::text AS proof, keep_tr, hide_tr
FROM tr ORDER BY keep;
