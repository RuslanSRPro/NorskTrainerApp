\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(c,false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
-- helpers
create or replace function pg_temp.card(id uuid, lemma text, pos text default 'verb') returns uuid language sql as $$ insert into public.lexemes values (id, lemma, pos) returning id $$;
create or replace function pg_temp.ai(card uuid, lang text, rank int, val text, ref text, status text default 'accepted', dict text default 'bm') returns uuid language sql as $$
  insert into public.entity_translations(lexeme_id, language_code, translation, source, translation_rank, enrichment_evidence)
  values (card, lang, val, 'ai_fallback', rank, jsonb_build_object('sense_ref', ref, 'review', jsonb_build_object('status', status), 'content_binding', jsonb_build_object('dictionary', dict))) returning id $$;
-- the review approved the translations of a card together (one answer lists all of them)
create or replace function pg_temp.joint(card uuid) returns void language sql as $$
  update public.entity_translations t set enrichment_evidence = jsonb_set(t.enrichment_evidence, '{review,approved_proposal}', jsonb_build_object('answer', jsonb_build_object(
    'translation_ua', (select jsonb_agg(u.translation order by u.translation_rank) from public.entity_translations u where u.lexeme_id = card and u.language_code = 'uk' and u.source = 'ai_fallback'),
    'sense_refs', (select jsonb_agg(u.enrichment_evidence->>'sense_ref' order by u.translation_rank) from public.entity_translations u where u.lexeme_id = card and u.language_code = 'uk' and u.source = 'ai_fallback'))))
  where t.lexeme_id = card and t.source = 'ai_fallback' $$;
create or replace function pg_temp.lx(card uuid, lang text, entry int, val text, sense_rank int default 1, entry_order int default 1) returns uuid language sql as $$
  insert into public.entity_translations(lexeme_id, language_code, translation, source, source_entry_id, sense_rank, entry_order, translation_rank)
  values (card, lang, val, 'lexin', entry, sense_rank, entry_order, sense_rank) returning id $$;
create or replace function pg_temp.check_for(skey text, uk text, nb text, tr text) returns jsonb language sql as $$
  select jsonb_build_object('card_sense_checks', jsonb_build_object(skey, jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'card_translation',uk,'example_nb',nb,'translation_uk',tr))) $$;
create or replace function pg_temp.senses(card uuid) returns table(p int, st text, k text, uk text, en text, ex text) language sql as $$
  select sense_position, state, sense_key, translation_uk, translation_en, example_text from private.d10_card_senses_v1(array[card]) order by sense_position nulls last, translation_uk $$;

begin;
-- 19, 20, 31: the key
select pg_temp.ok(private.d10_sense_key_v1('14021:3','bm') = 'ob:bm:14021:3', '19 old reference with its proven dictionary');
select pg_temp.ok(private.d10_sense_key_v1('14021:3', null) is null, '19 without a proven dictionary: no key, nothing is guessed');
select pg_temp.ok(private.d10_sense_key_v1('14021:3','nn') <> private.d10_sense_key_v1('14021:3','bm'), '20 the same numbers in bm and nn are two senses');
select pg_temp.ok(private.d10_sense_key_v1('14021:3','bm') <> private.d10_sense_key_v1('18432:3','bm'), '11 the same definition number in two articles are two senses');
select pg_temp.ok(private.d10_sense_key_v1('14021', 'bm') is null, '31 an article without a sense is no sense');
select pg_temp.ok(private.d10_sense_key_v1('52906219', null) is null and private.d10_sense_key_v1('52906219', null, 'lexin') = 'lx:52906219', '32 a bare number is a sense only with its source');
select pg_temp.ok(private.d10_sense_key_v1('lexin-idiom:5', null) is null, 'a Lexin idiom has no id of its own');
select pg_temp.ok(private.d10_sense_key_v1('ordbokene:102374:869a3079', null) = 'obx:102374:869a3079' and private.d10_sense_key_v1('lexin:10352') = 'lx:10352', 'expression sections and Lexin entries keep their own reference');
rollback;

