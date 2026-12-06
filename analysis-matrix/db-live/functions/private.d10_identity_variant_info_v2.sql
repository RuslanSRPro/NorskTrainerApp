-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_identity_variant_info_v2(p_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE todo text[]:=ARRAY[lower(regexp_replace(btrim(normalize(coalesce(p_text,''),NFC)),'^å[[:space:]]+','','i'))];
 done text[]:='{}'; s text; a text; o text; sl text; first_text text; at integer; i integer; best integer;
 before_text text; after_text text; part text; branches text[]; n integer:=0; complete boolean:=true;
BEGIN
 WHILE cardinality(todo)>0 AND cardinality(done)<24 LOOP
  s:=todo[1];todo:=todo[2:];a:=substring(s from '\\[[^\\[\\]]*\\]');o:=substring(s from '\\([^()]*\\)');
  sl:=CASE WHEN s~'\\S\\s+\\S' THEN substring(s from '[[:alnum:]_]+(?:/[[:alnum:]_]+)+') END;
  first_text:=NULL;best:=2147483647;
  FOREACH part IN ARRAY ARRAY[o,a,sl] LOOP
   IF part IS NOT NULL AND position(part IN s)<best THEN first_text:=part;best:=position(part IN s); END IF;
  END LOOP;
  IF first_text IS NULL THEN
   s:=btrim(regexp_replace(s,'[[:space:]]+',' ','g'));
   IF s<>'' AND NOT s=ANY(done) THEN done:=array_append(done,s);END IF;
  ELSE
   before_text:=left(s,best-1);after_text:=substr(s,best+length(first_text));
   IF first_text=o THEN branches:=ARRAY[substr(o,2,length(o)-2),''];
   ELSIF first_text=a THEN branches:=string_to_array(substr(a,2,length(a)-2),'|');
   ELSE branches:=string_to_array(sl,'/');END IF;
   FOREACH part IN ARRAY branches LOOP todo:=array_append(todo,before_text||btrim(part)||after_text);END LOOP;
  END IF;
  IF cardinality(todo)>96 THEN todo:=todo[1:96];complete:=false;END IF;
 END LOOP;
 IF cardinality(todo)>0 THEN complete:=false;END IF;
 RETURN jsonb_build_object('spellings',to_jsonb(done),'complete',complete);
END $function$
