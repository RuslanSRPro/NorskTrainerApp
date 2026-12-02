-- C-1202-01 v2: retain proof after catalog rebinding; repeated publication uses the same card.
SET lock_timeout='5s'; SET statement_timeout='15s';
DO $p$ DECLARE d text; a text:=$a$AND (public.d10_expression_lemma_identity_v1(l.lemma)=public.d10_expression_lemma_identity_v1(r.lemma)
        OR (v_existing IS DISTINCT FROM v_card
          AND EXISTS (SELECT 1 FROM private.d10_lexeme_merge_links_v1 ml
            WHERE ml.hidden_lexeme_id=v_existing AND ml.visible_lexeme_id=v_card
              AND ml.state='hidden' AND ml.reason='confirmed_unit_duplicate')
          AND coalesce((private.d10_card_identity_proof_v1(v_existing,v_card)->>'ok')::boolean,false)))) THEN$a$; BEGIN
d:=replace(pg_get_functiondef('public.d10_publish_job_expression_cards_v1(uuid,uuid[])'::regprocedure),chr(13),'');
IF position('C-1202-01-v2' in d)>0 THEN RETURN; END IF;
IF (length(d)-length(replace(d,a,'')))/length(a)<>1 THEN RAISE EXCEPTION 'C1202_V2_ANCHOR_CHANGED'; END IF;
INSERT INTO private.d10_c1201_card_report_backup_v1(key,payload) VALUES('C-1202-01:v1:publisher',jsonb_build_object('definition',d)) ON CONFLICT DO NOTHING;
d:=replace(d,a,$n$AND (public.d10_expression_lemma_identity_v1(l.lemma)=public.d10_expression_lemma_identity_v1(r.lemma)
        OR EXISTS (SELECT 1 FROM private.d10_lexeme_merge_links_v1 ml
          JOIN public.lexemes alias ON alias.id=ml.hidden_lexeme_id
          WHERE ml.visible_lexeme_id=v_card AND ml.state='hidden'
            AND ml.reason='confirmed_unit_duplicate'
            AND public.d10_expression_lemma_identity_v1(alias.lemma)=public.d10_expression_lemma_identity_v1(r.lemma)
            AND coalesce((private.d10_card_identity_proof_v1(alias.id,v_card)->>'ok')::boolean,false)))) THEN$n$);
d:=replace(d,'-- C-1202-01:', '-- C-1202-01-v2:');
EXECUTE d; END $p$;
