-- C-1218-12: новая независимая выборка для проверки примеров по звеньям. Только чтение.
-- Порядок случайный, но повторяемый. Слова прошлых разборов исключены.
-- C = перевод примера Lexin (26 + запас 14), A = перевод и пример карточки (14 + запас 8),
-- R = baute, gøyal, rangle на точных рабочих входных данных.
with seen(w) as (select unnest(string_to_array('anmodning,arbeidsplass,avbilde,avlyse,avmerke,baute,bekoste,beseire,bistand,blande,bli,bytte,deadline,dekorasjon,donasjon,drue,dugnad,døpenavn,eksistens,feiende,forekommende,forkomme,fornøyd,forsyne,forutse,framlegg,friskhet,få,gjengivelse,gjennomskue,godt,gulvflis,gutt,hastig,hellig,hende,holdt,innby,kjønnscelle,kringkaste,motivere,motmæle,omhyggelig,overbevisning,passé,problemfylt,ramme,satt,skarp,skrive,slitsom,spore,stagvende,stanse,sval,så,tilfreds,tro,tykk,ufyselig,urokkelig,utføre,varighet,yte,åndsfraværende,ærlig,gape,rangle,krøtter,lysskjær,burde,styring,trykke,servering,gøyal,flamme,grøsse,fullføre,tiltro,fryse,gøy,måpe,førende,foreta,munter,ildtunge,uvillig,kjæreste,skifte,klukke,tørst,morsom,motvillig,kjøkkenbord,synssans,mette,landskap,gratis,bite,ny,rask,rive,brå,praktisere,bry,stevne,være', ','))),
x as (select distinct on (l.id) 'C' as s, l.id as lexeme_id, l.lemma, l.pos, e.enrichment_evidence#>'{ai_translation,review,approved_proposal}' as p
  from public.entity_examples e join public.lexemes l on l.id = e.lexeme_id
  where e.enrichment_evidence#>'{ai_translation,review,approved_proposal}' is not null and l.lemma not in (select w from seen)
  order by l.id, e.id),
t as (select distinct on (l.id) case when l.lemma in ('baute', 'gøyal', 'rangle') then 'R' else 'A' end as s, l.id as lexeme_id, l.lemma, l.pos, e.enrichment_evidence#>'{review,approved_proposal}' as p
  from public.entity_translations e join public.lexemes l on l.id = e.lexeme_id
  where e.language_code = 'uk' and e.enrichment_evidence#>'{review,approved_proposal,missing}' ? 'example'
    and jsonb_array_length(case when jsonb_typeof(e.enrichment_evidence#>'{review,approved_proposal,answer,example_highlights_nb}') = 'array' then e.enrichment_evidence#>'{review,approved_proposal,answer,example_highlights_nb}' else '[]' end) > 0
    and (l.lemma in ('baute', 'gøyal', 'rangle') or l.lemma not in (select w from seen))
  order by l.id, e.translation_rank nulls last, e.id),
n as (select u.*, row_number() over (partition by s order by md5(lemma || pos || 'C-1218-12'), lexeme_id) as k
      from (select * from x union all select * from t) u),
pick as materialized (select * from n where k <= case s when 'C' then 40 when 'A' then 22 else 5 end),
ids as materialized (select array_agg(distinct lexeme_id) as a from pick),
b as materialized (select v.* from ids, public.d10_card_translation_basis_v1(ids.a) v)
select s, k, lexeme_id, lemma, pos,
  (select value from b where b.lexeme_id = pick.lexeme_id and language_code = 'uk' limit 1) as card_uk,
  (select value from b where b.lexeme_id = pick.lexeme_id and language_code = 'en' limit 1) as card_en,
  p::text as proposal
from pick order by s, k;
