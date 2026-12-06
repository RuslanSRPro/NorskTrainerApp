-- live definition (pg_get_functiondef), overloads: 1

-- args: p_topic_code text
CREATE OR REPLACE FUNCTION public.pedagogical_topic_ref_v1(p_topic_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce((
  select jsonb_build_object(
    'topic_id',t.id,
    'topic_code',t.code,
    'knowledge_type',t.knowledge_type,
    'nrg_section_code',t.nrg_section_code,
    'title_no',t.title_no,
    'title_en',t.title_en,
    'title_ru',t.title_ru,
    'title_uk',null,
    'description',t.description,
    'localization_status',jsonb_build_object(
      'no',case when t.title_no is null then 'missing' else 'available' end,
      'en',case when t.title_en is null then 'missing' else 'available' end,
      'ru',case when t.title_ru is null then 'missing' else 'available' end,
      'uk','missing'
    )
  ) from public.grammar_topics t where t.code=p_topic_code and t.is_active limit 1
),'{}'::jsonb);
$function$
