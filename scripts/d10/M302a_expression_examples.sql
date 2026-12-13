-- Standalone PostgreSQL 17. Only temporary objects, no application tables. Always roll back.
BEGIN;
SET LOCAL statement_timeout='2500ms';
create temp table m302_import(lexeme_id uuid,expression_id int, language_code text,source text,example_text text,translation_uk text,enrichment_evidence jsonb,unique nulls not distinct(lexeme_id,expression_id,language_code,source,example_text)) on commit drop;
insert into pg_temp.m302_import values(null,1,'nb','ordbokene','x','тест','{"review":"accepted"}'),(null,2,'nb','ordbokene','x','тест','{"review":"accepted"}');
insert into pg_temp.m302_import values(null,1,'nb','ordbokene','x',null,'{"article_id":1}') on conflict(lexeme_id,expression_id,language_code,source,example_text) do update set translation_uk=excluded.translation_uk,enrichment_evidence=excluded.enrichment_evidence;
insert into pg_temp.m302_import values(null,2,'nb','ordbokene','x',null,'{"article_id":1}') on conflict(lexeme_id,expression_id,language_code,source,example_text) do nothing;

DO $$
BEGIN
 IF NOT EXISTS (SELECT FROM pg_temp.m302_import WHERE expression_id=1 AND translation_uk IS NULL AND NOT(enrichment_evidence ? 'review'))
 OR NOT EXISTS (SELECT FROM pg_temp.m302_import WHERE expression_id=2 AND translation_uk='тест' AND enrichment_evidence->>'review'='accepted') THEN
 RAISE EXCEPTION 'M302A import'; END IF;
END $$;
CREATE TEMP TABLE lexemes(id uuid);
CREATE TEMP TABLE expression_catalog(id uuid,lexeme_id uuid);
CREATE TEMP TABLE entity_examples(id uuid,lexeme_id uuid,expression_id uuid,language_code text,example_text text,translation_uk text,source text,enrichment_evidence jsonb,updated_at timestamptz,source_entry_id text);
CREATE TEMP TABLE basis(lexeme_id uuid,language_code text,value text,source text,entry_id text,sense_ref text);
CREATE FUNCTION pg_temp.d10_card_translation_basis_v1(uuid[]) RETURNS SETOF pg_temp.basis LANGUAGE sql AS 'SELECT * FROM pg_temp.basis';
CREATE OR REPLACE FUNCTION pg_temp.d10_card_example_candidates_v1(p_lexeme_ids uuid[])
 RETURNS TABLE(lexeme_id uuid, id uuid, expression_id uuid, language_code text, example_text text, translation_uk text, source text, enrichment_evidence jsonb, updated_at timestamp with time zone, translated boolean, sense_class text, display_priority integer, basis_value text, basis_sense_ref text)
 LANGUAGE sql
 STABLE SECURITY INVOKER
 SET search_path TO ''
