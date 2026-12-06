-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_synonym_pair_publish_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
BEGIN
  IF public.d10_synonym_publication_on_v1() THEN
    PERFORM public.d10_synonym_publish_link_v1(NEW.source_entity_type, NEW.source_entity_id,
      NEW.target_entity_type, NEW.target_entity_id);
  END IF;
  RETURN NEW;
END
$function$
