-- C-1205-02: selected card data, using the same selectors as the application.
-- Change only job_id in params to inspect another run.
BEGIN;
SET LOCAL statement_timeout='8s';
WITH params AS (
 SELECT 'b6288072-3425-45b0-933c-dae012fe360b'::uuid job_id
), inputs AS MATERIALIZED (
 SELECT i.id item_id,i.normalized_lemma input,i.expression_id,
   coalesce(e.lexeme_id,i.lexeme_id) linked_card
 FROM public.lexeme_processing_items i
 JOIN params p ON p.job_id=i.job_id
 LEFT JOIN public.expression_catalog e ON e.id=i.expression_id
), resolved AS MATERIALIZED (
 SELECT i.*,public.d10_server_canonical_card_id_v1(i.linked_card) card_id FROM inputs i
), cards AS MATERIALIZED (
 SELECT DISTINCT l.id,l.lemma,l.pos,l.is_learning_lexeme
 FROM resolved r JOIN public.lexemes l ON l.id=r.card_id
 WHERE coalesce(l.dictionary_status,'active')='active'
), ids AS (
 SELECT coalesce(array_agg(id),'{}'::uuid[]) list FROM cards
), translations AS MATERIALIZED (
 SELECT t.* FROM ids CROSS JOIN LATERAL public.get_canonical_lexeme_translations_v1(ids.list) t
), examples AS MATERIALIZED (
 SELECT x.* FROM ids CROSS JOIN LATERAL public.get_canonical_lexeme_examples_v1(ids.list) x
), basis AS MATERIALIZED (
 SELECT b.* FROM ids CROSS JOIN LATERAL public.d10_card_translation_basis_v1(ids.list) b
)
SELECT 'card' part,jsonb_build_object(
 'id',c.id,'lemma',c.lemma,'pos',c.pos,'learning',c.is_learning_lexeme,
 'uk',(SELECT t.translation FROM translations t WHERE t.lexeme_id=c.id AND t.language_code='uk'),
 'en',(SELECT t.translation FROM translations t WHERE t.lexeme_id=c.id AND t.language_code='en'),
 'basis',coalesce((SELECT jsonb_agg(to_jsonb(b)-'lexeme_id') FROM basis b WHERE b.lexeme_id=c.id),'[]'::jsonb),
 'example',(SELECT jsonb_build_object('id',x.id,'nb',x.example_text,'uk',x.translation_uk,'source',x.source,
    'review',x.enrichment_evidence#>>'{review,status}',
    'highlight_status',x.enrichment_evidence#>>'{review,highlight_review,status}')
   FROM examples x WHERE x.lexeme_id=c.id LIMIT 1),
 'input_aliases',(SELECT jsonb_agg(DISTINCT r.input) FROM resolved r WHERE r.card_id=c.id)
) detail FROM cards c
UNION ALL
SELECT 'unpublished_or_unconfirmed',jsonb_build_object(
 'item_id',r.item_id,'input',r.input,'expression_id',r.expression_id,'linked_card',r.linked_card)
FROM resolved r WHERE NOT EXISTS(SELECT 1 FROM cards c WHERE c.id=r.card_id);
ROLLBACK;
