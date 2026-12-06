-- live definition (pg_get_functiondef), overloads: 1

-- args: p_snapshot_id uuid, p_lemma text
CREATE OR REPLACE FUNCTION private.authoritative_noun_articles_v2(p_snapshot_id uuid, p_lemma text)
 RETURNS text[]
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with source_articles(article) as (
    select distinct case
      when upper(tag.value) = 'MASC' then 'en'
      when upper(tag.value) = 'FEM' then 'ei'
      when upper(tag.value) = 'NEUTER' then 'et'
      else null
    end
    from private.authoritative_morphology_snapshot_sources_v2 as snapshot_source
    join private.authoritative_morphology_source_headwords_v2 as headword
      on headword.source_revision_id = snapshot_source.source_revision_id
    join private.authoritative_morphology_source_paradigms_v2 as paradigm
      on paradigm.source_headword_id = headword.id
    cross join lateral unnest(paradigm.paradigm_tags) as tag(value)
    where snapshot_source.snapshot_id = p_snapshot_id
      and paradigm.pos = 'noun'
      and headword.normalized_lemma = lower(btrim(p_lemma))
  )
  select coalesce(
    array_agg(article order by case article
      when 'en' then 1 when 'ei' then 2 when 'et' then 3 else 4 end)
      filter (where article is not null),
    '{}'::text[]
  )
  from source_articles;
$function$