begin;
-- 1, 27: kalles - two AI senses; the second has no example yet: visible to the worker, not to the screen
select pg_temp.card('11111111-0000-0000-0000-000000000001','kalles');
select pg_temp.ai('11111111-0000-0000-0000-000000000001','uk',1,'бути викликаним','1000:2');
select pg_temp.ai('11111111-0000-0000-0000-000000000001','uk',2,'називатися','1000:5');
select pg_temp.ai('11111111-0000-0000-0000-000000000001','en',1,'be summoned','1000:2');
select pg_temp.joint('11111111-0000-0000-0000-000000000001');
select pg_temp.ok((select count(*) from pg_temp.senses('11111111-0000-0000-0000-000000000001')) = 2, '1 two confirmed senses');
select pg_temp.ok((select st from pg_temp.senses('11111111-0000-0000-0000-000000000001') where p = 2) = 'needs_example', '27 the second without its example waits for one (worker)');
select pg_temp.ok((select count(*) from public.get_card_senses_v1(array['11111111-0000-0000-0000-000000000001'::uuid])) = 1, '27 ... and is not on the screen');
select pg_temp.ok((select en from pg_temp.senses('11111111-0000-0000-0000-000000000001') where p = 2) is null, '17 no English of its own: the English of sense 1 is not used');
-- 6: the example of sense 1 (an accepted AI example of «бути викликаним») is not given to sense 2
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('11111111-0000-0000-0000-000000000001','Han ble kalt inn til sjefen.','Його викликали до начальника.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('1000:2'), 'translation_ua', jsonb_build_array('бути викликаним'), 'example_nb','Han ble kalt inn til sjefen.','example_translation_ua','Його викликали до начальника.')))));
select pg_temp.ok((select ex from pg_temp.senses('11111111-0000-0000-0000-000000000001') where p = 2) is null, '6 the example of another sense is never substituted');
-- the own AI example of sense 2 makes it ready
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('11111111-0000-0000-0000-000000000001','Byen kalles «Nordens Paris».','Місто називається «Паризьким Півночі».','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('1000:5'), 'translation_ua', jsonb_build_array('називатися'), 'example_nb','Byen kalles «Nordens Paris».','example_translation_ua','Місто називається «Паризьким Півночі».')))));
select pg_temp.ok((select st||'|'||ex from pg_temp.senses('11111111-0000-0000-0000-000000000001') where p = 2) = 'ready|Byen kalles «Nordens Paris».', '1 sense 2 is ready with its own example');
select pg_temp.ok((select count(*) from public.get_card_senses_v1(array['11111111-0000-0000-0000-000000000001'::uuid])) = 2, '1 the screen gets both');
-- 2: the order of the translations changes - every example stays with its sense
update public.entity_translations set translation_rank = 3 - translation_rank where lexeme_id = '11111111-0000-0000-0000-000000000001' and language_code = 'uk';
select pg_temp.joint('11111111-0000-0000-0000-000000000001');
select pg_temp.ok((select string_agg(uk||'='||coalesce(ex,'-'), ' ; ' order by uk) from pg_temp.senses('11111111-0000-0000-0000-000000000001') where st <> 'unbound')
  = 'бути викликаним=Han ble kalt inn til sjefen. ; називатися=Byen kalles «Nordens Paris».', '2 after a new order every example stays with its sense (A-A, B-B)');
select pg_temp.ok((select uk from pg_temp.senses('11111111-0000-0000-0000-000000000001') where p = 1) = 'називатися', '2 position 1 follows the translation the card shows first');
select pg_temp.ok(not exists (select 1 from pg_temp.senses('11111111-0000-0000-0000-000000000001') where uk = 'бути викликаним' and ex = 'Byen kalles «Nordens Paris».'), '2 never B with the example of A');
rollback;

begin;
-- 9 10 12: Lexin entries are no positions until the user decides; AI rows do not join a dictionary card
select pg_temp.card('22222222-0000-0000-0000-000000000001','glemme');
select pg_temp.lx('22222222-0000-0000-0000-000000000001','uk',1547,'забути',1,0);
select pg_temp.lx('22222222-0000-0000-0000-000000000001','uk',1548,'забувати',1,1);
select pg_temp.lx('22222222-0000-0000-0000-000000000001','uk',1549,'загубити',1,2);
select pg_temp.ai('22222222-0000-0000-0000-000000000001','uk',2,'одержати','1000:7');
select pg_temp.ok((select count(*) from pg_temp.senses('22222222-0000-0000-0000-000000000001')) = 1, '9 10 12 a Lexin card keeps one position (a decision of the user); the AI row does not add one');
rollback;

begin;
-- 10: the aspect partner of sense 1 with another key is no +1; 29 30 7 8: verdicts per sense
select pg_temp.card('55555555-0000-0000-0000-000000000001','glemme');
select pg_temp.ai('55555555-0000-0000-0000-000000000001','uk',1,'забути','1000:2');
select pg_temp.ai('55555555-0000-0000-0000-000000000001','uk',2,'забувати','1000:3');
select pg_temp.joint('55555555-0000-0000-0000-000000000001');
select pg_temp.ok((select st from pg_temp.senses('55555555-0000-0000-0000-000000000001') where p = 2) = 'needs_review', '10 an unlisted pair of the same stem (забути / забувати) is not removed silently: judged first, no +1 until then');
update public.entity_translations set translation = 'залишити' where lexeme_id = '55555555-0000-0000-0000-000000000001' and translation_rank = 2;
select pg_temp.joint('55555555-0000-0000-0000-000000000001');
select pg_temp.ai('55555555-0000-0000-0000-000000000001','en',2,'leave behind','1000:3');
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, source_entry_id) values ('55555555-0000-0000-0000-000000000001','Jeg glemte paraplyen på bussen.','Я залишив парасольку в автобусі.','lexin',1548);
select pg_temp.ok((select st||'|'||en from pg_temp.senses('55555555-0000-0000-0000-000000000001') where p = 2) = 'needs_example|leave behind', 'a Lexin pair is not the example of a sense until it is checked for that sense; the English is its own');
update public.entity_examples set enrichment_evidence = pg_temp.check_for('ob:bm:1000:3','залишити','Jeg glemte paraplyen på bussen.','Я залишив парасольку в автобусі.') where source_entry_id = 1548;
select pg_temp.ok((select st from pg_temp.senses('55555555-0000-0000-0000-000000000001') where p = 2) = 'ready', '21 checked under the key of the sense, the Lexin pair is its example');
update public.entity_examples set enrichment_evidence = enrichment_evidence || jsonb_build_object('card_sense_checks', enrichment_evidence->'card_sense_checks' || jsonb_build_object('ob:bm:1000:2', jsonb_build_object('status','refused'))) where source_entry_id = 1548;
select pg_temp.ok((select st from pg_temp.senses('55555555-0000-0000-0000-000000000001') where p = 2) = 'ready', '29 30 the refusal for sense 1 leaves the verdict for sense 2');
update public.entity_examples set enrichment_evidence = jsonb_set(enrichment_evidence, '{card_sense_checks,ob:bm:1000:3,rules}', '"C-0000-00"') where source_entry_id = 1548;
select pg_temp.ok((select st from pg_temp.senses('55555555-0000-0000-0000-000000000001') where p = 2) = 'needs_check', '23 a verdict under other rules does not count (D127 per sense): the pair is checked again');
update public.entity_examples set enrichment_evidence = jsonb_set(enrichment_evidence, '{card_sense_checks,ob:bm:1000:3,rules}', to_jsonb(private.d10_content_rules_version_v1())) where source_entry_id = 1548;
update public.entity_translations set translation = 'лишити' where lexeme_id = '55555555-0000-0000-0000-000000000001' and translation_rank = 2 and language_code = 'uk';
select pg_temp.joint('55555555-0000-0000-0000-000000000001');
select pg_temp.ok((select st from pg_temp.senses('55555555-0000-0000-0000-000000000001') where p = 2) = 'needs_example', '7 8 a new translation of the sense needs its own check again');
rollback;

begin;
-- 14, 32: a confirmed second translation without a provable sense is kept for D119, never a position
select pg_temp.card('33333333-0000-0000-0000-000000000001','traust','adjective');
select pg_temp.ai('33333333-0000-0000-0000-000000000001','uk',1,'надійний','2000:2');
select pg_temp.ai('33333333-0000-0000-0000-000000000001','uk',2,'традиційний',null);
select pg_temp.ok((select string_agg(coalesce(p::text,'-')||st, ',' order by p nulls last) from pg_temp.senses('33333333-0000-0000-0000-000000000001')) = '1needs_example,-unbound', '14 32 no key is invented; the row stays listed for D119');
-- a refused AI translation is no sense
select pg_temp.ai('33333333-0000-0000-0000-000000000001','uk',3,'тривалий','2000:4','refused');
select pg_temp.ok((select count(*) from pg_temp.senses('33333333-0000-0000-0000-000000000001') where p is not null) = 1, 'a refused translation is not a sense');
-- the same key at rank 2 (a shade of sense 1) is no second position
select pg_temp.ai('33333333-0000-0000-0000-000000000001','uk',4,'певний','2000:2');
select pg_temp.ok((select count(*) from pg_temp.senses('33333333-0000-0000-0000-000000000001') where p is not null) = 1, '9 a variant of the same sense makes no +1');
rollback;

begin;
-- 24 25: position 1 is exactly what the old screen shows (translation and example)
select pg_temp.card('44444444-0000-0000-0000-000000000001','stemme');
select pg_temp.ai('44444444-0000-0000-0000-000000000001','uk',1,'голосувати','3000:2');
select pg_temp.ai('44444444-0000-0000-0000-000000000001','uk',2,'налаштовувати','3000:9');
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('44444444-0000-0000-0000-000000000001','Hun stemte ved valget.','Вона голосувала на виборах.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('3000:2'), 'translation_ua', jsonb_build_array('голосувати'), 'example_nb','Hun stemte ved valget.','example_translation_ua','Вона голосувала на виборах.')))));
select pg_temp.ok((select uk||'|'||coalesce(ex,'-') from pg_temp.senses('44444444-0000-0000-0000-000000000001') where p = 1)
  = (select split_part(c.translation, ', ', 1) from public.get_canonical_lexeme_translations_v1(array['44444444-0000-0000-0000-000000000001'::uuid]) c where c.language_code = 'uk')
    || '|' || coalesce((select x.example_text from public.get_lexeme360_examples_v1(array['44444444-0000-0000-0000-000000000001'::uuid]) x limit 1), '-'), '24 25 position 1 = the old translation and example');
select pg_temp.ok((select count(*) from public.get_lexeme360_examples_v1(array['44444444-0000-0000-0000-000000000001'::uuid]) x where x.example_text <> 'Hun stemte ved valget.') = 0, '24 the old example function shows no example of sense 2');
rollback;

begin;
-- review C-1218-17: an old approval of an AI example does not count; a refusal under the key wins; independence is tied to the first
select pg_temp.card('66666666-0000-0000-0000-000000000001','kalles');
select pg_temp.ai('66666666-0000-0000-0000-000000000001','uk',1,'бути викликаним','1000:2');
select pg_temp.ai('66666666-0000-0000-0000-000000000001','uk',2,'називатися','1000:5');
update public.entity_translations set enrichment_evidence = enrichment_evidence || jsonb_build_object('review', enrichment_evidence->'review' || jsonb_build_object('approved_proposal', jsonb_build_object('answer', jsonb_build_object('translation_ua', jsonb_build_array('бути викликаним','називатися'), 'sense_refs', jsonb_build_array('1000:2','1000:5'))))) where lexeme_id = '66666666-0000-0000-0000-000000000001';
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('66666666-0000-0000-0000-000000000001','Byen kalles Paris.','Місто називається Париж.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules','C-0000-00','approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('1000:5'), 'translation_ua', jsonb_build_array('називатися'), 'example_nb','Byen kalles Paris.','example_translation_ua','Місто називається Париж.')))));
select pg_temp.ok((select st from pg_temp.senses('66666666-0000-0000-0000-000000000001') where p = 2) = 'needs_check', 'R1 an AI example approved under old rules is not current (checked again)');
update public.entity_examples set enrichment_evidence = jsonb_set(enrichment_evidence, '{review,rules}', to_jsonb(private.d10_content_rules_version_v1())) where lexeme_id = '66666666-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('66666666-0000-0000-0000-000000000001') where p = 2) = 'ready', 'R1 the same example approved under the current rules counts');
update public.entity_examples set enrichment_evidence = enrichment_evidence || jsonb_build_object('card_sense_checks', jsonb_build_object('ob:bm:1000:5', jsonb_build_object('status','refused','rules',private.d10_content_rules_version_v1(),'card_translation','називатися','example_nb','Byen kalles Paris.','translation_uk','Місто називається Париж.'))) where lexeme_id = '66666666-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('66666666-0000-0000-0000-000000000001') where p = 2) = 'needs_example', 'R1 a refusal under the key of the sense wins over the old approval of the AI example');
-- R5 the first translation changed: the pair was judged with another first, its independence is not proven any more
update public.entity_translations set translation = 'мати дозвіл' where lexeme_id = '66666666-0000-0000-0000-000000000001' and translation_rank = 1;
select pg_temp.ok((select st from pg_temp.senses('66666666-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'R5 a new first sense: the second waits for a review of the pair, its example is not lost');
rollback;

begin;
-- R2 position 1: shown as today, but complete only with a key and an example
select pg_temp.card('77777777-0000-0000-0000-000000000001','traust','adjective');
select pg_temp.ai('77777777-0000-0000-0000-000000000001','uk',1,'надійний',null);
select pg_temp.ok((select st from pg_temp.senses('77777777-0000-0000-0000-000000000001') where p = 1) = 'shown_unbound', 'R2 no key: shown, not finished');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_ref}', '"2000:2"') where lexeme_id = '77777777-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('77777777-0000-0000-0000-000000000001') where p = 1) = 'needs_example', 'R2 no example: shown, the worker still makes one');
select pg_temp.ok((select count(*) from public.get_card_senses_v1(array['77777777-0000-0000-0000-000000000001'::uuid])) = 1, 'R2 the screen still shows position 1 as today');
rollback;

begin;
-- R4 rights: only signed-in users and the service read the senses; the inner function is the service's
select pg_temp.ok(not has_function_privilege('anon', 'public.get_card_senses_v1(uuid[])', 'execute'), 'R4 anon cannot call the new public function');
select pg_temp.ok(has_function_privilege('authenticated', 'public.get_card_senses_v1(uuid[])', 'execute'), 'R4 a signed-in user can');
select pg_temp.ok(not has_function_privilege('authenticated', 'private.d10_card_senses_v1(uuid[])', 'execute') and not has_function_privilege('anon', 'private.d10_card_senses_v1(uuid[])', 'execute'), 'R4 the inner function is not for users');
rollback;

begin;
-- review C-1218-18: the joint approval is tied to the keys, a refusal only counts while it is current, position 1 needs a current verdict
select pg_temp.card('88888888-0000-0000-0000-000000000001','kalles');
select pg_temp.ai('88888888-0000-0000-0000-000000000001','uk',1,'бути викликаним','1000:2');
select pg_temp.ai('88888888-0000-0000-0000-000000000001','uk',2,'називатися','1000:5');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{review,approved_proposal}', jsonb_build_object('context', jsonb_build_object('dictionary','bm'),
  'answer', jsonb_build_object('translation_ua', jsonb_build_array('бути викликаним','називатися'), 'sense_refs', jsonb_build_array('1000:2','1000:5')))) where lexeme_id = '88888888-0000-0000-0000-000000000001';
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('88888888-0000-0000-0000-000000000001','Byen kalles Paris.','Місто називається Париж.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('1000:5'), 'translation_ua', jsonb_build_array('називатися'), 'example_nb','Byen kalles Paris.','example_translation_ua','Місто називається Париж.')))));
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'ready', '42 judged together with the same keys: ready, whatever the order');
-- 36: the first keeps its text but now names another sense
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_ref}', '"1000:7"') where lexeme_id = '88888888-0000-0000-0000-000000000001' and translation_rank = 1;
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'needs_review', '36 the first sense changed its key with the same text: the pair is judged again');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_ref}', '"1000:2"') where lexeme_id = '88888888-0000-0000-0000-000000000001' and translation_rank = 1;
-- 37: the second keeps its text but now names another sense
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_ref}', '"1000:9"') where lexeme_id = '88888888-0000-0000-0000-000000000001' and translation_rank = 2;
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where k = 'ob:bm:1000:9') = 'needs_review', '37 the second changed its key with the same text: judged again, its old example is not taken');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_ref}', '"1000:5"') where lexeme_id = '88888888-0000-0000-0000-000000000001' and translation_rank = 2;
-- 39 40: a refusal counts only for the same rules, translation and pair
update public.entity_examples set enrichment_evidence = enrichment_evidence || jsonb_build_object('card_sense_checks', jsonb_build_object('ob:bm:1000:5', jsonb_build_object('status','refused','rules',private.d10_content_rules_version_v1(),'card_translation','називатися','example_nb','Byen kalles Paris.','translation_uk','Місто називається Парижем.'))) where lexeme_id = '88888888-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'ready', '39 a refusal of an earlier translation of the sentence does not block the new approved one');
update public.entity_examples set enrichment_evidence = jsonb_set(enrichment_evidence, '{card_sense_checks,ob:bm:1000:5,translation_uk}', '"Місто називається Париж."') where lexeme_id = '88888888-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'needs_example', 'a current refusal of exactly this pair wins');
update public.entity_examples set enrichment_evidence = jsonb_set(enrichment_evidence, '{card_sense_checks,ob:bm:1000:5,rules}', '"C-0000-00"') where lexeme_id = '88888888-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'ready', '40 a refusal under other rules is not current');
update public.entity_examples set enrichment_evidence = jsonb_set(jsonb_set(enrichment_evidence, '{card_sense_checks,ob:bm:1000:5,rules}', to_jsonb(private.d10_content_rules_version_v1())), '{card_sense_checks,ob:bm:1000:5,card_translation}', '"зватися"') where lexeme_id = '88888888-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'ready', 'a refusal for another translation of the card is not current');
-- 43: an example approved under old rules is checked again, not replaced (needs_check, its id given)
update public.entity_examples set enrichment_evidence = jsonb_set(enrichment_evidence - 'card_sense_checks', '{review,rules}', '"C-0000-00"') where lexeme_id = '88888888-0000-0000-0000-000000000001';
select pg_temp.ok((select st||'|'||coalesce(ex,'-') from pg_temp.senses('88888888-0000-0000-0000-000000000001') where p = 2) = 'needs_check|Byen kalles Paris.', '43 the existing example without a current verdict is checked again, nothing is generated');
rollback;

