-- 20261114200000_d10_chain_labels_v2  (C-1114-14, decided 14.11.2026; after 20261114190000)
-- Shorter names of the AI chains (decided 14.11): the count is added by get_job_chain_progress
-- ("Переклади слів · ШІ переклав: 6"). The example chain gets the same count (job-enrichment-batch-worker records
-- ai_written / ai_not_needed from lexin-example-translation-worker.written_lexeme_ids).
UPDATE public.pipeline_enrichment_chains c SET display_label = v.label
FROM (VALUES
  ('authoritative_ai_fallback', 'Переклади слів'),
  ('expression_ai_fallback', 'Переклади виразів'),
  ('lexin_example_translation', 'Переклади прикладів')
) AS v(key, label)
WHERE c.chain_key = v.key;
