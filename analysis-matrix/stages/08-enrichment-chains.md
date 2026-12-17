# 08 — Цепочки обогащения (pipeline-supervisor → job-enrichment-batch-worker)

## Назначение
После продвижения (03) и шагов 04–07 каждая карточка и выражение задачи проходят 11 цепочек обогащения.
[проверено по коду 12.11: `functions/pipeline-supervisor/index.ts`, `functions/job-enrichment-batch-worker/index.ts`]

## Как идёт обработка (темп)
- cron `pipeline-supervisor-tick` раз в минуту → `call_pipeline_supervisor()` → `pipeline-supervisor`.
- За такт — до 3 задач параллельно (`MAX_JOBS_PER_TICK`), у каждой своя блокировка (`LOCK_STALE_SECONDS` 60).
- **В пределах такта шаги задачи повторяются**, пока такт «молод»: новый шаг начинается только в первые 40 с
  (`STEP_START_BUDGET_MS`), не больше 30 шагов (`MAX_STEPS_PER_TICK`), и только после успешного шага без ожидания.
  Один вызов воркера — до 45 с (`WORKER_TIMEOUT_MS`). (Введено 27.10: раньше был 1 шаг в минуту, остальное — простой.)
- Цепочки идут **по очереди** (индекс цепочки), каждая — страницами по всей задаче, затем следующая.
- Размер страницы: ИИ-цепочки 20 по супервизору, **но фактически 8**: воркер обрезает `limit` до `MAX_BATCH_LIMIT` = 8
  (498, 12.11; `AI_FALLBACK_BATCH_LIMIT`; expression_ai_fallback, authoritative_ai_fallback,
  translation_reorder, translation_canonicalization); быстрые словарные 8 (ordbokene, naob_synonyms,
  expression_translation, lexeme_translation); **naob 6** (`NAOB_BATCH_LIMIT`, с 12.11 C-1112-20, было 3);
  остальные 3 (authoritative, forms).
- Внутри страницы воркер вызывает источник по 3 пункта одновременно (`CONCURRENCY` 3, `runChunked`) или одним
  пакетным вызовом (`runAggregateResidue` — ИИ, reorder, canonicalization, forms).

## Учёт пунктов (журнал страницы)
`private.d10_job_enrichment_item_state_v1` (job, chain, item; status processing / done / no_data / retry / failed;
attempt_count, next_retry_at, outcome_code, last_error). Страница не сдвигается, пока все её пункты не завершены;
повторяется только незавершённый остаток (`d10_claim_enrichment_residue_v1` → `d10_record_enrichment_outcome_v1`).
Пакетный вызов при общем сбое повторяется меньшими пакетами (весь → половина → по одному).
Упавший пункт остаётся `failed` только в этой цепочке и идёт в следующие.
- **Решения о слове (D12)** — если все ошибки пункта совпадают с `ENRICHMENT_REVIEW_PATTERN`
  (`_shared/d10-review-decisions.ts`) → `no_data`, не сбой. Список: AI_POS_SENSE_REVIEW_REJECTED,
  AI_SINGLE_TRANSLATION_REQUIRED, AI_REQUESTED_EXAMPLE_MISSING, AI_SOURCE_PERIOD_CHANGED_TO_NEW_MOON,
  pos_mismatch_filtered, SELECTED_BM_ARTICLE_REQUIRED, SELECTED_ARTICLE_DEFINITION_MISSING,
  AI_EXAMPLE_HIGHLIGHTS_INVALID (с 10.11), AI_EXPRESSION_OWN_DEFINITION_REQUIRED (с 11.11).
  [проверено 473]: с 11.11 эти коды записываются как `no_data`; `failed` с ними — только 09–10.11 (до исправлений).
- Страница, которую нельзя обработать целиком (сбой воркера, таймаут), — 3 попытки, потом пропуск страницы
  (`__d10_skipped_page__`), задача идёт дальше.

## Цепочки: кто, что, откуда