begin;
-- 38: the first has no key; an old joint approval of the second proves nothing
select pg_temp.card('99999999-0000-0000-0000-000000000001','kalles');
select pg_temp.ai('99999999-0000-0000-0000-000000000001','uk',1,'бути викликаним',null);
select pg_temp.ai('99999999-0000-0000-0000-000000000001','uk',2,'називатися','1000:5');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{review,approved_proposal}', jsonb_build_object('context', jsonb_build_object('dictionary','bm'),
  'answer', jsonb_build_object('translation_ua', jsonb_build_array('бути викликаним','називатися'), 'sense_refs', jsonb_build_array(null,'1000:5')))) where lexeme_id = '99999999-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('99999999-0000-0000-0000-000000000001') where p = 2) = 'needs_review', '38 the first has no key: the second waits for a review');
-- 41: position 1 shows an AI example approved under old rules: shown as today, the worker checks it again
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('99999999-0000-0000-0000-000000000001','Han ble kalt inn.','Його викликали.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('1000:2'), 'translation_ua', jsonb_build_array('бути викликаним'), 'example_nb','Han ble kalt inn.','example_translation_ua','Його викликали.')))));
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_ref}', '"1000:2"') where lexeme_id = '99999999-0000-0000-0000-000000000001' and translation_rank = 1;
select pg_temp.ok((select st||'|'||coalesce(ex,'-') from pg_temp.senses('99999999-0000-0000-0000-000000000001') where p = 1) = 'needs_check|Han ble kalt inn.', '41 position 1: the example is shown as today but its verdict is not current - checked, not replaced');
select pg_temp.ok((select ex from public.get_card_senses_v1(array['99999999-0000-0000-0000-000000000001'::uuid]) s(a,b,c,d,e,f,ex,g,h) where b = 1) = 'Han ble kalt inn.', '41 the screen still shows it');
rollback;

