-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.refresh_homonym_count_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE keys text[];k text;ids uuid[];n integer;
BEGIN
 IF TG_OP='INSERT' THEN keys:=ARRAY[lower(btrim(NEW.lemma))];
 ELSIF TG_OP='DELETE' THEN keys:=ARRAY[lower(btrim(OLD.lemma))];
 ELSE keys:=ARRAY[lower(btrim(OLD.lemma)),lower(btrim(NEW.lemma))]; END IF;
 FOR k IN SELECT DISTINCT x FROM unnest(keys) x WHERE x IS NOT NULL ORDER BY x LOOP
  PERFORM pg_advisory_xact_lock(hashtextextended(k,20261101));
  SELECT coalesce(array_agg(id ORDER BY id),'{}'::uuid[]) INTO ids FROM public.lexemes
   WHERE lower(btrim(lemma))=k AND coalesce(pos,'')<>'expression' AND coalesce(dictionary_status,'')<>'excluded';
  n:=cardinality(ids);
  UPDATE public.lexemes l SET homonym_card_count=CASE WHEN l.id=ANY(ids) THEN n ELSE 0 END,
   homonym_card_ids=CASE WHEN l.id=ANY(ids) THEN array_remove(ids,l.id) ELSE '{}'::uuid[] END
  WHERE lower(btrim(l.lemma))=k AND (l.homonym_card_count IS DISTINCT FROM CASE WHEN l.id=ANY(ids) THEN n ELSE 0 END
   OR l.homonym_card_ids IS DISTINCT FROM CASE WHEN l.id=ANY(ids) THEN array_remove(ids,l.id) ELSE '{}'::uuid[] END);
 END LOOP;
 RETURN NULL;
END $function$