| # | Цепочка | Какие пункты | Воркер | Источник / данные | Кэш | Пишет |
|---|---|---|---|---|---|---|
| 1 | ordbokene | слова и выражения на `semantic_audit` + серые пункты семейства на `admission_gate` | `ordbokene-lexeme-pipeline-worker` (по 3) | Ordbøkene: статья по номеру из проверки (если один), часть речи карточки; подстатьи → выражения, связи | **`force_refresh: true`** | expression_catalog, связи, привязки 360 [детали — этап 05] |
| 2 | naob | выражения: продвинутые + серые семейства (`d10_family_enrichment_items_page_v1`) | с 12.11 (C-1112-20): **одна страница = один вызов** `naob-expression-batch-worker` (`expressions[]`, до 6, по 3 одновременно), разбор — в процессе (`_shared/naob-structure-core.ts`); до этого `naob-pipeline-worker` → batch → extractor на каждый вариант | NAOB: страница корня / слов выражения, поиск строки выражения | `fresh_since` = начало задачи (D15); внутри вызова страница один раз (память) | naob_article_cache, naob_expression_evidence, `expression_catalog.naob_status` |
| 3 | naob_synonyms | те же выражения | `naob-synonym-extractor` | NAOB: толкования-синонимы со страницы **из кэша** (если цепочка 2 её сохранила) | только кэш | кандидаты синонимов [этап 11] |
| 4 | lexeme_translation | слова на `semantic_audit` (один вызов на карточку) | `lexin-enrichment-worker` | Lexin: переводы uk / en | — | entity_translations (source lexin) |
| 5 | expression_translation | выражения (продвинутые + серые семейства) | `lexin-enrichment-worker` | Lexin: перевод выражения | — | entity_translations |
| 6 | authoritative | слова на `semantic_audit` | `authoritative-enrichment-pipeline-worker` | Ordbøkene / NAOB: подтверждение слова (статья по номеру из проверки, часть речи) | **`force_refresh: true`** | доказательства проверки (не переводы) |
| 7 | translation_reorder | все слова задачи за один шаг | `translation-aspect-reorder-worker` (60 с) | ИИ: порядок видовых пар внутри смысла | — | translation_rank |
| 8 | translation_canonicalization | слова, пакет до 20 | `translation-canonicalization-worker` (`force_recanonicalize`, 40 с) | дедуп; ИИ только если после дедупа ≥ 2 кандидата | — | canonical_translation |
| 9 | expression_ai_fallback | выражения (продвинутые + серые семейства), пакет до 20 | `ai-enrichment-worker` (`audit_rewrite_ai: true`, 40 с) | ИИ: перевод, пример, «≈» — по контексту статьи [этап 09] | — | entity_translations, entity_examples |
| 10 | authoritative_ai_fallback | слова на `semantic_audit`, пакет до 20 | `ai-enrichment-worker` (`audit_rewrite_ai: true`) | ИИ для слов без перевода / примера | — | то же |
| 11 | forms | слова verb / noun / adjective / determiner | `forms-enrichment-v2-worker` + сложные слова (`compound-candidate-promoter`, `compound-head-forms-worker`, `naob-forms-worker`) + `d10_rebind_job_expression_roots_v1` | Ordbøkene: парадигма; без статьи — по голове сложного слова / NAOB | — | формы V2, привязки 360 |
| — | neighborhood | — | (есть в воркере, **не подключена** в supervisor) | — | — | — |

Важные следствия:
- **Слова** обогащаются только на `semantic_audit`. Серая карточка-клон части речи (04) обогащается, только если
  её пункт переведён на `semantic_audit` [проверить: этап 04].
- **Выражение не из семейства, остановленное на `admission_gate`** (например, hete opp, snakke om — запись NAOB,
  3 ★, 470), **не получает ни одной цепочки**: нет перевода, нет «≈».
- Три цепочки ходят в источник с `force_refresh: true` (кэш не читается): ordbokene, naob, authoritative —
  это часть полной перезаписи (D4), но и главный источник нагрузки при большом семействе.

