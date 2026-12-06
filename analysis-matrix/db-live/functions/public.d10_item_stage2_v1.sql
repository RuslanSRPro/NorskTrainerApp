-- live definition (pg_get_functiondef), overloads: 1

-- args: p_item_id uuid
CREATE OR REPLACE FUNCTION public.d10_item_stage2_v1(p_item_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  -- C-1114-05: an item added in stage 2 (synonym target or family 360 expression)
  SELECT EXISTS (SELECT 1 FROM private.d10_job_stage2_items_v1 s WHERE s.item_id = p_item_id)
      OR EXISTS (SELECT 1 FROM public.lexeme_processing_items i
                 JOIN private.d10_job_family_injections_v1 fi
                   ON fi.job_id = i.job_id AND fi.expression_id = i.expression_id
                 WHERE i.id = p_item_id);
$function$
