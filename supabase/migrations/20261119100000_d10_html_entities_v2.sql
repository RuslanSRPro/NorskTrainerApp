-- 20261119100000_d10_html_entities_v2.sql
-- C-1118-08 (agreed 19.11.2026; re-issue of C-1118-07, whose 20261118130000 stopped in the SQL Editor: the editor runs
-- every statement in its own transaction, so the temp table ON COMMIT DROP was gone before the first fix ran and
-- nothing changed; only private.d10_decode_html_entities_v1 was created). All fixes now run inside ONE function
-- call that returns the summary.
-- The NAOB parsers decoded only å/ø/æ and a few signs; query 629 found undecoded
-- entities in stored texts: naob_expression_glosses 67 expression texts, 59 explanations, 11 labels (&eacute;
-- &ndash; &rsquo; &lsquo; &laquo; &raquo; &ocirc; &auml; &deg; &thinsp;), expression_catalog 2 expressions
-- («&eacute;n fugl i hånden er bedre enn ti på taket», «kunne telle på &eacute;n hånd») and their 2 cards in lexemes.
-- The code now uses one decoder (_shared/html-entities.ts). This migration fixes the stored texts BEFORE the new
-- parsers run, so they find the fixed rows instead of writing a second copy next to them:
--   * private.d10_decode_html_entities_v1(text): the same table and order as the code (&amp; first, numeric,
--     named; unknown names stay);
--   * naob_expression_glosses: expression_lemma, normalized_key (= the expression text, as the extractor writes it),
--     gloss_text, context_label decoded. A row whose decoded key already exists (same slug, anchor, index) is not
--     changed but marked stale (stale_at), never deleted;
--   * expression_catalog: lemma, display_form, normalized_key decoded where no other row has the decoded key;
--   * lexemes (the cards of those expressions): lemma, display_form decoded where no other card of the same part of
--     speech has the decoded lemma.
-- The copies of the explanations inside expression_catalog.raw_sources are refreshed by the NAOB binding of the next
-- analysis. Re-run: nothing left to change (the result shows zeros). The helper private.d10_c111808_fix_v1 is dropped
-- at the end.
CREATE OR REPLACE FUNCTION private.d10_decode_html_entities_v1(p_text text)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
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
END $$;
REVOKE ALL ON FUNCTION private.d10_decode_html_entities_v1(text) FROM PUBLIC;

-- C-1118-08: all fixes in one call (the SQL Editor runs statements one by one)
CREATE OR REPLACE FUNCTION private.d10_c111808_fix_v1()
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fix$
DECLARE
  v_g_fixed integer; v_g_stale integer; v_e_fixed integer; v_e_left integer; v_l_fixed integer; v_l_left integer;
BEGIN
  -- 1) NAOB glosses
  WITH hit AS (
    SELECT g.ctid AS rid, g.naob_slug, g.anchor_id, g.gloss_index, g.normalized_key,
      private.d10_decode_html_entities_v1(g.expression_lemma) AS lemma2,
      private.d10_decode_html_entities_v1(g.normalized_key) AS key2,
      private.d10_decode_html_entities_v1(g.gloss_text) AS gloss2,
      private.d10_decode_html_entities_v1(g.context_label) AS label2
    FROM public.naob_expression_glosses g
    WHERE g.expression_lemma ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
       OR g.normalized_key ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
       OR g.gloss_text ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
       OR g.context_label ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
  ), clash AS (
    SELECT h.rid FROM hit h
    WHERE h.key2 IS DISTINCT FROM h.normalized_key
      AND EXISTS (SELECT 1 FROM public.naob_expression_glosses x
                  WHERE x.normalized_key = h.key2 AND x.naob_slug = h.naob_slug
                    AND x.anchor_id = h.anchor_id AND x.gloss_index = h.gloss_index AND x.ctid <> h.rid)
  ), staled AS (
    UPDATE public.naob_expression_glosses g SET stale_at = coalesce(g.stale_at, now())
    FROM clash c WHERE g.ctid = c.rid AND g.stale_at IS NULL
    RETURNING 1
  ), fixed AS (
    UPDATE public.naob_expression_glosses g
    SET expression_lemma = h.lemma2, normalized_key = h.key2, gloss_text = h.gloss2, context_label = h.label2
    FROM hit h WHERE g.ctid = h.rid AND NOT EXISTS (SELECT 1 FROM clash c WHERE c.rid = h.rid)
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM fixed), (SELECT count(*) FROM staled) INTO v_g_fixed, v_g_stale;
  -- 2) expression catalog
  WITH hit AS (
    SELECT e.id, private.d10_decode_html_entities_v1(e.lemma) AS lemma2,
      private.d10_decode_html_entities_v1(e.display_form) AS display2,
      private.d10_decode_html_entities_v1(e.normalized_key) AS key2
    FROM public.expression_catalog e
    WHERE e.lemma ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
       OR e.display_form ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
       OR e.normalized_key ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
  ), ok AS (
    SELECT h.* FROM hit h
    WHERE NOT EXISTS (SELECT 1 FROM public.expression_catalog x WHERE x.normalized_key = h.key2 AND x.id <> h.id)
  ), fixed AS (
    UPDATE public.expression_catalog e
    SET lemma = ok.lemma2, display_form = ok.display2, normalized_key = ok.key2, updated_at = now()
    FROM ok WHERE e.id = ok.id
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM fixed), (SELECT count(*) FROM hit) - (SELECT count(*) FROM ok) INTO v_e_fixed, v_e_left;
  -- 3) cards (lexemes)
  WITH hit AS (
    SELECT l.id, l.pos, private.d10_decode_html_entities_v1(l.lemma) AS lemma2,
      private.d10_decode_html_entities_v1(l.display_form) AS display2
    FROM public.lexemes l
    WHERE l.lemma ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
       OR l.display_form ~ '&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);'
  ), ok AS (
    SELECT h.* FROM hit h
    WHERE NOT EXISTS (SELECT 1 FROM public.lexemes x WHERE x.lemma = h.lemma2 AND x.pos = h.pos AND x.id <> h.id)
  ), fixed AS (
    UPDATE public.lexemes l SET lemma = ok.lemma2, display_form = ok.display2, updated_at = now()
    FROM ok WHERE l.id = ok.id
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM fixed), (SELECT count(*) FROM hit) - (SELECT count(*) FROM ok) INTO v_l_fixed, v_l_left;
  RETURN 'C-1118-08: naob_expression_glosses fixed ' || v_g_fixed || ', marked stale (decoded key exists) ' || v_g_stale ||
    '; expression_catalog fixed ' || v_e_fixed || ', left ' || v_e_left ||
    '; lexemes fixed ' || v_l_fixed || ', left ' || v_l_left;
END $fix$;
REVOKE ALL ON FUNCTION private.d10_c111808_fix_v1() FROM PUBLIC;

SELECT private.d10_c111808_fix_v1() AS result;

DROP FUNCTION private.d10_c111808_fix_v1();
