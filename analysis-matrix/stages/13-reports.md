# 13 — Отчёты: задача, ⚠️-список

## Код [проверено]
- История задач (приложение `components/AnalysisHistory.tsx`): `get_job_problem_items_v1(job)` — причины по словам
  (no_translation, no_translation_en, no_example, example_no_translation, ai_rejected, ai_example_highlight,
  no_unique_article, not_confirmed, pos_unconfirmed, not_found, enrichment_error).
- Окно задачи (`app/(tabs)/reading.tsx`): только `review_items` из `get-job-status`; блока проблемных слов нет.
- ⚠️-список (`reading.tsx`): `d10_problem_cards_v4` / `d10_problem_cards_count_v3` → кэш
  `private.d10_problem_cards_cache_v1`, обновление `private.d10_problem_cards_refresh_step_v1` (cron
  `d10-problem-cards-refresh` 5 мин, 150 карточек + до 100 свежих из задач). В список входят и карточки вне обучения.

## Известные проблемы
- Новая сборка TestFlight с блоком «Проблемні слова» в истории ещё не сделана; в окне задачи блока нет.
- Сбои шага омонимов не попадают в отчёт.

## История
C-1110-07, C-1111-09.

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-23 C-1123-03 (M113): current stage and row arrows. Проверка: rollback running then terminal checks.
- 2026-11-23 C-1123-05 (M115): exclude reused prior processing from current report. Проверка: synthetic mixed old self new foreign link check.
- 2026-11-23 C-1123-06 (M116): prepared verification help with card batch. Проверка: 10 tests; authenticated live checks; empty and over-limit checks.
- 2026-11-23 C-1123-15 (M128): problem cache marks no_translated_example / untranslated_sentences. Проверка: 670: 466 / 599 cards; check 675 pending.
- 2026-11-24 C-1123-22 (M135): job progress report: layout, synonyms and confirmations split. Проверка: syntax only; migration applied (693); device confirmed 24.11 after eas update.

Сессия 17–18.11 (добавлено 25.11, C-1118-09; подробно — CHANGELOG 17.11, строки M):
- 2026-11-17 C-1117-09 (M068): только серверная оценка верификации. Проверка: typecheck.
- 2026-11-17 C-1117-12/13 (M142): настройка «Показувати прислів'я», категории выражений 360 страницами по 300. Проверка: typecheck; нужна сборка.
- 2026-11-17 C-1117-27 (M026): причина «Проблемні» `ai_main_sense_undetermined` с подробностями. Проверка: временная база.
- 2026-11-18 C-1117-32/33 (M075, M068): справка — `expression_sources`, при открытии старая копия убирается. Проверка: временная база; нужна сборка.
- 2026-11-26 C-1123-45: get_job_problem_items_v1 — уточнены lexeme_id / reason (ошибка C-1123-30); правило D39.
- 2026-11-27 R1/R9 (M159): учёт прогона — состав активных карточек на старте, списки слов из него, отчёт и сводка по каждой карточке. Миграция 20261127100000; отчёт различает исходы перенесённых переводов (20261127110000).
- 2026-12-01 C-1201-02 (M194): Extra untranslated examples remain visible. Проверка: historical SQL rollback+52 tests; policy superseded M195. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-03 (M195): One required translated example; unused spare is information. Проверка: 115 Node tests and SQL rollback. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-03 (M196): Job-bound refusal and immutable job diagnostic. Проверка: SQL history isolation rollback; Node tests. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-04 (M200): Optional training of reference cards; default off. Проверка: 29 Node tests; changed files have no TS diagnostics. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-04 (M201): Rejected spare is information once own main pair accepted. Проверка: two SQL rollback suites; Node regressions. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-05 (M205): Word AI call timeout 40 s; late-written translation clears a timeout problem. Проверка: suites unchanged; SQL anchors tested locally. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-05 (M206): Reference cards: translation required and missing translation shown. Проверка: suites unchanged; SQL anchors tested locally. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-06 (M217): G7-отметка старой строки не считается переводом задачи — отказ виден в отчёте. Проверка: локальный PostgreSQL 16, якорь один раз.

