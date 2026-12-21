-- C-1218-53: PASS / FAIL per scenario; GAP = the target the code of 30ed511 does not meet yet
with ids as (select array_agg(id) a from public.lexemes),
c as (select * from public.get_canonical_lexeme_translations_v1((select a from ids))),
r as (select * from private.d10_card_display_rows_v1((select a from ids))),
b as (select * from public.d10_card_translation_basis_v1((select a from ids))),
chk(name, ok, got) as (
  select 'kept (15) likefram1: AI English approved without its sense is not shown', not exists(select 1 from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='likefram1' and c.language_code='en'),
         (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='likefram1' and c.language_code='en')
  union all
  select '(16, B2; GAP on 30ed511) likefram2: AI English approved for the current sense is shown when the dictionary English is of another sense',
         exists(select 1 from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='likefram2' and c.language_code='en' and c.translation='straightforward'),
         (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='likefram2' and c.language_code='en')
  union all
  select 'kept (17) tre: three shown rows, the basis is the first',
         (select count(*) from r join public.lexemes l on l.id=r.lexeme_id where l.lemma='tre' and r.language_code='uk') = 3
         and (select b.value from b join public.lexemes l on l.id=b.lexeme_id where l.lemma='tre' and b.language_code='uk') = 'один',
         (select string_agg(r.translation||'#'||r.display_rank, ', ' order by r.display_rank) from r join public.lexemes l on l.id=r.lexeme_id where l.lemma='tre' and r.language_code='uk')
  union all
  select 'kept (neg) AI English names another sense -> hidden', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg14' and c.language_code='en') is null, (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg14' and c.language_code='en')
  union all
  select 'kept (neg) Ukrainian changed after approval -> hidden', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg15' and c.language_code='en') is null, (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg15' and c.language_code='en')
  union all
  select 'kept (neg) no review status -> hidden', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg16' and c.language_code='en') is null, (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg16' and c.language_code='en')
  union all
  select 'kept (neg) refused -> hidden', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg17' and c.language_code='en') is null, (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg17' and c.language_code='en')
  union all
  select 'kept no dictionary English: AI English without sense shown', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg18' and c.language_code='en') = 'straightforward', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg18' and c.language_code='en')
  union all
  select 'kept shown Lexin English wins over a confirmed AI English', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg19' and c.language_code='en') = 'frank', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg19' and c.language_code='en')
  union all
  select 'kept (neg) the row English is not the approved English -> hidden', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg20' and c.language_code='en') is null, (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg20' and c.language_code='en')
  union all
  select 'kept (neg) today''s Ukrainian approved with another English -> hidden', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg21' and c.language_code='en') is null, (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='neg21' and c.language_code='en')
  union all
  select '(pair) this English approved with today''s Ukrainian, second pair -> shown', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='pos22' and c.language_code='en') = 'straightforward', (select string_agg(c.translation,'|') from c join public.lexemes l on l.id=c.lexeme_id where l.lemma='pos22' and c.language_code='en'))
select case when ok then 'PASS ' else 'FAIL ' end || name || coalesce(' -> '||got,' -> (none)') from chk order by 1 desc;
