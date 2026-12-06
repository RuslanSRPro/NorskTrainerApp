-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pos text
CREATE OR REPLACE FUNCTION private.d10_base_pos_v1(p_pos text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case
    when v is null or v = '' then null
    when v in ('noun','substantiv','subst') then 'noun'
    when v = 'verb' then 'verb'
    when v in ('adjective','adjektiv','adj') then 'adjective'
    when v in ('adverb','adv') then 'adverb'
    when v in ('preposition','preposisjon','prep') then 'preposition'
    when v in ('pronoun','pronomen','pron') then 'pronoun'
    when v in ('conjunction','konjunksjon','konj') then 'conjunction'
    when v in ('subjunction','subjunksjon','subj') then 'subjunction'
    when v in ('interjection','interjeksjon','interj') then 'interjection'
    when v in ('determiner','determinativ','det') then 'determiner'
    when v in ('numeral','tallord','number') then 'numeral'
    when v in ('proper_noun','proper noun','egennavn') then 'proper_noun'
    else null end
  from (select coalesce(nullif(split_part(lower(btrim(p_pos)), '_', 1), ''), lower(btrim(p_pos))) as v) x
$function$
