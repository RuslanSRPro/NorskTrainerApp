-- live definition (pg_get_functiondef), overloads: 1

-- args: at text, ai uuid, bt text, bi uuid
CREATE OR REPLACE FUNCTION public.d10_refresh_synonym_sense_family_v1(at text, ai uuid, bt text, bi uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE family text;written integer;
BEGIN
 IF ai IS NULL OR bi IS NULL THEN RETURN 0;END IF;
 family:=private.synonym_family_key_v1(at,ai,bt,bi);
 PERFORM pg_advisory_xact_lock(hashtextextended(family,20261102));
 DELETE FROM private.synonym_sense_link_state_v1 WHERE family_key=family;
 INSERT INTO private.synonym_sense_link_state_v1(relation_key,family_key,a_type,a_id,b_type,b_id,
   representative_pair_id,evidence_pair_ids,payload)
 WITH endpoints AS (
  SELECT x.*,p.verified_at,p.verification_evidence e,
   hp.sense_path head_path,hp.def_ord head_ord,tp.sense_path target_path,tp.def_ord target_ord,
   private.synonym_endpoint_key_v1(x.head_type,x.head_id,x.head_article,x.head_sense) a,
   private.synonym_endpoint_key_v1(x.target_type,x.target_id,x.target_article,x.target_sense) b
  FROM private.synonym_checked_pair_sides_v1 x
  JOIN public.synonym_pair_v1 p ON p.id=x.pair_id AND p.published
  JOIN public.synonym_candidate_queue c ON c.id=p.candidate_id AND c.source_active
  LEFT JOIN LATERAL public.d10_synonym_sense_path_v1(x.head_article,x.head_sense) hp ON true
  LEFT JOIN LATERAL public.d10_synonym_sense_path_v1(x.target_article,x.target_sense) tp ON true
  WHERE ((x.head_type=at AND x.head_id=ai AND x.target_type=bt AND x.target_id=bi)
   OR (x.head_type=bt AND x.head_id=bi AND x.target_type=at AND x.target_id=ai))
   AND private.synonym_endpoint_visible_v1(x.head_type,x.head_id)
   AND private.synonym_endpoint_visible_v1(x.target_type,x.target_id)
 ), keyed AS (
  SELECT *,md5(jsonb_build_array(least(a,b),greatest(a,b),decision,
   CASE WHEN decision='verified_synonym' THEN NULL ELSE jsonb_build_array(
    CASE WHEN a<=b THEN e->'substitution_forward' ELSE e->'substitution_reverse' END,
    CASE WHEN a<=b THEN e->'substitution_reverse' ELSE e->'substitution_forward' END,
    e->'same_construction') END)::text) link_key FROM endpoints
 )
 SELECT link_key,family,at,ai,bt,bi,
  (array_agg(pair_id ORDER BY verified_at DESC NULLS LAST,pair_id))[1],
  array_agg(pair_id ORDER BY pair_id),
  (array_agg(to_jsonb(k) ORDER BY verified_at DESC NULLS LAST,pair_id))[1]
 FROM keyed k GROUP BY link_key;
 GET DIAGNOSTICS written=ROW_COUNT;RETURN written;
END $function$
