# 03 — Продвижение в карточки

## Назначение
По готовым проверкам источников пункт либо становится карточкой (`lexemes`) / подтверждённым выражением
(`expression_catalog`) и идёт на обогащение, либо останавливается у входной проверки (`admission_gate`).
[проверено: живой текст `public.promote_verification_results_for_job(uuid, integer)` = миграция
`20260930105614_d10_pipeline_recovery_v2`, 12.11]

## Где вызывается
`job-orchestrator`, после `runLexicalWorker` и `expand_multi_pos_occurrences_for_job` (02), только когда у задачи
не осталось ждущих проверок (`pending` / `processing` / `retry_scheduled`). Порция — `PROMOTION_BATCH_LIMIT`
(функция ограничивает 1–50). Пока на `source_checks` остаются пункты, оркестратор выходит с
`orchestrator_incomplete` и повторяет на следующем такте; дальше (серые карточки 04, семейство 05–06,
омонимы 07, деление NAOB) не идёт.

## Вход → выход
Вход: пункты задачи с `current_stage='source_checks'` и проверками `done` / `partial`.

**Ранг доказательства** пункта = лучший из его проверок:
5 — зарегистрированная статья (`registered_entry` + качество `registered_entry`/`structured_entry_match`);
4 — совпадение всей единицы в структурированной статье; 3 — учебный словарь / пример употребления / нормативный
справочник; 2 — совпадение части; 1 — просто найдено; 0 — ничего. Выражению с ровно одной подстатьёй
Ordbøkene (BM) в `ordbokene_expression_candidates` ранг поднимается до 4, и в evidence добавляется Ordbøkene.

**Уровень**: `multi_source` (≥2 источника и ранг ≥3), `authoritative` (≥4), `usage_verified` (3), иначе `candidate`;
`verification_tier`: dictionary_entry / dictionary_match / usage_evidence / component_match / ai_candidate.

Ветки (`result_summary.promotion_status`, стадия):
| Случай | Итог |
|---|---|
| выражение, ранг ≥3, есть в каталоге, не «непроверенный член семейства» | `expression_promoted` → `semantic_audit`; каталог получает новый уровень и evidence; очередь `expression_semantic_enrichment` |
| выражение семейства без подтверждения (`d10_family_unverified_expression_items_v1`) | `not_promoted`, `FAMILY_EXPRESSION_NOT_VERIFIED` → `admission_gate` (обогащение серым — 04/08) |
| выражение, ранг <3 | `not_promoted`, `NO_CONFIRMED_WHOLE_UNIT_REGISTRATION` → `admission_gate` |
| слово, ранг ≥4, конфликт части речи | `not_promoted`, `pos_unverified`: CONFIRMED_ORDBOKENE_POS_CONFLICT / CONFIRMED_ARTICLE_POS_CONFLICT (NAOB) / AMBIGUOUS_POS_WITHOUT_ARTICLE (в задаче есть то же слово другой частью речи, а статьи этой части речи нет) |
| слово, ранг ≥4, отказ допуска (`d10_admission_decision_v1` → `dictionary_admission_decision`: правила `dictionary_admission_rules`, служебные слова) | `not_promoted`, причина из решения → `admission_gate` |
| слово, ранг ≥4, допущено | `promoted` → `semantic_audit`; карточка создаётся или находится; очередь `lexeme_semantic_enrichment` |
| слово, ранг <4, `lexeme_id` пуст | `not_promoted`, `weak_evidence_only` / `not_found_anywhere` → `admission_gate` |

Карточка слова: лемма = `d10_verified_ordbokene_promotion_lemma` (форма в тексте → лемма статьи Ordbøkene,
`identity_source='ordbokene_inflected_form'`), часть речи = часть речи пункта, а если её нет — из evidence
(`extract_pos_from_source_evidence`; пусто → `unknown`). Новая карточка — только если нет `lexemes` с той же
леммой (без учёта регистра) и частью речи. Если таких карточек несколько (омонимы R9), пункт получает одну:
сначала карточку, для которой пункт добавлен (`d10_injected_card_rank_v1`), потом владельца статьи из evidence
(`d10_card_article_rank_v1`), потом главную (`d10_homograph_rank_v1`).

