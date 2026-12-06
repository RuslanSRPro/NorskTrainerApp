-- live definition (pg_get_functiondef), overloads: 1

-- args: p_token_index integer, p_surface text, p_normalized text, p_prev_token text, p_next_token text, p_release_id uuid
CREATE OR REPLACE FUNCTION public.build_structural_token_v1(p_token_index integer, p_surface text, p_normalized text, p_prev_token text, p_next_token text, p_release_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_token jsonb;
  v_candidate jsonb;

  v_candidates jsonb := '[]'::jsonb;
  v_flat_readings jsonb := '[]'::jsonb;

  v_readings jsonb;
  v_reading jsonb;

  v_count integer;
  v_status text;
BEGIN
  v_token :=
    public.build_shadow_token_lexical_v1(
      p_token_index,
      p_surface,
      p_normalized,
      p_prev_token,
      p_next_token,
      p_release_id
    );

  FOR v_candidate IN
    SELECT c
    FROM jsonb_array_elements(
      coalesce(
        v_token#>'{surface_resolution,candidates}',
        '[]'::jsonb
      )
    ) c
  LOOP
    v_readings :=
      public.normalize_morph_readings_v1(
        v_candidate->>'source_pos',
        coalesce(
          v_candidate->'form_types',
          '[]'::jsonb
        ),
        coalesce(
          v_candidate->'evidence',
          '[]'::jsonb
        )
      );

    v_candidates :=
      v_candidates
      || jsonb_build_array(
           v_candidate
           || jsonb_build_object(
                'morph_readings',
                v_readings
              )
         );

    FOR v_reading IN
      SELECT r
      FROM jsonb_array_elements(v_readings) r
    LOOP
      v_flat_readings :=
        v_flat_readings
        || jsonb_build_array(
             jsonb_build_object(
               'candidate_id',
                 v_candidate->>'candidate_id',

               'lemma',
                 v_candidate->>'lemma',

               'source_pos',
                 v_candidate->>'source_pos',

               'reading_id',
                 v_reading->>'reading_id',

               'source_form_type',
                 v_reading->>'source_form_type',

               'features',
                 v_reading->'features'
             )
           );
    END LOOP;
  END LOOP;

  v_count :=
    jsonb_array_length(v_flat_readings);

  v_status :=
    CASE
      WHEN v_count=0 THEN
        'no_morph_reading'

      WHEN v_count=1 THEN
        'resolved_single'

      ELSE
        'ambiguous'
    END;

  v_token :=
    jsonb_set(
      v_token,
      '{surface_resolution,candidates}',
      v_candidates,
      true
    );

  RETURN
    v_token
    || jsonb_build_object(
         'morphology',
         jsonb_build_object(
           'normalizer_version',
             'morph-normalizer-v1.1',

           'reading_count',
             v_count,

           'resolution_status',
             v_status,

           'selected_reading_id',
             CASE
               WHEN v_count=1
               THEN v_flat_readings#>>'{0,reading_id}'
               ELSE NULL
             END,

           'readings',
             v_flat_readings
         )
       );
END;
$function$
