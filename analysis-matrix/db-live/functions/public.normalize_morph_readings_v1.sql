-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pos text, p_form_types jsonb, p_evidence jsonb
CREATE OR REPLACE FUNCTION public.normalize_morph_readings_v1(p_pos text, p_form_types jsonb, p_evidence jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
DECLARE
  v_out jsonb := '[]'::jsonb;
  v_ft text;
  v_reading jsonb;
  v_features jsonb;

  v_gender text;
  v_lex_gender text;
  v_agreement_gender text;
  v_has_specific boolean := false;
BEGIN
  SELECT e#>>'{grammatical_features,official_gender}'
  INTO v_gender
  FROM jsonb_array_elements(
    coalesce(p_evidence,'[]'::jsonb)
  ) e
  WHERE e#>>'{grammatical_features,official_gender}' IS NOT NULL
  ORDER BY
    CASE e->>'source'
      WHEN 'lexeme_form_variants' THEN 1
      WHEN 'noun_forms' THEN 2
      ELSE 9
    END
  LIMIT 1;

  CASE lower(coalesce(v_gender,''))
    WHEN 'masculine' THEN
      v_lex_gender := 'Masc';
      v_agreement_gender := 'Com';

    WHEN 'feminine' THEN
      v_lex_gender := 'Fem';
      v_agreement_gender := 'Com';

    WHEN 'neuter' THEN
      v_lex_gender := 'Neut';
      v_agreement_gender := 'Neut';

    ELSE
      v_lex_gender := NULL;
      v_agreement_gender := NULL;
  END CASE;

  SELECT EXISTS (
    SELECT 1
    FROM jsonb_array_elements_text(
      coalesce(p_form_types,'[]'::jsonb)
    ) f
    WHERE f NOT IN (
      'base',
      'positive',
      'plural_or_definite',
      'neuter'
    )
  )
  INTO v_has_specific;

  FOR v_ft IN
    SELECT DISTINCT CASE f
        WHEN 'preterite' THEN 'past'
        WHEN 'noun_singular_indefinite' THEN 'singular_indefinite'
        WHEN 'noun_singular_definite' THEN 'singular_definite'
        WHEN 'noun_plural_indefinite' THEN 'plural_indefinite'
        WHEN 'noun_plural_definite' THEN 'plural_definite'
        WHEN 'positive_singular_indefinite_common' THEN 'positive_common'
        WHEN 'positive_singular_indefinite_neuter' THEN 'positive_neuter'
        WHEN 'positive_singular_definite' THEN 'positive_definite'
        ELSE f END AS f FROM jsonb_array_elements_text(
      coalesce(p_form_types,'[]'::jsonb)
    ) f
    ORDER BY f
  LOOP
    v_features := '{}'::jsonb;

    IF p_pos='noun' THEN
      CASE v_ft
        WHEN 'singular_indefinite' THEN
          v_features :=
            '{"Number":"Sing","Definite":"Ind"}'::jsonb;

        WHEN 'singular_definite' THEN
          v_features :=
            '{"Number":"Sing","Definite":"Def"}'::jsonb;

        WHEN 'plural_indefinite' THEN
          v_features :=
            '{"Number":"Plur","Definite":"Ind"}'::jsonb;

        WHEN 'plural_definite' THEN
          v_features :=
            '{"Number":"Plur","Definite":"Def"}'::jsonb;

        ELSE
          CONTINUE;
      END CASE;

      IF v_lex_gender IS NOT NULL THEN
        v_features :=
          v_features
          || jsonb_build_object(
               'LexicalGender',
               v_lex_gender
             );
      END IF;

      IF v_agreement_gender IS NOT NULL THEN
        v_features :=
          v_features
          || jsonb_build_object(
               'AgreementGender',
               v_agreement_gender,
               'Gender',
               v_agreement_gender
             );
      END IF;

    ELSIF p_pos='adjective' THEN
      CASE v_ft
        WHEN 'positive_common' THEN
          v_features :=
            '{
              "Degree":"Pos",
              "Number":"Sing",
              "Definite":"Ind",
              "AgreementGender":"Com",
              "Gender":"Com"
            }'::jsonb;

        WHEN 'positive_neuter' THEN
          v_features :=
            '{
              "Degree":"Pos",
              "Number":"Sing",
              "Definite":"Ind",
              "AgreementGender":"Neut",
              "Gender":"Neut"
            }'::jsonb;

        WHEN 'positive_plural' THEN
          v_features :=
            '{
              "Degree":"Pos",
              "Number":"Plur",
              "Definite":"Ind"
            }'::jsonb;

        WHEN 'positive_definite' THEN
          v_features :=
            '{
              "Degree":"Pos",
              "Definite":"Def"
            }'::jsonb;

        WHEN 'comparative' THEN
          v_features :=
            '{"Degree":"Cmp"}'::jsonb;

        WHEN 'superlative' THEN
          v_features :=
            '{"Degree":"Sup"}'::jsonb;

        WHEN 'superlative_definite' THEN
          v_features :=
            '{
              "Degree":"Sup",
              "Definite":"Def"
            }'::jsonb;

        WHEN 'positive' THEN
          IF v_has_specific THEN
            CONTINUE;
          END IF;

          v_features :=
            '{"Degree":"Pos"}'::jsonb;

        ELSE
          CONTINUE;
      END CASE;

    ELSIF p_pos='verb' THEN
      CASE v_ft
        WHEN 'present' THEN
          v_features :=
            '{
              "VerbForm":"Fin",
              "Tense":"Pres"
            }'::jsonb;

        WHEN 'past' THEN
          v_features :=
            '{
              "VerbForm":"Fin",
              "Tense":"Past"
            }'::jsonb;

        WHEN 'infinitive' THEN
          v_features :=
            '{"VerbForm":"Inf"}'::jsonb;

        WHEN 'imperative' THEN
          v_features :=
            '{
              "VerbForm":"Fin",
              "Mood":"Imp"
            }'::jsonb;

        WHEN 'past_participle' THEN
          v_features :=
            '{
              "VerbForm":"Part",
              "Tense":"Past"
            }'::jsonb;

        WHEN 'present_participle' THEN
          v_features :=
            '{
              "VerbForm":"Part",
              "Tense":"Pres"
            }'::jsonb;

        WHEN 'present_passive' THEN
          v_features :=
            '{
              "VerbForm":"Fin",
              "Tense":"Pres",
              "Voice":"Pass"
            }'::jsonb;

        WHEN 'infinitive_passive' THEN
          v_features :=
            '{
              "VerbForm":"Inf",
              "Voice":"Pass"
            }'::jsonb;

        ELSE
          CONTINUE;
      END CASE;

    ELSE
      CONTINUE;
    END IF;

    v_reading :=
      jsonb_build_object(
        'reading_id',
          lower(coalesce(p_pos,'unknown'))
          || ':'
          || v_ft,

        'source_form_type',
          v_ft,

        'features',
          v_features
      );

    IF NOT (
      v_out @> jsonb_build_array(v_reading)
    ) THEN
      v_out :=
        v_out
        || jsonb_build_array(v_reading);
    END IF;
  END LOOP;

  RETURN v_out;
END;
$function$