begin;
-- review C-1218-19: no silent exclusion by stem; a current refusal also holds for position 1; the same word is kept as a binding
select pg_temp.card('aaaaaaaa-0000-0000-0000-000000000001','lære');
select pg_temp.ai('aaaaaaaa-0000-0000-0000-000000000001','uk',1,'вчити','4000:2');
select pg_temp.ai('aaaaaaaa-0000-0000-0000-000000000001','uk',2,'вчитися','4000:3');
select pg_temp.joint('aaaaaaaa-0000-0000-0000-000000000001');
select pg_temp.ok((select count(*) from pg_temp.senses('aaaaaaaa-0000-0000-0000-000000000001') where p is not null) = 2, 'S1 teach / learn (вчити / вчитися): the same stem never removes a confirmed sense');
rollback;

begin;
select pg_temp.card('bbbbbbbb-0000-0000-0000-000000000001','nøkkel','noun');
select pg_temp.ai('bbbbbbbb-0000-0000-0000-000000000001','uk',1,'ключ','4100:2');
select pg_temp.ai('bbbbbbbb-0000-0000-0000-000000000001','uk',2,'ключ','4100:5');
select pg_temp.joint('bbbbbbbb-0000-0000-0000-000000000001');
select pg_temp.ok((select count(*) from pg_temp.senses('bbbbbbbb-0000-0000-0000-000000000001') where p is not null) = 1
  and (select count(*) from pg_temp.senses('bbbbbbbb-0000-0000-0000-000000000001') where st = 'same_word') = 1, 'S4 the same Ukrainian word: one visible position, the second binding is kept (same_word)');
