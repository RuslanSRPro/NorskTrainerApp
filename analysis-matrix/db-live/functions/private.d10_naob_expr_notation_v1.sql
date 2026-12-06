-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_naob_expr_notation_v1(p_text text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_tok text;
  v_out text[] := '{}';
  v_m text[];
BEGIN
  IF p_text IS NULL THEN RETURN NULL; END IF;
  FOREACH v_tok IN ARRAY regexp_split_to_array(
      regexp_replace(regexp_replace(lower(btrim(p_text)), '\\s+', ' ', 'g'), '[,.;:!]+$', ''), ' ') LOOP
    IF v_tok ~ '^[[:alpha:]æøå]+\\([[:alpha:]æøå]+\\)$' THEN          -- noe(n) -> [noe|noen]
      v_m := regexp_match(v_tok, '^([[:alpha:]æøå]+)\\(([[:alpha:]æøå]+)\\)$');
      v_tok := '[' || v_m[1] || '|' || v_m[1] || v_m[2] || ']';
    ELSIF v_tok ~ '^\\([[:alpha:]æøå]+\\)[[:alpha:]æøå]+$' THEN       -- (i)mellom -> [imellom|mellom]
      v_m := regexp_match(v_tok, '^\\(([[:alpha:]æøå]+)\\)([[:alpha:]æøå]+)$');
      v_tok := '[' || v_m[1] || v_m[2] || '|' || v_m[2] || ']';
    ELSIF v_tok ~ '^[[:alpha:]æøå]+(/[[:alpha:]æøå]+)+$' THEN      -- a/b/c -> [a|b|c]
      v_tok := '[' || replace(v_tok, '/', '|') || ']';
    END IF;
    v_out := v_out || v_tok;
  END LOOP;
  RETURN array_to_string(v_out, ' ');
END $function$
