-- live definition (pg_get_functiondef), overloads: 1

-- args: p_value text
CREATE OR REPLACE FUNCTION public.normalize_text_unit(p_value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select nullif(
    trim(
      regexp_replace(
        regexp_replace(
          lower(coalesce(p_value, '')),
          '[\\.,!\\?;:"“”''«»\\(\\)\\[\\]\\{\\}]',
          '',
          'g'
        ),
        '\\s+',
        ' ',
        'g'
      )
    ),
    ''
  );
$function$
