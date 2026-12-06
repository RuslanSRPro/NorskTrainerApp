-- live definition (pg_get_functiondef), overloads: 1

-- args: p_text text
CREATE OR REPLACE FUNCTION private.d10_decode_html_entities_v1(p_text text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v text := p_text;
  r record;
  tok text;
  c bigint;
BEGIN
  IF v IS NULL OR position('&' IN v) = 0 THEN RETURN v; END IF;
  v := replace(v, '&amp;', '&');
  -- numeric: hex and decimal (160 -> ordinary space, as in the code; invalid codes stay)
  FOR tok IN SELECT DISTINCT x[1] FROM regexp_matches(v, '(&#[xX][0-9a-fA-F]{1,6};|&#[0-9]{1,7};)', 'g') AS x LOOP
    IF tok ~ '^&#[xX]' THEN
      c := ('x' || lpad(substr(tok, 4, length(tok) - 4), 8, '0'))::bit(32)::bigint;
    ELSE
      c := substr(tok, 3, length(tok) - 3)::bigint;
    END IF;
    IF c = 160 THEN
      v := replace(v, tok, ' ');
    ELSIF c BETWEEN 1 AND 1114111 AND c NOT BETWEEN 55296 AND 57343 THEN
      v := replace(v, tok, chr(c::int));
    END IF;
  END LOOP;
  FOR r IN SELECT k, val FROM (VALUES
    ('aring', 'å'),
    ('Aring', 'Å'),
    ('oslash', 'ø'),
    ('Oslash', 'Ø'),
    ('aelig', 'æ'),
    ('AElig', 'Æ'),
    ('agrave', 'à'),
    ('aacute', 'á'),
    ('acirc', 'â'),
    ('atilde', 'ã'),
    ('auml', 'ä'),
    ('Agrave', 'À'),
    ('Aacute', 'Á'),
    ('Acirc', 'Â'),
    ('Atilde', 'Ã'),
    ('Auml', 'Ä'),
    ('ccedil', 'ç'),
    ('Ccedil', 'Ç'),
    ('egrave', 'è'),
    ('eacute', 'é'),
    ('ecirc', 'ê'),
    ('euml', 'ë'),
    ('Egrave', 'È'),
    ('Eacute', 'É'),
    ('Ecirc', 'Ê'),
    ('Euml', 'Ë'),
    ('igrave', 'ì'),
    ('iacute', 'í'),
    ('icirc', 'î'),
    ('iuml', 'ï'),
    ('Igrave', 'Ì'),
    ('Iacute', 'Í'),
    ('Icirc', 'Î'),
    ('Iuml', 'Ï'),
    ('ntilde', 'ñ'),
    ('Ntilde', 'Ñ'),
    ('ograve', 'ò'),
    ('oacute', 'ó'),
    ('ocirc', 'ô'),
    ('otilde', 'õ'),
    ('ouml', 'ö'),
    ('Ograve', 'Ò'),
    ('Oacute', 'Ó'),
    ('Ocirc', 'Ô'),
    ('Otilde', 'Õ'),
    ('Ouml', 'Ö'),
    ('ugrave', 'ù'),
    ('uacute', 'ú'),
    ('ucirc', 'û'),
    ('uuml', 'ü'),
    ('Ugrave', 'Ù'),
    ('Uacute', 'Ú'),
    ('Ucirc', 'Û'),
    ('Uuml', 'Ü'),
    ('yacute', 'ý'),
    ('yuml', 'ÿ'),
    ('Yacute', 'Ý'),
    ('szlig', 'ß'),
    ('eth', 'ð'),
    ('ETH', 'Ð'),
    ('thorn', 'þ'),
    ('THORN', 'Þ'),
    ('nbsp', ' '),
    ('ensp', ' '),
    ('emsp', ' '),
    ('thinsp', ' '),
    ('quot', '"'),
    ('apos', ''''),
    ('lt', '<'),
    ('gt', '>'),
    ('ndash', '–'),
    ('mdash', '—'),
    ('hellip', '…'),
    ('shy', ''),
    ('lsquo', '‘'),
    ('rsquo', '’'),
    ('sbquo', '‚'),
    ('ldquo', '“'),
    ('rdquo', '”'),
    ('bdquo', '„'),
    ('laquo', '«'),
    ('raquo', '»'),
    ('deg', '°'),
    ('middot', '·'),
    ('bull', '•'),
    ('times', '×'),
    ('divide', '÷'),
    ('plusmn', '±'),
    ('minus', '−'),
    ('sect', '§'),
    ('para', '¶'),
    ('copy', '©'),
    ('reg', '®'),
    ('trade', '™'),
    ('euro', '€'),
    ('pound', '£'),
    ('cent', '¢'),
    ('frac12', '½'),
    ('frac14', '¼'),
    ('frac34', '¾'),
    ('sup1', '¹'),
    ('sup2', '²'),
    ('sup3', '³'),
    ('micro', 'µ'),
    ('prime', '′'),
    ('Prime', '″'),
    ('dagger', '†'),
    ('Dagger', '‡'),
    ('iexcl', '¡'),
    ('iquest', '¿')
  ) AS t(k, val) LOOP
    IF position('&' || r.k || ';' IN v) > 0 THEN v := replace(v, '&' || r.k || ';', r.val); END IF;
  END LOOP;
  RETURN v;
END $function$