## Конец цепочек и итог задачи

> **С 12.11 (C-1112-12, D10_job_continuity_v2) правила ниже изменены:** ни один шаг не останавливает задачу
> (оркестратор → лёгкий режим → пропуск стадии; шаги аудита пропускаются после попыток); задача, дошедшая до конца,
> всегда `completed` + `execution_completed` + отчёт (`problem_message`, списки, `audit_skipped_steps`,
> `orchestrator_light_mode` / `orchestrator_skipped`). `needs_manual_review` из супервизора больше не ставится.

После 11-й цепочки → этап `audit` (`job-completion-auditor`, этап 10). Итог (`pipeline-supervisor`, стр. ~1530–1600):
- есть пункты на `admission_gate` без причины «на проверку» (D12 GATE) → `needs_manual_review`;
- после 2 проходов дообработки остались незавершённые → `needs_manual_review`;
- **любой `failed` пункт, пропущенная страница или пропущенный шаг → `needs_manual_review`** со списком
  (комментарий в коде: «Any failed item, skipped page or skipped step ends the job as needs_manual_review»).
  Все остальные пункты при этом обработаны. Это расходится с правилом пользователя (HANDOFF, требование 2).
- Иначе — контракт завершения (`job-completion-auditor` `contract_enforce`) → `completed` или `needs_manual_review`.
- Отдельно: `job-orchestrator` с ошибкой 3 раза подряд → вся задача `needs_manual_review` сразу (63b77ce6).

## Известные проблемы
- 12.11 Цепочка `naob` при большом семействе (ниже, 472) — **закрыто** C-1112-14 (D15) + C-1112-20 (пакеты).
- 12.11 **Лимит Supabase на вызовы функция → функция** (30 на цепочку вызовов за 60 с, `RateLimitError`) — причина
  ~11 мин простоя NAOB в «ta» (ниже). Правка 1 (429 + `retry_after`) + 3a/3b; остаются jf-связи и разбор толкований
  по HTTP (3c, если замер покажет).
- 12.11 **Отложено (решение пользователя):** цепочка `ordbokene` «как NAOB» (в процессе / пакетами). Воркер
  `ordbokene-lexeme-pipeline-worker` (1 035 строк) на пункт вызывает до 7 функций (article-fetcher, извлечение выражений,
  продвижение, связи, resolver) — большая правка с риском для качества; в «ta» 83c2fb85 — одно ожидание лимита ~23 с.
  Вернуться, если 495 на больших текстах покажет больше ожиданий `enrichment[ordbokene]` (`error_sample`: Rate limit).
- 12.11 **NAOB не находил выражения с å/ø/æ** — исправлено C-1112-21 (ниже); старые данные — перепрогон.
- 12.11 `failed` пункт меняет статус всей задачи (выше).
- 12.11 ordbokene `has_expression_relations` — ошибка воркера у leve / bruke / finger (471) [проверить: этап 05].
- 10.11 строки NAOB висели в `processing` после падения базы — закрыты C-1111-05.

## Цепочка `naob` (выражения) — проверено по коду 12.11
`job-enrichment-batch-worker` (стр. ~666): на **каждое** выражение задачи, по 3 одновременно (`runChunked`,
`CONCURRENCY`), вызывает `naob-pipeline-worker` с `update_catalog: true, force_refresh: true`.
Дальше цепочка из трёх функций:
1. `naob-pipeline-worker` — список slug-ов: корень и **каждое слово выражения** с вариантами `_2`, `_3`
   («gå inn for» → gå, gå_2, gå_3, inn, inn_2, inn_3, for, for_2, for_3);
2. `naob-expression-batch-worker` — перебирает slug-и **по очереди** до первого совпадения
   (`matched_uttrykk` / `matched_example`), на совпадении — ещё один вызов с записью в каталог;
