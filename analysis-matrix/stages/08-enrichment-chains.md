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
- Размер страницы: ИИ-цепочки 20 (`AI_FALLBACK_BATCH_LIMIT`; expression_ai_fallback, authoritative_ai_fallback,
  translation_reorder, translation_canonicalization); быстрые словарные 8 (ordbokene, naob_synonyms,
  expression_translation, lexeme_translation); остальные 3 (naob, authoritative, forms).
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
| 2 | naob | выражения: продвинутые + серые семейства (`d10_family_enrichment_items_page_v1`) | `naob-pipeline-worker` → `naob-expression-batch-worker` → `naob-structure-extractor` | NAOB: страница корня / слов выражения, поиск строки выражения | **`force_refresh: true`** (см. ниже) | naob_article_cache, naob_expression_evidence, `expression_catalog.naob_status` |
| 3 | naob_synonyms | те же выражения | `naob-synonym-extractor` | NAOB: толкования-синонимы со страницы **из кэша** (если цепочка 2 её сохранила) | только кэш | кандидаты синонимов [этап 11] |
| 4 | lexeme_translation | слова на `semantic_audit` (один вызов на карточку) | `lexin-enrichment-worker` | Lexin: переводы uk / en | — | entity_translations (source lexin) |
| 5 | expression_translation | выражения (продвинутые + серые семейства) | `lexin-enrichment-worker` | Lexin: перевод выражения | — | entity_translations |
| 6 | authoritative | слова на `semantic_audit` | `authoritative-enrichment-pipeline-worker` | Ordbøkene / NAOB: подтверждение слова (статья по номеру из проверки, часть речи) | **`force_refresh: true`** | доказательства проверки (не переводы) |
| 7 | expression_ai_fallback | выражения (продвинутые + серые семейства), пакет до 20 | `ai-enrichment-worker` (`audit_rewrite_ai: true`, 40 с) | ИИ: перевод, пример, «≈» — по контексту статьи [этап 09] | — | entity_translations, entity_examples |
| 8 | authoritative_ai_fallback | слова на `semantic_audit`, пакет до 20 | `ai-enrichment-worker` (`audit_rewrite_ai: true`) | ИИ для слов без перевода / примера | — | то же |
| 9 | translation_reorder | все слова задачи за один шаг | `translation-aspect-reorder-worker` (60 с) | ИИ: порядок видовых пар внутри смысла | — | translation_rank |
| 10 | translation_canonicalization | слова, пакет до 20 | `translation-canonicalization-worker` (`force_recanonicalize`, 40 с) | дедуп; ИИ только если после дедупа ≥ 2 кандидата | — | canonical_translation |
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
- 12.11 Цепочка `naob` при большом семействе (ниже, 472).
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

