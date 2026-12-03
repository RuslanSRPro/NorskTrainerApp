-- c1203_04_hide_article_twins_v1.sql (= Downloads 936; C-1203-04). Run AFTER 935.
-- Hides each card WITHOUT a leading en|ei|et in favour of the card WITH it, through the standard function
-- d10_hide_confirmed_duplicate_v1 (backup, merge link, learning state moved; restorable with d10_restore_identity_card_v1).
-- A pair whose proof is not ok is skipped and listed. Expected 7 pairs (query 934).
CREATE TEMP TABLE IF NOT EXISTS c120304_out(keep text, hide text, result jsonb);
TRUNCATE c120304_out;
DO $do$
DECLARE p record; n integer := 0;
BEGIN
  FOR p IN
    WITH c AS (
      SELECT l.id, l.lemma, private.d10_expression_identity_loose_v1(l.lemma) AS k
      FROM public.lexemes l WHERE l.pos = 'expression' AND coalesce(l.dictionary_status, 'active') <> 'excluded'
    )
    SELECT m.id AS keep_id, m.lemma AS keep, a.id AS hide_id, a.lemma AS hide
    FROM c m JOIN c a ON a.k = regexp_replace(m.k, '^(en|ei|et) ', '') WHERE m.k ~ '^(en|ei|et) .+ .+' AND a.id <> m.id
    ORDER BY m.lemma
  LOOP
    n := n + 1;
    IF coalesce((private.d10_card_identity_proof_v1(p.hide_id, p.keep_id)->>'ok')::boolean, false) THEN
      INSERT INTO c120304_out VALUES (p.keep, p.hide, public.d10_hide_confirmed_duplicate_v1(p.hide_id, p.keep_id));
    ELSE
      INSERT INTO c120304_out VALUES (p.keep, p.hide, jsonb_build_object('skipped', private.d10_card_identity_proof_v1(p.hide_id, p.keep_id)));
    END IF;
  END LOOP;
  IF n > 20 THEN RAISE EXCEPTION 'C120304_UNEXPECTED_PAIR_COUNT %', n; END IF;
END $do$;
SELECT * FROM c120304_out ORDER BY keep;