AS $function$
  WITH basis_all AS MATERIALIZED (SELECT * FROM pg_temp.d10_card_translation_basis_v1(p_lexeme_ids))
  SELECT scoped.id::uuid, c.id::uuid, c.expression_id::uuid, c.language_code::text, c.example_text::text, c.translation_uk::text,
    c.source::text, c.enrichment_evidence::jsonb, c.updated_at, c.translated, c.sense_class,
    CASE WHEN c.sense_class = 'own' AND c.translated THEN 0
         WHEN c.sense_class = 'checked' AND c.translated THEN 1
         WHEN c.sense_class = 'own' THEN 2
         -- C-1127 v6: a dictionary sentence of unknown sense WITHOUT a Ukrainian sentence is shown last (it claims no
         -- translation; 790: 994 cards - mostly expressions with the examples of their own Ordbokene article - had
         -- lost their only example with v4). A translated pair of unknown sense and an AI example stay hidden until checked.
         WHEN c.sense_class = 'unknown' AND NOT c.translated AND c.source <> 'ai_fallback'
              -- M302a: unbound legacy rows keep v6. Never use the unknown
              -- fallback for a new multi-section or unassigned quote.
              AND (c.binding IS NULL OR
                   (c.binding->>'group_count' = '1' AND c.binding->'refs' <> '[]'::jsonb AND basis.sense_ref IS NULL))
           THEN 3 END,
    basis.value, basis.sense_ref
  FROM (SELECT DISTINCT u.id FROM unnest(p_lexeme_ids) AS u(id)) requested
  JOIN pg_temp.lexemes scoped ON scoped.id = requested.id
  LEFT JOIN LATERAL (
    SELECT b.* FROM basis_all b WHERE b.lexeme_id = scoped.id
    ORDER BY CASE b.language_code WHEN 'uk' THEN 0 ELSE 1 END LIMIT 1
  ) basis ON true
  JOIN LATERAL (
    SELECT e.*, bnd.binding,
      coalesce(e.translation_uk ~ '[[:alpha:]]' AND e.translation_uk !~* '^[[:space:]]*(https?://|<)', false) AS translated,
      CASE
        -- a manually verified example is the card's own
        WHEN e.source = 'manual_verified' THEN 'own'
        -- a card without a shown translation: nothing to compare with (the example stands alone, as before)
        WHEN basis.value IS NULL THEN 'own'
        -- Evidence about the source sentence alone never approves a translation.
        WHEN bnd.binding IS NOT NULL AND basis.sense_ref IS NOT NULL
             AND split_part(basis.sense_ref, ':', 1) = 'ordbokene'
             AND split_part(basis.sense_ref, ':', 2) = e.enrichment_evidence->>'article_id'
             AND jsonb_typeof(bnd.binding->'refs') = 'array' AND bnd.binding->'refs' <> '[]'::jsonb
             AND NOT ((bnd.binding->'refs') ? basis.sense_ref) THEN 'other'
        -- the finest address first: a sense reference on both sides decides (also inside one Lexin entry)
        WHEN bnd.binding IS NULL AND basis.sense_ref IS NOT NULL AND r.ref IS NOT NULL
             AND (e.source <> 'ai_fallback' OR e.enrichment_evidence->'review'->>'status' = 'accepted')
          THEN CASE WHEN r.ref = basis.sense_ref THEN 'own' ELSE 'other' END
        -- a Lexin translation of the card and a Lexin example: the same entry
        WHEN basis.source = 'lexin' AND basis.entry_id IS NOT NULL AND e.source = 'lexin'
          THEN CASE WHEN e.source_entry_id::text = basis.entry_id THEN 'own' ELSE 'other' END
        -- an accepted AI example made for the card's shown translation
        WHEN e.source = 'ai_fallback' AND e.enrichment_evidence->'review'->>'status' = 'accepted'
             AND e.enrichment_evidence #>> ARRAY['review','approved_proposal','answer',
                   CASE basis.language_code WHEN 'uk' THEN 'translation_ua' ELSE 'translation_en' END,'0'] = basis.value THEN 'own'
        -- no address: the stored check of THIS pair against THIS card translation and sense
        WHEN e.enrichment_evidence->'card_sense_check'->>'card_translation' = basis.value
             AND coalesce(e.enrichment_evidence->'card_sense_check'->>'card_sense_ref', '') = coalesce(basis.sense_ref, '')
             AND btrim(e.enrichment_evidence->'card_sense_check'->>'example_nb') = btrim(e.example_text)
             AND btrim(coalesce(e.enrichment_evidence->'card_sense_check'->>'translation_uk', '')) = btrim(coalesce(e.translation_uk, ''))
          THEN CASE e.enrichment_evidence->'card_sense_check'->>'status' WHEN 'accepted' THEN 'checked'
                    WHEN 'refused' THEN 'refused' ELSE 'unknown' END
        WHEN bnd.binding IS NOT NULL AND basis.sense_ref IS NOT NULL
             AND jsonb_typeof(bnd.binding->'refs') = 'array'
             AND (bnd.binding->'refs') ? basis.sense_ref
             AND nullif(btrim(e.translation_uk),'') IS NULL THEN 'own'
        ELSE 'unknown'
      END AS sense_class
    FROM (
      -- the card's own examples and those of its catalog entries, as two indexed branches (C-1127 speed)
      SELECT e1.* FROM pg_temp.entity_examples e1 WHERE e1.lexeme_id = scoped.id AND e1.expression_id IS NULL
      UNION ALL
      SELECT e2.* FROM pg_temp.expression_catalog x JOIN pg_temp.entity_examples e2 ON e2.expression_id = x.id
      WHERE x.lexeme_id = scoped.id AND e2.lexeme_id IS NULL
    ) e
    CROSS JOIN LATERAL (SELECT CASE WHEN e.source = 'ordbokene' AND e.expression_id IS NOT NULL
      AND e.enrichment_evidence #>> '{ordbokene_binding,version}' = '1'
      THEN e.enrichment_evidence->'ordbokene_binding' END AS binding) bnd
    CROSS JOIN LATERAL (SELECT coalesce(e.enrichment_evidence->>'sense_ref',
      e.enrichment_evidence #>> '{review,approved_proposal,answer,sense_refs,0}') AS ref) r
    WHERE NOT (coalesce(e.enrichment_evidence, '{}'::jsonb) ? 'old_example_rejection') AND e.language_code = 'nb' AND e.example_text ~ '[[:alpha:]]'
      AND e.example_text !~* '^[[:space:]]*(https?://|<)'
  ) c ON true
$function$
;
DO $test$
DECLARE
 k uuid:=gen_random_uuid(); e uuid:=gen_random_uuid();
 a text:='ordbokene:42:aaa'; b text:='ordbokene:42:bbb';
 ev jsonb:='{"article_id":42,"ordbokene_binding":{"version":1,"group_count":2,"refs":["ordbokene:42:aaa","ordbokene:42:old"]}}';
 rec record; actual record;
BEGIN
 INSERT INTO pg_temp.lexemes VALUES(k);
 INSERT INTO pg_temp.expression_catalog VALUES(e,k);
 INSERT INTO pg_temp.basis VALUES(k,'uk','переклад','ai_fallback',null,a);
 FOR rec IN SELECT * FROM (VALUES
 ('same',a,ev,null::text,'ordbokene','own',2),
 ('legacy alias','ordbokene:42:old',ev,null,'ordbokene','own',2),
 ('wrong',b,ev,null,'ordbokene','other',null),
 ('unbound',null,ev,null,'ordbokene','unknown',null),
 ('different source','naob:1:aa',ev,null,'ordbokene','unknown',null),
 ('legacy',a,'{}'::jsonb,null,'ordbokene','unknown',3),
 ('lexin',a,'{}'::jsonb,null,'lexin','unknown',3),
 ('manual',a,'{}'::jsonb,'приклад','manual_verified','own',0),
 ('unknown_owner',a,jsonb_set(ev,'{ordbokene_binding,refs}','[]'),null,'ordbokene','unknown',null),
 ('unreviewed',a,ev,'приклад','ordbokene','unknown',null),
 ('checked',a,ev||'{"card_sense_check":{"status":"accepted","card_translation":"переклад","card_sense_ref":"ordbokene:42:aaa","example_nb":"tekst","translation_uk":"приклад"}}','приклад','ordbokene','checked',1),
 ('refused',a,ev||'{"card_sense_check":{"status":"refused","card_translation":"переклад","card_sense_ref":"ordbokene:42:aaa","example_nb":"tekst","translation_uk":""}}',null,'ordbokene','refused',null),
 ('single',null,jsonb_set(ev,'{ordbokene_binding,group_count}','1'),null,'ordbokene','unknown',3)
 ) AS v(label,ref,proof,tr,src,cls,priority) LOOP
 DELETE FROM pg_temp.entity_examples;
 UPDATE pg_temp.basis SET sense_ref=rec.ref;
 INSERT INTO pg_temp.entity_examples VALUES(gen_random_uuid(),null,e,'nb','tekst',rec.tr,rec.src,rec.proof,now());
 SELECT * INTO STRICT actual FROM pg_temp.d10_card_example_candidates_v1(array[k]);
 IF actual.sense_class IS DISTINCT FROM rec.cls OR actual.display_priority IS DISTINCT FROM rec.priority THEN
   RAISE EXCEPTION 'M302a %: % %',rec.label,actual.sense_class,actual.display_priority;
 END IF;
 END LOOP;
END $test$;
SELECT 'PASS M302a: 13 display cases and two conflict modes' AS result;
ROLLBACK;
