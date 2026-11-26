-- C-1123-46 (26.11.2026): two gaps of the card identity mechanism (C-1123-29..32), found by 754 - 757.
-- 1) "An entry of its own" = a catalog row WITH a dictionary source. Rules R1f ("bryr seg om" = "bry seg om") and
--    R1v ("bli skilt" of "[være|bli] skilt") keep the hidden one whenever it has ANY expression_catalog row. Rows made
--    from a text or by AI carry no dictionary source and still claim verification_tier 'dictionary_entry' (755:
--    "spør om" - no Ordbokene / NAOB / Wiktionary flag, no source URL). Now only a row with a dictionary source
--    (source_ordbokene / source_naob / source_wiktionary or a source URL) keeps the card. 756: 5 pairs, all real
--    (spør om, løfte glasset, neste måned, pisse i buksa for å holde varmen, være vant til). "vær så god" keeps its
--    URL and stays.
-- 2) Direction. The sweep asked the proof once, with the card of more content as the main one; when the grammar says
--    the other card is the main one, the pair stayed (756: "løfte glasset"). Now, when the first direction is not
--    proven, the sweep asks the proof the other way round; the rules themselves decide which card is the form /
--    spelling (each rule is directional). 757: the reverse step alone hides nothing in today's base.
-- Hiding stays the reversible D28 link; restore runs as before (a hidden card whose proof breaks comes back).
-- Both functions are patched by their LIVE text with exact anchors (counts checked); re-run safe. No card is hidden by
-- this migration itself: the job-end sweep uses the new logic for the cards of each job; the whole base after the
-- dry run 758.
BEGIN;

CREATE OR REPLACE FUNCTION private.d10_catalog_dictionary_entry_v1(p_lexeme uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog, public AS $f$
  SELECT EXISTS (
    SELECT 1 FROM public.expression_catalog e CROSS JOIN LATERAL (SELECT to_jsonb(e) j) q
    WHERE e.lexeme_id = p_lexeme
      AND (q.j ->> 'source_ordbokene' = 'true' OR q.j ->> 'source_naob' = 'true' OR q.j ->> 'source_wiktionary' = 'true'
           OR jsonb_array_length(CASE WHEN jsonb_typeof(q.j -> 'source_urls') = 'array' THEN q.j -> 'source_urls'
                                      ELSE '[]'::jsonb END) > 0))
$f$;
REVOKE ALL ON FUNCTION private.d10_catalog_dictionary_entry_v1(uuid) FROM PUBLIC, anon, authenticated;

DO $patch$
DECLARE
  d text; n integer;
  p_needle text := 'NOT EXISTS (SELECT 1 FROM public.expression_catalog e WHERE e.lexeme_id = a.id)';
  p_fixed text := 'NOT private.d10_catalog_dictionary_entry_v1(a.id) /* C-1123-46 */';
  s_decl text := 'DECLARE c record; proof jsonb; res jsonb; k record;';
  s_decl_fixed text := 'DECLARE c record; proof jsonb; res jsonb; k record; v_swap uuid;';
  s_needle text := E'    proof := private.d10_card_identity_proof_v1(c.alias_id, c.main_id);\n    CONTINUE WHEN NOT coalesce((proof ->> ''ok'')::boolean, false);';
  s_fixed text := E'    proof := private.d10_card_identity_proof_v1(c.alias_id, c.main_id);\n'
    || E'    -- C-1123-46: not proven in this direction -> ask the other way round (the rules decide which card is the form)\n'
    || E'    IF NOT coalesce((proof ->> ''ok'')::boolean, false) THEN\n'
    || E'      proof := private.d10_card_identity_proof_v1(c.main_id, c.alias_id);\n'
    || E'      IF coalesce((proof ->> ''ok'')::boolean, false) THEN\n'
    || E'        v_swap := c.alias_id; c.alias_id := c.main_id; c.main_id := v_swap;\n'
    || E'      END IF;\n'
    || E'    END IF;\n'
    || E'    CONTINUE WHEN NOT coalesce((proof ->> ''ok'')::boolean, false);';
BEGIN
  -- proof: both catalog checks of the hidden card (R1f, R1v)
  d := replace(pg_get_functiondef('private.d10_card_identity_proof_v1(uuid,uuid)'::regprocedure), chr(13), '');
  IF position(p_fixed IN d) > 0 THEN
    RAISE NOTICE 'C-1123-46: proof already patched';
  ELSE
    n := (length(d) - length(replace(d, p_needle, ''))) / length(p_needle);
    IF n <> 2 THEN RAISE EXCEPTION 'C-1123-46: proof anchor found % times (expected 2) - nothing changed', n; END IF;
    EXECUTE replace(d, p_needle, p_fixed);
  END IF;
  -- sweep: reverse direction
  d := replace(pg_get_functiondef('public.d10_card_identity_sweep_v1(uuid[],uuid,boolean)'::regprocedure), chr(13), '');
  IF position('C-1123-46' IN d) > 0 THEN
    RAISE NOTICE 'C-1123-46: sweep already patched';
  ELSE
    IF (length(d) - length(replace(d, s_decl, ''))) / length(s_decl) <> 1
       OR (length(d) - length(replace(d, s_needle, ''))) / length(s_needle) <> 1 THEN
      RAISE EXCEPTION 'C-1123-46: sweep anchors must match exactly once - nothing changed';
    END IF;
    EXECUTE replace(replace(d, s_decl, s_decl_fixed), s_needle, s_fixed);
  END IF;
  RAISE NOTICE 'C-1123-46: proof (dictionary-source catalog) and sweep (reverse direction) ready';
END $patch$;

COMMIT;
