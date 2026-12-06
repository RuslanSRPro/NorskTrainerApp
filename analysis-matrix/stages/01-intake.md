# 01 — Приём: analyze-text, пункты, проверки источников

## Назначение
Принимает текст или список слов, разбирает его на пункты (слова и выражения), создаёт задачу, пункты и
проверки источников и запускает `job-orchestrator`. В режиме чтения возвращает только предпросмотр.
[проверено: `functions/analyze-text/index.ts`, 12.11]

## Вход → выход
Вход — POST от приложения (нужен вход пользователя, `withSupabase({auth:'user'})`; владелец задачи берётся
только из JWT, `user_id` из запроса не принимается):
- `text` (обязательно);
- `analysis_mode`: `audit` (по умолчанию) — запись в базу; `read` — тот же разбор, ничего не пишется,
  ответ `job: null` + `planned_items`. Приложение сохраняет выбранные слова повторным вызовом
  `audit` + `mode='word_list'`;
- `mode='word_list'` (`isolatedMode`): соседние слова не считаются контекстом; при нескольких строках каждая
  строка разбирается отдельно (строки не склеиваются в выражение).

Выход (`audit`): задача (`create_empty_text_analysis_job` — создаётся только после успешного разбора),
пункты `lexeme_processing_items`, по **5 проверок** на пункт в `lexeme_source_checks`
(NAOB, Ordbokene, Lexin, Språkrådet, Wiktionary; `status='pending'`, `max_attempts=3`), `jobs.summary`
со счётчиками; затем фоновый вызов `job-orchestrator` (`EdgeRuntime.waitUntil`).
Если все пункты текста пропущены правилом пропуска — задача не создаётся (`all_skipped_processed_since`).

## Код (порядок в index.ts)
1. `loadExpressions()` — словарь выражений из `trusted_expressions_v1` → `expression_catalog` → старые
   `lexemes(pos='expression')`, первый найденный ключ побеждает; всё с постраничной загрузкой `fetchAllRows`
   (фикс 22.08 — PostgREST обрезал до 1000 строк). Ключи короче 2 слов, со «/» и с кириллицей г/ґ отбрасываются.
2. `loadVerbMaps()` → `lexeme_form_display_v2` (формы глаголов для разбора).
3. `planItems()` (`grammar-parser.ts`) + `generateExpressionCandidates()` (`candidate-generator.ts`).
   Форма слова → лемма: RPC `resolve_surface_form_v2` (только в базе, см. db-live), один вызов на разное
   слово (кэш в пределах запроса), выбор по соседям — `surface-resolver-v2.ts`; ручные добавки:
   «nå» → наречие, «sin/sitt/sine» → местоимение.
4. `resolveCandidatesAgainstCatalog()` (`candidate-catalog-bridge.ts`), `resolveExpressions()` (`expression-resolver.ts`).
5. `addLexeme360NetworkCandidates()` — для корней-глаголов текста (часть речи строго `verb` / `expression`)
   добавляет пунктами **все выражения `expression_catalog` с этим `root_lemma`, до 70 на корень**
   (`MAX_360_CANDIDATES_PER_ROOT`), даже если их нет в тексте; `match_strategy='lexeme360_network_candidate'`.
6. `dedupePlannedItems()` — выражение по `expression_id + позиция`, слово по `лемма + позиция + часть речи`.
7. `read` → ответ без записи.
8. `word_list`: `planSurfaceLemmaProbes()` (`_shared/d10-surface-probe.ts`) — слово, которое база знает
   только как форму другой леммы, дополнительно спрашивается как самостоятельное (bar → сущ./прил.);
   пункт-проба без проверок источников, ждёт на своей стадии, его разбирает `job-orchestrator`.
9. Текст (не `word_list`): правило пропуска `d10_analysis_skip_cards_v1` (`_shared/d10-analysis-skip.ts`).
10. `create_empty_text_analysis_job` → `insertItems()` (пункты вставляются **по одному**, проверки — одной пачкой)
    → обновление `jobs.summary` → `triggerOrchestrator()`.

Проверки источников выполняет `lexical-worker` (вызывает `job-orchestrator`, этап 02): `index.ts`
(подготовка: привязанные статьи карточки `d10_lexeme_article_ids_v1`, часть речи пункта для всех источников),
`process-source-check.ts`, адаптеры `functions/verification/adapters/*`
(ordbokene, naob, lexin, sprakradet, wiktionary, expression-article, pos-scope). [проверено частично:
вызовы и кэш; разбор каждого адаптера — не читался]

## Таблицы
Чтение: `trusted_expressions_v1`, `expression_catalog`, `lexemes`, `lexeme_form_display_v2`,
`analysis_skip_config_v1`, `lexeme_processing_items/jobs` (правило пропуска), `private.d10_deferred_enrichment_v1`,
`private.d10_job_enrichment_item_state_v1`.
Запись: `lexeme_processing_jobs`, `lexeme_processing_items` (`result_summary`: ingestion_version, token_start/end,
match_strategy, resolved_*, network_root_lemma …), `lexeme_source_checks`.

## Журналы, кэши, условия пропуска
- **Правило пропуска** (только текст, не `word_list`, не пробы): карточка пропускается, если её последний пункт
  в текстовой задаче создан не раньше `analysis_skip_config_v1.skip_since` (08.11.2026), задача `completed`,
  пункт `done`, карточка не `excluded`, нет отложенного обогащения и все цепочки пункта `done`/`no_data`.
  Ошибка RPC → ничего не пропускается. [проверено: живой текст `public.d10_analysis_skip_cards_v1`]