3. `naob-structure-extractor` — при `force_refresh` **кэш не читается**: страница скачивается с naob.no заново,
   разбирается и записывается в `naob_article_cache` (upsert всей страницы) и `naob_expression_evidence`;
   с `update_catalog` пишет `expression_catalog.naob_status`.

Следствие: для семейства большого глагола каждое выражение заново скачивает и пересохраняет одну и ту же
огромную страницу (gå: 470 толкований), а выражение без совпадения проходит все 6–9 slug-ов.
**Данные (472):** 10.11, задача e6363505 — 162 выражения gå в 13:00, среднее 1 342 с, максимум 72 042 с;
повторы в 15:00 и 17:00; в эти же часы — 726 сбоев cron `job startup timeout` (468).
Вывод о том, что именно это исчерпало соединения базы, — сильная гипотеза, не доказательство: статистика запросов
за 10.11 не сохранилась.

### Дополнительно по цепочке `naob` (проверено по коду 12.11, вопрос 2)
- `naob-structure-extractor` (стр. 224–299): при `force_refresh` кэш не читается — страница скачивается и
  `naob_article_cache` перезаписывается целиком (upsert всей HTML).
- Там же (стр. 392–405): при `force_refresh` **каждый** вызов запускает в фоне `naob-synonym-extractor`, который
  разбирает **все выражения статьи** и перезаписывает `naob_expression_glosses` пачками по 100 (стр. 384–399;
  проверки «уже извлечено» нет). Для страницы gå — 470 толкований за вызов.
- Вызовов на одно выражение: до 9 адресов (по одному, до первого совпадения) + ещё один при совпадении (с записью
  в каталог, уже из кэша) + `naob-jf-relation-worker`. Адреса — корень **и каждое слово выражения** (inn, for, på …
  — тоже большие страницы).
- Цепочка `naob_synonyms` ещё раз вызывает `naob-synonym-extractor` на каждое выражение (страница из кэша) —
  снова полный разбор статьи.
- Итого для семейства gå (162 выражения): сотни полных скачиваний и сотни полных перезаписей толкований
  одной и той же статьи. Масштаб записи — запрос 477.
- **С 12.11 (C-1112-14, D15):** цепочка `naob` передаёт `fresh_since` = начало задачи вместо `force_refresh`; страница
  скачивается один раз за анализ, разбор толкований — только при скачивании; `naob_synonyms` пропускает страницы,
  скачанные этой задачей. Проверено тестом (5,1 с → 1,3 с, `cache_hit` false → true).


## Темп и NAOB — 12.11 вечер (C-1112-19 … -21) [проверено на данных и тестами]

**Откуда был простой (задача ceb88be2, «ta»: 39,5 мин = 20,8 работы + 18,6 простоя).** 488 + журнал вызовов
(Logs → Explorer, `function_edge_logs`): NAOB 8 эпизодов ожидания (~11,4 мин) — `naob-expression-batch-worker` отвечал
500 за 16–50 мс; причина — лимит Supabase на вызовы функция → функция (с 06.03.2026; 30 на цепочку вызовов за 60 с,
вызов бросает `RateLimitError { retryAfterMs }`). Цепочка NAOB давала ~6 таких вызовов на выражение (pipeline →
batch → extractor на каждый вариант страницы до 9 → толкования, jf). ИИ первая страница ~4,5 мин (партия падала
целиком, 8→4→2→1) — [разобрать по следующему журналу]. Обрывов по 45 с не было.

**Сделано:**
- C-1112-19 `_shared/d10-rate-limit.ts`: лимит → ответ 429 + `retry_after_seconds` (batch-worker, pipeline-worker),
  в `job-enrichment-batch-worker` — ожидание известной длины, не «таймаут». Пункт ждёт ровно сколько сказал Supabase.
- C-1112-20 3a: логика `naob-structure-extractor` → `_shared/naob-structure-core.ts` дословно (extractor — обёртка с тем
  же HTTP); 3b: `naob-expression-batch-worker` принимает `expressions[]`, страница грузится один раз на вызов (память),
  ошибка выражения — его результат; цепочка `naob` = один вызов на страницу из 6 (таймаут 40 с). Промах варианта
  страницы (NAOB 404 / переадресация на поиск) = 200 `slug_not_found`, без записей (было 500, 227 из 462 ответов).