rollback;

begin;
select pg_temp.card('cccccccc-0000-0000-0000-000000000001','glemme');
select pg_temp.ai('cccccccc-0000-0000-0000-000000000001','uk',1,'забути','4200:2');
select pg_temp.ai('cccccccc-0000-0000-0000-000000000001','uk',2,'забувати','4200:3');
select pg_temp.joint('cccccccc-0000-0000-0000-000000000001');
insert into public.translation_aspect_priority values ('забувати','забути','test');
select pg_temp.ok((select count(*) from pg_temp.senses('cccccccc-0000-0000-0000-000000000001') where p is not null) = 1, 'S1 a listed aspect pair stays one position');
delete from public.translation_aspect_priority where note = 'test';
select pg_temp.ok((select st from pg_temp.senses('cccccccc-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'S1 the same stem without a listed pair: not removed, judged (needs_review)');
rollback;

begin;
-- S2 position 1: a current refusal under its key wins over an approval of the old kind
select pg_temp.card('dddddddd-0000-0000-0000-000000000001','kalles');
select pg_temp.ai('dddddddd-0000-0000-0000-000000000001','uk',1,'бути викликаним','1000:2');
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('dddddddd-0000-0000-0000-000000000001','Han ble kalt inn.','Його викликали.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('1000:2'), 'translation_ua', jsonb_build_array('бути викликаним'), 'example_nb','Han ble kalt inn.','example_translation_ua','Його викликали.')))));
select pg_temp.ok((select st from pg_temp.senses('dddddddd-0000-0000-0000-000000000001') where p = 1) = 'ready', 'S2 approved under the current rules: ready');
update public.entity_examples set enrichment_evidence = enrichment_evidence || jsonb_build_object('card_sense_checks', jsonb_build_object('ob:bm:1000:2', jsonb_build_object('status','refused','rules',private.d10_content_rules_version_v1(),'card_translation','бути викликаним','example_nb','Han ble kalt inn.','translation_uk','Його викликали.'))) where lexeme_id = 'dddddddd-0000-0000-0000-000000000001';
select pg_temp.ok((select st from pg_temp.senses('dddddddd-0000-0000-0000-000000000001') where p = 1) = 'needs_example', 'S2 a current refusal of this pair for the first sense wins');
rollback;

begin;
-- review C-1218-20: the full life of a sense of the same stem - judged, its example, ready, and ready again without a new call
select pg_temp.card('eeeeeeee-0000-0000-0000-000000000001','lære');
select pg_temp.ai('eeeeeeee-0000-0000-0000-000000000001','uk',1,'вчити','4000:2');
select pg_temp.ai('eeeeeeee-0000-0000-0000-000000000001','uk',2,'вчитися','4000:3');
select pg_temp.joint('eeeeeeee-0000-0000-0000-000000000001');
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'L1 the same stem, not yet judged: needs_review');
-- the review of the pair (a2 writes it on the row of the sense): independent of the current first sense
update public.entity_translations set enrichment_evidence = enrichment_evidence || jsonb_build_object('sense_pair_check', jsonb_build_object('status','independent','rules',private.d10_content_rules_version_v1(),
  'first_key','ob:bm:4000:2','first_value','вчити','key','ob:bm:4000:3','value','вчитися')) where lexeme_id = 'eeeeeeee-0000-0000-0000-000000000001' and translation_rank = 2;
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where p = 2) = 'needs_example', 'L2 judged independent: leaves needs_review, now waits for its example');
insert into public.entity_examples(lexeme_id, example_text, translation_uk, source, enrichment_evidence) values ('eeeeeeee-0000-0000-0000-000000000001','Hun lærer norsk.','Вона вчиться норвезької.','ai_fallback',
  jsonb_build_object('review', jsonb_build_object('status','accepted','rules',private.d10_content_rules_version_v1(),'approved_proposal', jsonb_build_object('context', jsonb_build_object('dictionary','bm'), 'answer', jsonb_build_object('sense_refs', jsonb_build_array('4000:3'), 'translation_ua', jsonb_build_array('вчитися'), 'example_nb','Hun lærer norsk.','example_translation_ua','Вона вчиться норвезької.')))));
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where p = 2) = 'ready', 'L3 its own example: ready');
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where p = 2) = 'ready', 'L4 read again with nothing changed: still ready (nothing to pay for)');
-- the first sense changes: the old verdict on the pair is not current any more
update public.entity_translations set translation = 'навчати' where lexeme_id = 'eeeeeeee-0000-0000-0000-000000000001' and translation_rank = 1;
select pg_temp.joint('eeeeeeee-0000-0000-0000-000000000001');
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where p = 2) = 'ready', 'L5 a new first word of another stem: the joint approval with it is enough');
update public.entity_translations set translation = 'вчити' where lexeme_id = 'eeeeeeee-0000-0000-0000-000000000001' and translation_rank = 1;
select pg_temp.joint('eeeeeeee-0000-0000-0000-000000000001');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_pair_check,rules}', '"C-0000-00"') where lexeme_id = 'eeeeeeee-0000-0000-0000-000000000001' and translation_rank = 2;
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'L6 a verdict on the pair under other rules is not current');
-- a verdict «the same sense»: no visible position, the binding stays
update public.entity_translations set enrichment_evidence = enrichment_evidence || jsonb_build_object('sense_pair_check', jsonb_build_object('status','same','rules',private.d10_content_rules_version_v1(),
  'first_key','ob:bm:4000:2','first_value','вчити','key','ob:bm:4000:3','value','вчитися')) where lexeme_id = 'eeeeeeee-0000-0000-0000-000000000001' and translation_rank = 2;