- **Кэш ответов источников** `source_lookup_cache`: в режиме Аудита **не читается** — каждая проверка идёт
  в источник заново; кэш только пополняется (`saveLookupCache`), кроме неудачных ответов и ответов
  аварийного режима. `getCachedLookup` в коде есть, но нигде не вызывается. [проверено: `process-source-check.ts`
  стр. 136–146, grep]
- **Аварийный уровень Ordbøkene**: без привязанной статьи берутся номера статей последнего успешного поиска
  этого слова (`d10_last_ordbokene_search_v1`) — запасной путь при недоступности источника, не кэш ответа.
- Путь «уже проверено — без проверок» (`skip_source_checks`, `promotion_status='already_verified_skip'`) и
  принудительная перепроверка омонимов (`_homonym_recheck_forced`) в коде остались, но **ничто не
  выставляет эти признаки** — все пункты получают полные проверки (в `summary` записано
  `homonym_recheck_probability: 1`). [проверено grep по analyze-text и _shared, 12.11]
- Кэш форм в пределах запроса (`resolve_surface_form_v2`, `POS_FALLBACK_CACHE`) — живёт один вызов.

## Повторный анализ (Аудит)
На этапе приёма — полная перепроверка: новая задача, новые пункты, все 5 источников спрашиваются заново.
Исключение — правило пропуска для **текста** (не для списка слов). Что происходит дальше с уже записанными
данными — этапы 02–14 (`matrix.csv`, колонка `audit_rewrite`).

## Нагрузка
- Каждый пункт = 5 живых запросов к источникам. Пункты сети 360 (до 70 на корень-глагол) тоже получают по 5.
  [проверено, запрос 466, 30 задач 07–11.11]: сеть 360 даёт **47–87 % пунктов** почти каждой задачи с глаголом;
  «ta» упирается в предел 70 (48273e44: 1 слово → 70 выражений = 350 запросов к источникам); 63b77ce6
  (gå, ta, leve) — 167 из 251 пункта. Задачи с большой долей 360 в основном закончились `needs_manual_review`
  (связь видна, причина не проверялась).
- Пункты вставляются по одному запросу на пункт — для текстов в сотни слов это сотни запросов подряд.
- В журнал функции пишется исходный текст (`[ENCODING DEBUG]`) и каждая строка корней 360 (`[LEXEME360 INPUT]`).

## Известные проблемы
- 11.11: двойное нажатие в приложении создало две задачи stemme в одну секунду (нет блокировки кнопки,
  проверки повторного запроса на сервере тоже нет).
- 12.11: сеть 360 на приёме (пункт 5) не согласована с правилами 360 (D-правила, этап 12: семейство — только
  глаголы, выражения из Ordbøkene и NAOB подтверждаются этапами 05–06). Сюда попадает всё из `expression_catalog`
  по совпадению текста `root_lemma`, без учёта омонимов (hete I / hete II) — обсудить (W7), не трогалось.
- 12.11: мёртвый код пропуска (`skip_source_checks`, `_homonym_recheck_forced`, `getCachedLookup`) — не мешает,
  но вводит в заблуждение при чтении; удалять только по согласию (W5).
- При ошибке ответ содержит `stack` — внутренности функции уходят в приложение.

## Правила
D1, D4, D5, D13 (сеть 360), W9.

## История
- 22.08 постраничная загрузка словарей (`ingestion_version` v17_paginated_loads).
- 27.10 пробы «форма как лемма» для `word_list`.
- 07.11 правило пропуска для текста (`20261107120000_d10_analysis_skip_since_v1`, skip_since = 08.11).
- 12.11 этап описан по коду (C-1112-02).

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-22 C-1122-02 (M091): explicit NAOB expression alternatives. Проверка: synthetic verified.
- 2026-11-22 C-1122-08 (M097): discover own expression source record. Проверка: real source fixtures verified.
- 2026-11-22 C-1122-14 (M103): catalog alternatives stay whole. Проверка: 3 parser regressions.
- 2026-11-26 C-1123-49 (M156): разбор текста — концы предложений, однобуквенные слова (i, ø, å), проверка глагола по точной форме; слово без контекста сохраняет все известные части речи. Проверка: тесты c1123-49.
- 2026-12-01 C-1201-01 (M187): Recognize own sub-article before its card exists. Проверка: parser tests; publication separately M193. [запись добавлена 01.12 по матрице]
- 2026-12-02 C-1201-10 (M225): записи списка слов делятся переносом строки, запятой и точкой с запятой; запись из 2+ слов без покрывающего выражения — кандидат целиком (обычный путь проверки). Проверка: 4 теста.
- 2026-12-02 C-1201-14 (M229): запись списка слов, ставшая кандидатом целиком, планируется одна (без найденного короткого выражения, оставшихся слов и сгенерированных кандидатов). Проверка: 3 теста.
- 2026-12-05 C-1205-03 (M255): проверка слова сохраняет начальный en/ei/et в единице из 2+ слов (en sterk en). Проверка: 6 тестов; iOS 9270356a; живой анализ 05.12 21:56.

- 2026-12-06 C-1206-03 (M259, D73): незавершённый ответ адаптера (`not_checked`, `check_incomplete`, упавший домен Wiktionary / словарь Lexin / страница NAOB) — проверка `failed` с повторами, не `partial`.

- 2026-12-06 C-1206-04 (M260, D74): задача, пункты и проверки — одной транзакцией `d10_create_analysis_job_v1` (вместо `create_empty_text_analysis_job` + пункт за пунктом); `request_key` — один запрос = одна задача; повтор временных ошибок страниц словаря и `resolve_surface_form_v2`.
