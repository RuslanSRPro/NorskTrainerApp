-- live definition (pg_get_functiondef), overloads: 1

-- args: input text
CREATE OR REPLACE FUNCTION public.normalize_expression_key(input text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select trim(
    regexp_replace(
      regexp_replace(
        regexp_replace(
          regexp_replace(
            lower(coalesce(input, '')),
            '[.,!?;:()«»"''\\[\\]{}]',
            '',
            'g'
          ),
          '^[[:space:]]*å[[:space:]]+',
          ''
        ),
        '^(en|ei|et)[[:space:]]+',
        ''
      ),
      '[[:space:]]+',
      ' ',
      'g'
    )
  );
$function$