select pg_temp.ok((select st from pg_temp.senses('eeeeeeee-0000-0000-0000-000000000001') where uk = 'вчитися') = 'same_word', 'L7 judged the same sense: no +1, the binding stays');
select pg_temp.ok((select count(*) from public.get_card_senses_v1(array['eeeeeeee-0000-0000-0000-000000000001'::uuid])) = 1, 'L7 the screen shows one position');
rollback;

begin;
-- a2.1: a verdict on the pair holds after the two senses change places; a verdict that is not current any more (other rules) asks again, whatever the stems
select pg_temp.card('f1f1f1f1-0000-0000-0000-000000000001','lære');
select pg_temp.ai('f1f1f1f1-0000-0000-0000-000000000001','uk',1,'вчити','4000:2');
select pg_temp.ai('f1f1f1f1-0000-0000-0000-000000000001','uk',2,'вчитися','4000:3');
select pg_temp.joint('f1f1f1f1-0000-0000-0000-000000000001');
update public.entity_translations set enrichment_evidence = enrichment_evidence || jsonb_build_object('sense_pair_check', jsonb_build_object('status','independent','rules',private.d10_content_rules_version_v1(),
  'first_key','ob:bm:4000:2','first_value','вчити','key','ob:bm:4000:3','value','вчитися')) where lexeme_id = 'f1f1f1f1-0000-0000-0000-000000000001' and translation_rank = 2;
