-- live definition (pg_get_functiondef), overloads: 1

-- args: p_lemma text
CREATE OR REPLACE FUNCTION private.d10_expr_category_rule_v1(p_lemma text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  t text[];
  n integer;
  adv text[] := ARRAY['inn','ut','opp','ned','fram','frem','bort','igjen','unna','vekk','tilbake','rundt','innom','forbi','an','løs','fast'];
  amb text[] := ARRAY['over','under','gjennom'];
  prep text[] := ARRAY['på','med','om','til','etter','av','for','i','fra','mot','ved','hos'];
BEGIN
  IF nullif(btrim(p_lemma), '') IS NULL THEN RETURN NULL; END IF;
  t := regexp_split_to_array(btrim(regexp_replace(regexp_replace(regexp_replace(lower(btrim(p_lemma)),
         '\\[([^]|]*)\\|[^]]*\\]', '\\1', 'g'), '^å ', ''), '\\s+', ' ', 'g')), ' ');
  n := cardinality(t);
  IF n < 2 OR NOT EXISTS (SELECT 1 FROM public.lexemes l WHERE l.lemma = t[1] AND l.pos = 'verb') THEN RETURN NULL; END IF;
  IF t[2] = 'seg' AND n = 3 AND (t[3] = ANY (adv) OR t[3] = ANY (amb)) THEN RETURN 'reflexive_particle_verb'; END IF;
  IF t[2] = 'seg' AND (n = 2 OR (n = 3 AND t[3] = ANY (prep))) THEN RETURN 'lexical_reflexive'; END IF;
  IF n = 2 AND t[2] = ANY (adv) THEN RETURN 'particle_verb'; END IF;
  IF n = 2 AND t[2] = ANY (prep) THEN RETURN 'prepositional_verb'; END IF;
  IF n = 3 AND t[2] = ANY (prep) AND t[3] IN ('noe', 'noen') THEN RETURN 'prepositional_verb'; END IF;
  RETURN NULL;
END $function$