- Находка 2: `result_evidence.attempt_history` пункта (последние 5 повторов: время, статус, код, 300 символов ошибки),
  `error_sample` в журнале шагов супервизора при ожидании.
- C-1112-21: разбор структуры не раскодировал `&aring; &oslash; &aelig;` → выражения с å/ø/æ не находились никогда.

**Проверено:** Test-NaobBatch_v3 (97 выражений «ta», страницы из кэша): 73 из 73 тот же статус, 0 расхождений,
0 ошибок, одиночный = пакетный 6/6, 2,6 с на вызов из 6. Живой анализ `få` (6c463b5b): 10 мин, простой 3,3 мин,
шаг naob 6,7 с на 6 выражений, 0 ожиданий NAOB.

**Остаток простоя** — ритм cron (такт ~40 с, следующий через минуту): ~20 с на такт. Следующий пункт темпа —
запуск следующего такта сразу, если работа осталась (из базы, не из функции — не тратить лимит).

**Как NAOB перебирает страницы (без изменений):** каждое слово выражения, затем `слово_2`, `слово_3`, до первого
совпадения (`ta_1` не пробуется; глагол «ta» — `ta_2`, 1,87 МБ). Несуществующие страницы не кэшируются — каждый вызов
спрашивает NAOB заново [решение: кэш промахов на задачу]. Не найдено и без å/ø/æ: `ta seg fram`; формы со скобками
`ta vare (på)` — [этап «что не становится карточкой»].

## История
Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-23 C-1123-09 (M016): pipeline-supervisor — после задачи будит обработчики параллельно, размеры страниц. Проверка: 660 (119 с → ~5 с).
- 2026-11-23 C-1123-08 (M119): _shared/source-request.ts (time budget, sourceFetch, sourceHandler). Проверка: tests/source-budget.test.mts 6/6.
- 2026-11-23 C-1123-08 (M120): private.d10_naob_quota_v1 + d10_naob_request_slot_v1. Проверка: scratch DB: 30 allowed, 31st waits, cooldown honoured.
- 2026-11-23 C-1123-08 (M121): d10_claim/release_source_budget_v1 + d10_claim/release_enrichment_budget_v1 + d10_source_budget_http_v1. Проверка: code read 23.11; live: query 659 block 0.
- 2026-11-24 C-1123-20 (M133): NAOB page cache: same HTML not rewritten. Проверка: syntax only; 691: little effect (24 short updates vs 134 full writes) - HTML likely differs per fetch; follow-up: compare article content hash.
- 2026-11-24 C-1123-23 (M136): source check error path in lexical-worker. Проверка: syntax only; live: 697 shows real error texts (HTTP 404 -> C-1123-24; FRESH_PAGE_REQUIRED transient).
- 2026-11-24 C-1123-24 (M137): NAOB expression proof: search 404 = no hits. Проверка: tests/naob-search-404 4/4; live pending.

