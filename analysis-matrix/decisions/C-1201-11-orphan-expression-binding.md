# C-1201-11 — подтверждённое выражение без записи в каталоге идёт веткой выражения

02.12.2026. Матрица: M226. Правило D52.

## Причина (прогон fca36d84, запросы 878, 881, 882, 883)

- Кандидат целой записи «holde seg inne» (C-1201-10) подтверждён NAOB: uttrykk статьи «inne», `registered_entry`,
  ранг 5. Ordbøkene — пример употребления (ранг 3).
- `promote_verification_results_for_job` делит пункты по `expression_id`: без записи в каталоге пункт с рангом ≥ 4 идёт
  веткой слова (`token_occurrences` → `inserted_lexemes`), признак `match_type = expression` не проверяется. Создана
  карточка слова «holde seg inne» с частью речи «expression» (`verification_promotion_v9_change_log`), записи в
  каталоге нет → обогащение выражения не запускалось, шаг Ordbøkene искал статью как слово; нет перевода и примера.
- Публикатор карточек выражений (`d10_publish_job_expression_cards_v1`) берёт карточку из `expression_catalog.lexeme_id`,
  иначе создаёт новую (`sync_expression_to_lexemes`) — простой повторный запуск мог дать вторую карточку.

## Исправление

1. `private.d10_bind_orphan_expression_items_v1(job, page)`: пункты страницы продвижения с `match_type = expression`,
   без записи в каталоге, ещё на `source_checks`, с подтверждением целого выражения (ранг 4–5) получают запись
   (`upsert_expression_catalog`, verification `verified_dictionary`) и `expression_id`.
2. Если у выражения уже есть активная учебная карточка слова с частью речи «expression» (по идентичности леммы) и
   она не привязана к другой записи — она привязывается к новой записи (`lexeme_id`): публикатор возьмёт её.
3. `promote_verification_results_for_job(uuid, integer)`: вызов привязки сразу после выбора страницы (якорь, ровно
   одно совпадение), до разделения веток. Дальше — обычная ветка выражения: `expression_promoted`, очередь
   обогащения, публикация карточки.

## Проверка

- Локальный PostgreSQL 16 на живом тексте продвижения (882): «holde seg inne» привязан, запись каталога указывает на
  существующую карточку; «spise middag» (ранг 3) и слово «inne» не тронуты; повторный запуск ничего не дублирует.
- 4 теста `c1201-11-orphan-expression-binding.test.mts`.

## Пределы

- 11 старых карточек слов с частью речи «expression» без записи в каталоге (июль–август: dra inn, få opp, inn etter,
  komme opp, lete etter, lure på, starte for, tenke om, vente på — активные, без переводов; bestemme seg for,
  bryr seg om — исключены) не трогаются: возможны дубли правильных карточек выражений и сочетания не все устойчивые.
- Карточка «holde seg inne» получит перевод и пример при повторном запуске этого выражения.
