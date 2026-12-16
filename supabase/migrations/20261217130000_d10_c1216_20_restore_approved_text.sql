-- C-1216-20: two AI translations were cut by the canonicalization at a comma inside ONE phrase. The approved text is shown again.
-- Data only, two rows, no AI calls. The previous value stays in canonicalization_metadata.previous (rollback script reads it).
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $restore$
DECLARE v_n integer;
BEGIN
  UPDATE public.entity_translations t
  SET canonical_translation = t.translation,
      canonicalization_metadata = jsonb_build_object('method', 'approved_text_restored', 'version', 'C-1216-20', 'selected', t.translation,
        'previous', jsonb_build_object('canonical_translation', t.canonical_translation, 'metadata', t.canonicalization_metadata))
  FROM (VALUES ('d9a02286-bc5f-48a7-b2d7-b4d64a1a8520'::uuid, 'місце, звідки видно', 'звідки видно', '59123'),
               ('ee5b6413-ec2c-49b0-a177-f18f72fe7632'::uuid, 'ім''я, дане при хрещенні', 'ім''я', '11554')) AS w(id, full_text, cut_text, article_id)
  WHERE t.id = w.id AND t.source = 'ai_fallback' AND t.language_code = 'uk' AND t.translation = w.full_text AND t.canonical_translation = w.cut_text
    -- the proof of the approval of exactly this text on exactly this article
    AND t.enrichment_evidence ->> 'status' = 'ai_reviewed' AND t.enrichment_evidence #>> '{review,status}' = 'accepted'
    AND t.enrichment_evidence #>> '{review,approved_proposal,answer,translation_ua,0}' = w.full_text
    AND t.enrichment_evidence #>> '{content_binding,value}' = w.full_text
    AND t.enrichment_evidence #>> '{content_binding,article_id}' = w.article_id;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n <> 2 THEN RAISE EXCEPTION 'C1216_20_ROWS_DIFFER: % of 2, nothing changed', v_n; END IF;
END $restore$;
COMMIT;
