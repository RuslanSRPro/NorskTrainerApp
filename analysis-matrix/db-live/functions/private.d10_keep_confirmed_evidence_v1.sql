-- live definition (pg_get_functiondef), overloads: 1

-- args: p_old jsonb, p_new jsonb
CREATE OR REPLACE FUNCTION private.d10_keep_confirmed_evidence_v1(p_old jsonb, p_new jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare
  v_src text;
  v_old jsonb;
  v_new jsonb;
  v_out jsonb := p_new;
  v_reason text;
  v_fresh boolean;
begin
  if p_old is null or jsonb_typeof(p_old) <> 'object' or p_new is null or jsonb_typeof(p_new) <> 'object' then
    return p_new;
  end if;
  -- a fresh-check evidence names at least one of the five sources; anything else is left as written
  v_fresh := p_new ?| array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'];
  if not v_fresh then return p_new; end if;
  foreach v_src in array array['Ordbokene', 'NAOB', 'Lexin', 'Wiktionary', 'Språkrådet'] loop
    v_old := p_old -> v_src;
    v_new := p_new -> v_src;
    if v_old is null or jsonb_typeof(v_old) <> 'object' or (v_old ->> 'found') is distinct from 'true' then
      continue;                                   -- nothing confirmed to keep
    end if;
    v_reason := case
      when v_new is null then 'source_not_answered'
      when jsonb_typeof(v_new) <> 'object' then 'source_not_answered'
      when (v_new -> 'evidence' -> 'raw_preview' ->> 'check_incomplete') = 'true'
        then coalesce(v_new -> 'evidence' -> 'raw_preview' ->> 'incomplete_reason', 'check_incomplete')
      when v_new ->> 'status' = 'failed' or v_new ->> 'quality' = 'error' then 'source_error'
      -- C-1115-08: Ordbøkene search unavailable and the fallback found nothing; an article found by the fallback
      -- was opened now and replaces the old evidence (the check still counts as incomplete)
      when coalesce(v_new -> 'evidence' -> 'raw_preview' ->> 'lookup_fallback', '') <> ''
           and (v_new ->> 'found') is distinct from 'true' then 'ordbokene_search_unavailable'
      else null end;
    if v_reason is null then continue; end if;   -- complete fresh answer: it replaces the old one
    v_out := v_out || jsonb_build_object(v_src, (v_old - 'fresh_check') || jsonb_build_object('fresh_check',
      jsonb_build_object('status', 'incomplete', 'reason', v_reason, 'checked_at', now())));
  end loop;
  return v_out;
end;
$function$
