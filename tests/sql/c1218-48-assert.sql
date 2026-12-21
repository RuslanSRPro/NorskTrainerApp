-- C-1218-48: expected basis entry / shown text per card; prints PASS or FAIL per check
with ids as (select array_agg(id) a from public.lexemes),
b as (select * from public.d10_card_translation_basis_v1((select a from ids))),
c as (select * from public.get_canonical_lexeme_translations_v1((select a from ids))),
exp(lemma, lang, entry, src, shown) as (values
 ('alvorlig','uk','70','lexin','серйозний'),
 ('uttrykk','uk','202','lexin','т'),
 ('homograf','uk','303','lexin','т'),
 ('homograf','en','302','lexin','x'),
 ('manuell','uk',null,'manual_verified','ручний, лексин'),
 ('jevn','uk','36219','lexin','рівний, рівномірний'))
select case when b.entry_id is not distinct from e.entry and b.source = e.src and c.translation = e.shown then 'PASS' else 'FAIL' end
  || ' ' || e.lemma || ' ' || e.lang || ': basis ' || coalesce(b.entry_id,'-') || '/' || coalesce(b.source,'-') || ', shown ' || coalesce(c.translation,'-')
from exp e join public.lexemes l on l.lemma = e.lemma
left join b on b.lexeme_id = l.id and b.language_code = e.lang
left join c on c.lexeme_id = l.id and c.language_code = e.lang
order by 1 desc, e.lemma, e.lang;
