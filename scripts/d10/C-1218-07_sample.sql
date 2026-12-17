-- C-1218-07: независимая выборка для сравнения проверяющих слов. Только чтение.
-- Порядок случайный, но повторяемый (md5 с постоянной меткой). Слова прошлых разборов исключены.
-- A = перевод одобрен Gemini, B = перевод одобрен gpt-6-luna, C = перевод ИИ примера Lexin.
-- Берём 24 + 8 + 18 = 50 карточек, остальные строки - запас на замену по порядку.
with seen(w) as (select unnest(string_to_array('gape,rangle,krøtter,lysskjær,burde,styring,trykke,servering,gøyal,flamme,grøsse,fullføre,tiltro,fryse,gøy,måpe,førende,foreta,munter,ildtunge,uvillig,kjæreste,skifte,klukke,tørst,morsom,motvillig,kjøkkenbord,synssans,mette,landskap,gratis,bite,ny,rask,rive,brå,praktisere,bry,stevne', ','))),
t as (
  select distinct on (l.id) case when e.enrichment_evidence#>>'{review,model}' = 'gpt-6-luna' then 'B' else 'A' end as s,
         l.id as lexeme_id, l.lemma, l.pos, e.enrichment_evidence#>'{review,approved_proposal}' as p
  from public.entity_translations e join public.lexemes l on l.id = e.lexeme_id
  where e.language_code = 'uk' and e.enrichment_evidence#>'{review,approved_proposal}' is not null
    and e.enrichment_evidence#>>'{review,rules}' is null and l.lemma not in (select w from seen)
  order by l.id, e.translation_rank nulls last, e.id),
x as (
  select distinct on (l.id) 'C' as s, l.id as lexeme_id, l.lemma, l.pos,
         e.enrichment_evidence#>'{ai_translation,review,approved_proposal}' as p
  from public.entity_examples e join public.lexemes l on l.id = e.lexeme_id
  where e.enrichment_evidence#>'{ai_translation,review,approved_proposal}' is not null and l.lemma not in (select w from seen)
  order by l.id, e.id),
n as (select u.*, row_number() over (partition by s order by md5(lemma || pos || 'C-1218-07'), lexeme_id) as k
      from (select * from t union all select * from x) u)
select s, k, lexeme_id, lemma, pos, p::text as proposal
from n where k <= case s when 'A' then 36 when 'B' then 12 else 27 end
order by s, k;
