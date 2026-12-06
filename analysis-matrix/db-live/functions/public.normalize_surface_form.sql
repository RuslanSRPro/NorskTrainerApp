-- live definition (pg_get_functiondef), overloads: 1

-- args: p_value text
CREATE OR REPLACE FUNCTION public.normalize_surface_form(p_value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select nullif(
    regexp_replace(
      regexp_replace(
        lower(trim(coalesce(p_value, ''))),
        '[\\.,!\\?;:"“”''«»\\(\\)\\[\\]\\{\\}]',
        '',
        'g'
      ),
      '\\s+',
      ' ',
      'g'
    ),
    ''
  );
$function$
