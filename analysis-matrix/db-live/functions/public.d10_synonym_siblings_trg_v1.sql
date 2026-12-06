-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_siblings_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_gloss uuid; v_anchor text;
BEGIN
  IF public.d10_synonym_publication_on_v1() THEN
    SELECT coalesce(c.gloss_id, c.bm_gloss_id), c.source_sense_anchor INTO v_gloss, v_anchor
    FROM public.synonym_candidate_queue c WHERE c.id = NEW.candidate_id;
    -- decisions on sibling candidates do not create further siblings
    IF v_gloss IS NOT NULL AND coalesce(v_anchor, '') NOT LIKE 'sib:%' THEN
      PERFORM public.d10_synonym_publish_siblings_v1(v_gloss);
    END IF;
  END IF;
  RETURN NEW;
END
$function$