## Таблицы
Чтение: `lexeme_processing_items`, `lexeme_source_checks`, `ordbokene_expression_candidates`, `expression_catalog`,
`lexemes`, `dictionary_admission_rules`.
Запись: `lexeme_processing_items` (стадия, `result_summary`, `lexeme_id`, `normalized_lemma`), `lexemes`
(вставка и обновление уровня), `expression_catalog` (уровень и evidence), `lexicon_change_log` (только выражения),
`lexeme_semantic_enrichment`, `expression_semantic_enrichment` (`pending`).
Триггеры, которые срабатывают от записи: на `lexemes` — `lexemes_sync_verification` (поле `verification`),
звёзды `trg_d10_stars_lexeme_v1`, число омонимов, синонимы; на `expression_catalog` — звёзды, 360, синхронизация
с карточкой (`trg_sync_expression_catalog_to_lexeme`). (`db-live/triggers.csv`)

## Журналы, кэши, условия пропуска
Своего журнала нет. Работает только по пунктам на `source_checks`; повторный вызов безопасен.

## Повторный анализ (Аудит)
**Да, перезаписывает**: у существующей карточки и выражения уровень, источники и evidence заменяются
результатом новой задачи — в том числе **понижаются** (защиты нет: функция
`should_protect_verification_downgrade` существует только в базе и нигде не вызывается). Это соответствует D4.
Не меняются: лемма, часть речи и прочие поля существующей карточки; карточка другой части речи не удаляется.

## Нагрузка
454 (11.11): в среднем ~600 мс, максимум 7,8 с на вызов. Один большой оператор (CTE) на порцию до 50 пунктов;
`extract_pos_from_source_evidence` вызывается для каждого пункта-слова ранга ≥4 дважды.

## Известные проблемы
- 12.11 В коде нет ветки для четырёх видов пунктов (все проверки `failed`; слово ранга <4 с уже стоящим
  `lexeme_id`; выражение ранга ≥3 не из каталога; слово без `normalized_lemma`) — такой пункт остался бы на
  `source_checks` навсегда. **На данных не встречается** [проверено: запрос 467, 14 дней — 0 таких пунктов].
  Риск теоретический, не исправлять без нужды.
- 12.11 Задача `63b77ce6` (10.11, gå/ta/leve) закрыта `needs_manual_review`, хотя 7 выражений семейства, добавленных
  через 31 мин после старта, так и остались на `source_checks` с готовыми проверками: задача закрылась раньше,
  чем их продвинули. Кто закрыл и почему — [проверить: этапы 08 / 10, summary задачи].
- `lexicon_change_log` пишется только для выражений; изменения уровня карточек слов не журналируются здесь.
- Карточка подбирается по `lower(lemma) + pos`; индекс есть только на `lower(btrim(lemma))`
  (`lexemes_homonym_lemma_idx`) — выражение не совпадает, индекс не используется (полный просмотр `lexemes`;
  при нынешнем размере таблицы это дёшево). [проверено: `db-live/indexes.csv`]

## Фильтр семейства (`FAMILY_EXPRESSION_NOT_VERIFIED`) — проверено 12.11
`d10_family_unverified_expression_items_v1` (= миграция 20261110140000): выражение, добавленное шагом семейства,
считается непроверенным, если `expression_catalog.expression_review_status <> 'verified'`. Статус считается
триггером из **столбцов каталога** `ordbokene_status` / `naob_status` (`compute_expression_review_status`:
`expr_entry` или `uttrykk` → verified; + своя подстатья Ordbøkene), а **не из проверок этой задачи**.
- Поэтому свежая статья Ordbøkene в этой задаче (5 ★) не снимает фильтр — 470: 40 выражений с 5 ★.
- Исключение «своё подтверждение NAOB в этой задаче» (C-1110-05) требует от проверки NAOB `registered_entry = true`,
  а адаптер NAOB для выражения всегда ставит `false` (стр. 360 / 411 / 511) → **исключение никогда не срабатывает**
  → 470: 129 выражений с 3 ★ (запись NAOB).
- `naob_status` в каталог пишет цепочка `naob` (этап 08) — уже **после** продвижения. [гипотеза: при повторном
  анализе тот же пункт мог бы пройти — не проверено]
- Отсечённые так выражения **не теряют обогащение**: `d10_family_enrichment_items_page_v1` включает пункты семейства
  на `admission_gate` в цепочки выражений (серые).

## Правила
D1, D4, D6 (выбор карточки-омонима), D12 (коды GATE).

