-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_expr_match_keys_v1(p_text text)
 RETURNS text[]
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v text;
  k_with text;
  k_without text;
BEGIN
  IF p_text IS NULL THEN RETURN '{}'; END IF;
  v := regexp_replace(lower(btrim(p_text)), '\\s+', ' ', 'g');
  v := regexp_replace(v, '^å ', '');
  v := regexp_replace(v, '\\[([^]|]*)\\|[^]]*\\]', '\\1', 'g');           -- [a|b] -> a
  v := regexp_replace(v, '([[:alpha:]æøå]+)(/[[:alpha:]æøå]+)+', '\\1', 'g'); -- a/b -> a
  k_with := regexp_replace(replace(replace(v, '(', ''), ')', ''), '\\s+', ' ', 'g');
  k_without := regexp_replace(regexp_replace(v, '\\([^)]*\\)', ' ', 'g'), '\\s+', ' ', 'g');
  RETURN ARRAY(
    SELECT DISTINCT (
      SELECT string_agg(CASE WHEN t.n > 1 AND length(t.w) > 3 AND t.w ~ 'a$'
                             THEN regexp_replace(t.w, 'a$', 'en') ELSE t.w END, ' ' ORDER BY t.n)
      FROM unnest(regexp_split_to_array(k2, ' ')) WITH ORDINALITY AS t(w, n))
    FROM (
      SELECT btrim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(
        regexp_replace(regexp_replace(' ' || k || ' ',
          ' frem ', ' fram ', 'g'), ' sten ', ' stein ', 'g'), ' efter ', ' etter ', 'g'),
          ' nu ', ' nå ', 'g'), ' sne ', ' snø ', 'g'), ' hvad ', ' hva ', 'g')) AS k2
      FROM unnest(ARRAY[k_with, k_without]) AS k WHERE btrim(k) <> '') keys);
END $function$
