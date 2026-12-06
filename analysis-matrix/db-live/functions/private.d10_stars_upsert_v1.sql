-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid, p_evidence jsonb, p_pos text
CREATE OR REPLACE FUNCTION private.d10_stars_upsert_v1(p_type text, p_id uuid, p_evidence jsonb, p_pos text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare v jsonb := public.d10_verification_rating_v1(p_evidence, p_pos);
begin
  insert into public.verification_stars_v1 (entity_type, entity_id, stars, rating, computed_at)
  values (p_type, p_id, (v ->> 'stars')::smallint, v, now())
  on conflict (entity_type, entity_id) do update
    set stars = excluded.stars, rating = excluded.rating, computed_at = excluded.computed_at
    where verification_stars_v1.rating is distinct from excluded.rating;
end;
$function$