update public.entity_translations set translation_rank = 3 - translation_rank where lexeme_id = 'f1f1f1f1-0000-0000-0000-000000000001' and language_code = 'uk';
select pg_temp.joint('f1f1f1f1-0000-0000-0000-000000000001');
select pg_temp.ok((select st from pg_temp.senses('f1f1f1f1-0000-0000-0000-000000000001') where p = 2) = 'needs_example', 'P1 independent: after the senses change places the verdict still holds (no new call)');
update public.entity_translations set enrichment_evidence = jsonb_set(enrichment_evidence, '{sense_pair_check,status}', '"same"') where lexeme_id = 'f1f1f1f1-0000-0000-0000-000000000001' and enrichment_evidence ? 'sense_pair_check';
select pg_temp.ok((select st from pg_temp.senses('f1f1f1f1-0000-0000-0000-000000000001') where uk = 'вчити') = 'same_word', 'P2 same: after the senses change places still one position');
rollback;

begin;
select pg_temp.card('f2f2f2f2-0000-0000-0000-000000000001','motta');
select pg_temp.ai('f2f2f2f2-0000-0000-0000-000000000001','uk',1,'отримувати','4300:2');
select pg_temp.ai('f2f2f2f2-0000-0000-0000-000000000001','uk',2,'одержувати','4300:3');
select pg_temp.joint('f2f2f2f2-0000-0000-0000-000000000001');
update public.entity_translations set enrichment_evidence = enrichment_evidence || jsonb_build_object('sense_pair_check', jsonb_build_object('status','same','rules','C-0000-00',
  'first_key','ob:bm:4300:2','first_value','отримувати','key','ob:bm:4300:3','value','одержувати')) where lexeme_id = 'f2f2f2f2-0000-0000-0000-000000000001' and translation_rank = 2;
