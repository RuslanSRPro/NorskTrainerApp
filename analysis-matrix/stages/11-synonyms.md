# 11 — Синонимы

## Назначение
Найти кандидатов в синонимы для карточек задачи, довести целевые слова до полных карточек (дочерние задачи),
проверить пары (ИИ) и опубликовать связи (чистые / контекстные / односторонние, D13).
[проверено по живым текстам 12.11: `d10_synonym_after_job_v1` (патчилась на месте), `d10_synonym_dispatch_v1`
(патчилась на месте), `d10_synonym_bm_tick_v1`, `synonym_refresh_drain_v1`]

## Поток
1. **После задачи** — `d10_synonym_after_job_v1(job)` (вызов после завершения задачи [проверить: кто вызывает — 10]):
   - `d10_synonym_collect_job_v1` — кандидаты NAOB (толкования-ряды синонимов, этап 08 цепочка `naob_synonyms`);
   - `d10_synonym_bm_collect_job_v1` — кандидаты Bokmålsordboka (пункты толкования из списка слов), ошибка не валит задачу;
   - **обычная задача**: кандидаты этой задачи (глубина 0) **всегда** отправляются снова в дочернюю задачу, даже если
     цель готова (правило 02.11 на время тестов, «force dispatch»); ожидающие пары помечаются `superseded`;
     у карточек задачи снимается отметка «отложено» (`d10_deferred_enrichment_v1`), если задача `completed`,
     семейство завершено и все цепочки done / no_data;
   - **дочерняя задача** (`input_type='synonym_candidate'`): кандидаты → `enrichment_done`; карточки, созданные ею,
     получают отметку «отложено: family_360» — у них нет семейства и своих синонимов (нет цепочки).
   - `d10_synonym_dispatch_v1` → `d10_synonym_prepare_for_job_v1` (пары на проверку).
2. **Дочерние задачи** — `d10_synonym_dispatch_v1`: только кандидаты глубины 0, активные, текущей версии;
   цель, которая уже есть готовой карточкой, → `skipped_ready` (кроме принудительной отправки выше);
   ограничения `synonym_pipeline_config`: `pipeline_enabled`, `daily_job_limit`, `max_concurrent_jobs`,
   `dispatcher_batch_size`. Дочерняя задача создаётся прямо в `lexeme_processing_jobs` (как список слов: по пункту
   на известную часть речи) и идёт обычным конвейером (без семейства 360).
3. **Проверка пар** — `synonym-verifier` (Edge, будится из cron), `d10_synonym_lease_pairs_v1`,
   `d10_synonym_record_decision_v1`; модель — GPT-6 Luna (решение 04.11) [проверить по коду synonym-verifier].
4. **Обновление связей** — `synonym_refresh_drain_v1` (cron каждые 30 с, до 100 карточек): очередь изменений карточек
   `private.synonym_card_change_queue_v1` → пересчёт связанных кандидатов и пар.

## Фоновый обход базы — `d10_synonym_bm_tick_v1` (cron каждые 5 мин, timeout 120 с)
Если `synonym_bm_config_v1.enabled = false` — только обслуживание (`d10_synonym_maintenance_v1`).
Если включён: а) слова, ждавшие статью; б) **обход всей базы**: новые слова verb / noun / adjective / adverb,
частые первыми, дневной лимит `daily_word_limit`, `words_per_tick`; в) скачать недостающие статьи
(`ordbokene-article-fetcher`); г) отправка и подготовка пар (до 200 за такт); д) разбудить `synonym-verifier`.
**Состояние [проверено 474, 12.11]:** `enabled = false` с 10.11 18:26 (Осло) → сейчас только обслуживание;
`after_analysis_enabled = true` (кандидаты Bokmålsordboka после анализа собираются); `synonym_pipeline_config`:
`pipeline_enabled = true`, `daily_job_limit` 150, `max_concurrent_jobs` 1, `dispatcher_batch_size` 15,
`max_auto_origin_depth` 0, `publish_verified_only = false`. **Факт по времени:** в окно перегрузки 10.11 13–16 ч
обход базы ещё был включён (выключен в 18:26); запуск без времени окончания (468) начался ≈16:00. Связь не доказана. 468: 561 запуск за 48 ч, 38 сбоев `job startup timeout`, один запуск без времени окончания.

## Таблицы
`synonym_candidate_queue` (source_entity, target_text, target_kind, naob_slug, naob_gloss, bm_gloss_id, stage1_status,
dispatch_status pending / in_child_job / enrichment_done / skipped_ready, child_job_id, origin_depth, source_job_id,
verification_evidence), `synonym_pair_v1` (status queued / retry_wait / superseded …, lease), `synonym_pipeline_config`,
`synonym_bm_config_v1`, `synonym_bm_word_v1`, `private.synonym_collection_budget_v1`,
`private.synonym_card_change_queue_v1`, `private.d10_deferred_enrichment_v1`, `private.synonym_job_retry_v1`.

## Повторный анализ (Аудит)
Да, по правилу тестов: каждая текстовая задача заново отправляет цели своих кандидатов в дочерние задачи и
перестраивает пары. Дочерние задачи не порождают своих (глубина 1).

## Нагрузка
Каждая текстовая задача порождает дочернюю задачу (полный конвейер для целей). `synonym_refresh_drain_v1` каждые 30 с.
`d10_synonym_bm_tick_v1` до 118 с за вызов (454, 11.11).

## Правила
D13; D9 (синоним NAOB как опора «≈» выражения).

## История
- 27.10 дочерние задачи; 30.10 кандидаты Bokmålsordboka; 02.11 принудительная отправка и `max_concurrent_jobs`;
  04.11 проверка — GPT-6 Luna; 10.11 фоновые очереди (`20261110150000`).
- 12.11 этап описан по живым текстам (C-1112-10).
- **С 12.11 (C-1112-18):** `d10_synonym_dispatch_v1` считает дочернюю задачу идущей, пока стадия супервизора не
  `done` / `needs_manual_review` (раньше — по `finished_at` / статусу, которые пересчёт ставит до конца обогащения).

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-22 C-1122-11 (M100): freeze stage2 synonyms; manual unresolved. Проверка: DB rollback tests + type check + 5 tests.
- 2026-11-22 C-1122-16 (M105): synonym lookup excludes inactive cards. Проверка: live eligibility + function guards.
- 2026-12-02 C-1201-09 (M223, M224): дочерних задач нет — раздача и главные слова откладывают кандидата (только вручную, C-1122-11); ручной запуск — обычный анализ из «Проблемні слова». Проверка: локальный PostgreSQL 16 на живых текстах, 5 тестов.
