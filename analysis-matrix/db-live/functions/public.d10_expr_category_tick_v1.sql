-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_expr_category_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE v_pending integer := public.d10_expr_category_pending_v1();
BEGIN
  IF v_pending = 0 THEN RETURN jsonb_build_object('ok', true, 'pending', 0); END IF;
  RETURN jsonb_build_object('ok', true, 'pending', v_pending,
    'called', public.d10_synonym_bm_call_edge_v1('expression-category-worker', jsonb_build_object('reason', 'cron')));
END $function$