select pg_temp.ok((select st from pg_temp.senses('f2f2f2f2-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'P3 an old verdict «same» (other rules), different stems, old joint approval: judged again, no position by itself');
rollback;

begin;
-- C-1218-25: two current verdicts on one pair that contradict each other (stored on both rows): the pair is judged again, in either order
select pg_temp.card('f3f3f3f3-0000-0000-0000-000000000001','lære');
select pg_temp.ai('f3f3f3f3-0000-0000-0000-000000000001','uk',1,'вчити','4000:2');
select pg_temp.ai('f3f3f3f3-0000-0000-0000-000000000001','uk',2,'вчитися','4000:3');
select pg_temp.joint('f3f3f3f3-0000-0000-0000-000000000001');
update public.entity_translations set enrichment_evidence = enrichment_evidence || jsonb_build_object('sense_pair_check', jsonb_build_object('status',case translation_rank when 2 then 'independent' else 'same' end,'rules',private.d10_content_rules_version_v1(),
  'first_key','ob:bm:4000:2','first_value','вчити','key','ob:bm:4000:3','value','вчитися')) where lexeme_id = 'f3f3f3f3-0000-0000-0000-000000000001' and language_code = 'uk';
select pg_temp.ok((select st from pg_temp.senses('f3f3f3f3-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'P4 two contradicting verdicts: judged again');
update public.entity_translations set translation_rank = 3 - translation_rank where lexeme_id = 'f3f3f3f3-0000-0000-0000-000000000001' and language_code = 'uk';
select pg_temp.joint('f3f3f3f3-0000-0000-0000-000000000001');
select pg_temp.ok((select st from pg_temp.senses('f3f3f3f3-0000-0000-0000-000000000001') where p = 2) = 'needs_review', 'P4 the same after the senses change places (no dependence on the order of reading)');
rollback;
