-- live definition (pg_get_functiondef), overloads: 1

-- args: q jsonb
CREATE OR REPLACE FUNCTION private.synonym_render_quote_v1(q jsonb)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE parts text[]:=string_to_array(q->>'content','$');out text;it jsonb;i integer;v text;
BEGIN
 IF parts IS NULL THEN RETURN NULL;END IF;out:=parts[1];
 FOR i IN 2..coalesce(array_length(parts,1),1) LOOP
  it:=q->'items'->(i-2);
  v:=CASE WHEN it->>'type_'='usage' THEN it->>'text'
   WHEN it->>'type_'='article_ref' THEN (SELECT string_agg(l->>'lemma',' / ') FROM jsonb_array_elements(coalesce(it->'lemmas','[]'::jsonb)) l)
   ELSE NULL END;
  IF v IS NULL THEN RETURN NULL; END IF;
  out:=out||v||parts[i];
 END LOOP;
 RETURN nullif(btrim(out),'');
END $function$