Сессия 17–18.11 (добавлено 25.11, C-1118-09; подробно — CHANGELOG 17.11, строки M):
- 2026-11-17 C-1117-10 (M017): цепочка authoritative для слова не вызывает Ordbøkene повторно. Проверка: по коду.
- 2026-11-17 C-1117-14/16 (M072): новый формат статей Lexin (N-mor, «el», N-idi). Проверка: тесты.
- 2026-11-17 C-1117-17 (M071, M002): ответ Lexin bokmål-ukrainsk + английский в кэше, цепочка 3 читает из кэша. Проверка: живой анализ.
- 2026-11-17 C-1117-18 (M072, M070): записи Lexin в порядке Lexin, метки hom-N / pol-N. Проверка: 603 / 607.
- 2026-11-17 C-1117-22 (M073): цепочка 8 ранжирует группу целиком, без одинаковых рангов. Проверка: tests/aspect-ranks; 606 (trekke — исправится перепрогоном).
- 2026-11-18 C-1117-28 (M017): забор остатка ≤ 30 пунктов. Проверка: живая задача (было INVALID_ENRICHMENT_RESIDUE_CLAIM на 32).
- 2026-11-18 C-1117-34 (M072): идиомы Lexin по sub_id (`pairLexinIdioms`). Проверка: tests/lexin-idiom-pairs; 618.
- 2026-11-26 C-1123-47 (M154): перевод ИИ неизменного предложения Lexin переносится при перезаписи строк Lexin; перевод старой версии проверки — на перепроверку (ai_translation_recheck). Проверка: тест c1123-47.
- 2026-11-27 C-1123-51 (M158): шаг 12 — у карточки без своей статьи Ordbøkene контекст = её статья Lexin и перевод (noArticleContext). Проверка: nå adverb вживую.
- 2026-11-27 R5 (M163): перенесённый перевод предложения Lexin — кандидат: сверяется с тем, что видела его проверка (статья, формы, перевод карточки); тот же контекст — без ИИ; иначе проверка, замена только принятым; отчёт прогона показывает исход. Миграция 20261127110000. Проверка: тест r5, отчёт на локальном Postgres.
- 2026-11-27 C-1127 (M166): шаг 12 записывает принятый перевод предложения как проверенный для перевода и значения карточки (card_sense_check); lexin-enrichment-worker переносит эту отметку при неизменной паре.
- 2026-12-01 C-1201-05 (M205): Word AI call timeout 40 s; late-written translation clears a timeout problem. Проверка: suites unchanged; SQL anchors tested locally. [запись добавлена 01.12 по матрице]
- 2026-12-02 C-1201-15 (M230): цепочка ИИ для выражений передаёт `job_id` (история снятия ИИ-данных C-1201-07). Проверка: тест.
- 2026-12-04 C-1204-02 (M245): страница цепочки при сбое инфраструктуры ждёт (1–15 мин, предел 6 ч), попытки страницы не засчитываются; пропуск страницы — только после предела или при обычной ошибке 3 раза.

### 06.12.2026 — C-1206-02: выкладка проверки качества

Выложены ai-enrichment-worker v236, lexin-example-translation-worker v30, lexical-worker v143; общий код согласован. 79 тестов и Deno check трёх функций прошли. Реальное качество требует нового анализа; M258 открыта. Подробности в decisions/C-1206-02-quality-review.md.

- 2026-12-06 C-1206-06 (M262, D76): translation_reorder читает все пункты задачи по ключу (было до 1000), работник — переводы пачками и страницами.

- 12.12.2026 C-1211-03 (локально): Lexin не перезаписывает содержимое при ошибке чтения прежних переводов примеров; 6 тестов обработчика. Живой контроль ожидается.


12.12.2026: C-1211-03 (98ea90c) выложен: lexin-enrichment-worker ACTIVE v138, verify_jwt=true. Миграций и запуска анализа нет. План причин, эффекта и критериев приёмки: quality-control-plan-2026-12-12.md. Живой сценарий ошибки не воспроизводился; доказательство исправления — тест обработчика.

16.12.2026 · C-1216-18 · M332 — translation_reorder и translation_canonicalization перенесены до цепочек ИИ (D113), работают только со строками Lexin; версия порядка `__d10_chain_order` = 2 в состоянии задачи.

16.12.2026 · C-1216-23 · M335 — перенесённый перевод примера Lexin не проверяется заново, если статья только загружена повторно (время загрузки не сравнивается).

17.12.2026 · C-1217-02, 04 · M337, M339 — пример статьи Lexin другого значения не переводится; вызовы перевода примеров записываются в учёт.

17.12.2026 · C-1217-10…11 · M345, M346 — шаг 12: отказ и сбой названы отдельно, после отказа двух предложений Lexin та же задача создаёт пример ИИ (D118).