## История
- 30.09 `20260930105614_d10_pipeline_recovery_v2` — последняя версия (живой текст совпадает).
- 14.10 семейство только подтверждённое (`FAMILY_EXPRESSION_NOT_VERIFIED`), 15.10 выбор карточки R9.
- 12.11 этап описан по коду (C-1112-03).

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-22 C-1122-06 (M095): POS-conflict admission guard. Проверка: verified live.
- 2026-11-25 C-1123-29 (M146): личность карточки — дубли и неподтверждённая часть речи скрываются в конце задачи (проход по карточкам задачи), восстанавливаются сами. Проверка: локальный тест 7/7 случаев, восстановление, крючок.
- 2026-11-29 C-1129-01 (M176): cross-source own-record protection. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-11-29 C-1129-02 (M177): dictionary anchor for expression identity. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-11-29 C-1129-03 (M178): one expression variant grammar. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-11-29 C-1129-04 (M179): hidden-card useful content review. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-11-29 C-1129-05 (M180): quality-aware canonical choice. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-11-29 C-1129-06 (M181): early identity checkpoint. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-11-29 C-1129-07 (M182): bounded candidate discovery. Проверка: SQL verified; Edge deployed. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-02 (M193): Promoted expression must have active card. Проверка: live transaction tests passed. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-04 (M199): Six function-word POS become reference cards independently of lemma. Проверка: SQL transaction fixtures 6 reference + 7 ordinary POS. [запись добавлена 01.12 по матрице]
- 2026-12-02 C-1201-11 (M226): подтверждённое словарём выражение без записи в каталоге получает запись и идёт веткой выражения (было: карточка слова с частью речи «expression», без обогащения — «holde seg inne»). Проверка: локальный PostgreSQL 16 на живом тексте, 4 теста.
- 2026-12-02 C-1201-12 (M227): привязка C-1201-11 сломала продвижение (нет прав у service_role → HTTP 500 оркестратора, задача 5bd9b367); откат 888; включение через public-точку входа после пробы под service_role. Проверка: локальный PostgreSQL 16, 3 теста.
- 2026-12-02 C-1201-13 (M228): собственная статья Lexin многословного выражения и идиома со своим толкованием — ранг 5 (было 3): выражение только из Lexin привязывается к каталогу. Проверка: 7 тестов.
- 2026-12-02 C-1201-16 (M232): идиома Lexin из норвежского ответа подтверждает выражение; «i» — одно слово. Проверка: 9 тестов.
- 2026-12-02 C-1201-17 (M234): старая карточка выражения без подтверждения — из обучения (в поиске серая); подтверждение возвращает её. Проверка: локальный PostgreSQL 16, 3 теста.
- 2026-12-02 C-1201-17b (M235): толкование идиомы Lexin из норвежского ответа — в записи значений; возврат в обучение не оживляет дубль. Проверка: тесты, локальный PostgreSQL 16.
- 2026-12-04 C-1204-03 (M247): `sameNaobExpression` раскрывает необязательные буквы и в начале слова: «(i)mellom», «(strids)luren» (D70). Проверка: 7 тестов.
- 2026-12-04 C-1204-04/04b (M248): больше 4 статей-кандидатов NAOB — не ошибка: читаются 4 самых подходящих (D71); раньше проверка падала `failed` и выражение отсеивалось как «нет в словаре». Проверка: 3 теста.

### 06.12.2026 — C-1206-02: выкладка проверки качества

Выложены ai-enrichment-worker v236, lexin-example-translation-worker v30, lexical-worker v143; общий код согласован. 79 тестов и Deno check трёх функций прошли. Реальное качество требует нового анализа; M258 открыта. Подробности в decisions/C-1206-02-quality-review.md.
- 2026-12-06 C-1206-03 (M259, D73): отрицательное решение только при полной проверке 5 источников; иначе и при всех упавших проверках — SOURCE_CHECK_INCOMPLETE, единица в списке повторного запуска. Проверка: локальный PostgreSQL 16, 13 случаев.

- 2026-12-07 C-1206-07 (M263, D77): продвижение v15 — пункт-выражение никогда не идёт путём слова (`token_occurrences`, блок части речи); подтверждённое выражение (ранг 4–5) без записи каталога после привязки → `EXPRESSION_ROUTE_MISSING` (admission_gate, проблема), остальные пункты страницы как раньше. Поведенческий тест: analysis-matrix/tools/c1206-07-route-test.