## Три списка проблем в приложении — откуда данные [проверено по коду 12.11]
| Где | Источник | Что входит | Чего нет |
|---|---|---|---|
| Окно задачи (✅ / ⚠️ после анализа, `reading.tsx` ~1645) | `get-job-status` → `review_items` | пункты на входе с причиной «на проверку» (снимок завершения + `summary.review_items`), карточки с отметкой перевода `TRANSLATION_REVIEW` | сбои цепочек, неполные после дообработки, карточки без перевода / примера, пропущенные шаги и страницы, непродвинутые пункты |
| История задач (часы, `AnalysisHistory.tsx`) | `get_job_problem_items_v1(job)` (считается заново при открытии) + `review_items` + `completion_audit.incomplete_items` + причина остановки | все пункты на `admission_gate`; цепочки `failed` и `no_data` с кодами ИИ; учебные карточки задачи без перевода uk / en, без примера, пример без перевода | пропущенные шаги и страницы, пункты, закрытые как непродвинутые (стадия не `admission_gate`) |
| Треугольник «Проблемні слова» (`reading.tsx` ~581) | `d10_problem_cards_v4` / `count_v3` — кэш **по всей базе**, обновляет cron раз в 5 мин порциями по 150 | карточки базы без перевода / примера, отложенное семейство, синонимы | привязки к задаче нет; после анализа появляется с задержкой |

Словари причин тоже разные: окно задачи знает только коды входа (6 шт.), остальные показывает как есть;
история — свои 11 причин; треугольник — свои.

С 12.11 (C-1112-12): окно задачи и история получают один список — `get-job-status` добавляет в `review_items`
строки `get_job_problem_items_v1` (с частями `not_processed`, `step_skipped`); треугольник для карточек задачи
обновляется сразу при её завершении (`d10_problem_cards_refresh_job_v1`). Словари причин в приложении пока разные
(окно задачи покажет новые причины кодом до следующей сборки).

- 2026-11-25 C-1123-30 (M147): серая карточка с неподтверждённой частью речи — одна строка pos_unconfirmed, следствия в detail («| also: …»). Проверка: локальный Postgres, строки best / bortover / bra.
- 2026-12-01 C-1201-08 (M221, M222): «окончательные» проблемы за галкой в трёх списках; одно правило `d10_problem_is_final_v1`; новые версии `get_job_problem_items_v2`, `d10_problem_cards_v6`, `d10_problem_cards_count_v5` (старые остаются для установленного приложения). Проверка: локальный PostgreSQL 16, 5 тестов, tsc 0 ошибок.
- 2026-12-02 C-1201-09 (M224): v2 — отложенные синонимы как `synonym_unfinished`; отказ проверки, записанный в задаче, — окончательное решение карточки (så). Проверка: локальный PostgreSQL 16.
- 2026-12-02 C-1201-12 (M227): v2 — пункты завершённой задачи, оставшиеся на source_checks (`not_processed`), и пропущенный этап оркестратора (`step_skipped`); видимые, не окончательные.
- 2026-12-02 C-1201-16 (M233): контекстный код внутри `ai_rejected` не окончательный. Проверка: локальный PostgreSQL 16.
- 2026-12-04 C-1204-06 (M249): история задач — один запрос на ID, серверные problem_items, `include_items=false`. Проверка: 7 тестов; выложено get-job-status v113 + iOS 2829be6b.

- 2026-12-06 C-1206-03 (M259): причина `check_incomplete` с источниками в отчёте задачи; раздел «Джерело не відповіло» в «Проблемні слова» (повторный запуск).

- 2026-12-06 C-1206-06 (M262): отчёт супервизора и get-job-status читают все пункты / отметки (было до 1000); ⚠️-список задачи — порциями (`d10_problem_cards_refresh_job_v2`); ошибка чтения отметок — строка `REVIEW_MARKS_READ_FAILED`.

- 2026-12-07 C-1206-07 (M263): причины `ai_review_protocol_error` (ответ проверки не прочитан — не оценка перевода, не «остаточная») и `expression_route_missing` (выражение без записи каталога); текст ошибки в журнале длиннее 2000 — с пометкой обрезки; доказательства отказа хранят `generation_requests`.
