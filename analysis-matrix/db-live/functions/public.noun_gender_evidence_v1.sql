-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate jsonb
CREATE OR REPLACE FUNCTION public.noun_gender_evidence_v1(p_candidate jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
      select coalesce(p_candidate->'evidence','[]'::jsonb)
        || coalesce((
             select jsonb_build_array(jsonb_build_object('source','lexemes_display_form',
                      'grammatical_features', jsonb_build_object('official_gender',
                        case when l.display_form ~* '^et\\s' then 'neuter'
                             when l.display_form ~* '^ei\\s' then 'feminine'
                             when l.display_form ~* '^en(/ei)?\\s' then 'masculine' end),
                      'display_form', l.display_form))
             from public.lexemes l
             where p_candidate->>'source_pos' = 'noun'
               and l.id = nullif(p_candidate->>'lexeme_id','')::uuid
               and l.display_form ~* '^(et|ei|en)(/ei)?\\s'
               and not exists (select 1 from jsonb_array_elements(coalesce(p_candidate->'evidence','[]'::jsonb)) e
                               where e#>>'{grammatical_features,official_gender}' is not null)
           ), '[]'::jsonb)
    $function$
