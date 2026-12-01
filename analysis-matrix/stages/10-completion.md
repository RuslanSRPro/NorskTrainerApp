# 10 — Проверка завершения задачи

## Код [проверено частично]
`job-completion-auditor/index.ts` (страницы по 10, дообработка через ai-enrichment-worker, 2 прохода),
`_shared/completion-contract/v1/*` (контракт, runtime, evaluator), `get-job-status` (статус для приложения),
`job-completion-report`, SQL `get_completion_evidence_snapshot_v2`, `d10_ai_review_marked_v1`.

## Логика
- Пункт неполный (не хватает перевода / примера / форм) → дообработка.
- Слово с отметкой «на проверку», которому не хватает только перевода / примера → считается завершённым.
- (11.11) Выражение, дообработка которого закончилась решением проверки (D12), а не хватает только перевода /
  примера → завершённое (`review_marked_items`).
- Осталось неполное после 2 проходов → задача `needs_manual_review` (`supervisor_last_error`).

## Таблицы
`lexeme_processing_jobs.summary.completion_audit` (incomplete_items, review_marked_items …).

## Известные проблемы
- До 11.11 одно выражение без толкования валило задачу (gi beskjed).
- Слова «≈» теперь требуют пример → дообработка вызовет ИИ для старых «≈»-слов при их анализе (ожидаемо).

## История
C-1111-04, C-1111-07.

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-23 C-1123-07 (M117): guard processing jobs against item-ready completion. Проверка: 13 tests including9 old cases.
- 2026-11-23 C-1123-10 (M123): get-job-status: new job without supervisor row is running. Проверка: tests/completion-contract/job_status_policy_test.ts 2/2.
- 2026-11-23 C-1123-12 (M125): AI review decisions are review, not job failure. Проверка: tests/d10-review-decisions 5/5; 677: no failed review rows in periods C/D.

Сессия 17–18.11 (добавлено 25.11, C-1118-09; подробно — CHANGELOG 17.11, строки M):
- 2026-11-17 C-1117-20 (M062): прогресс задачи — «прислів'я» отдельной строкой. Проверка: временная база.
- 2026-11-26 C-1123-44 (M152): проблемные карточки считаются без полного чтения примеров (chunk_v3, сравнение v2 / v3 на выборке).
- 2026-11-26 C-1123-46 (M153): личность карточки — своя запись каталога нужна со словарём; обход проверяет обе стороны; 758 / 759 — 6 карточек скрыто.
- 2026-12-01 C-1201-05 (M206): Reference cards: translation required and missing translation shown. Проверка: suites unchanged; SQL anchors tested locally. [запись добавлена 01.12 по матрице]

## Итог задачи в `pipeline-supervisor` [проверено по коду 12.11]
Правила `needs_manual_review` — см. `stages/08` («Конец цепочек и итог задачи»): блокирующие пункты на
`admission_gate`, незавершённые после 2 проходов, **любой `failed` пункт / пропущенная страница / пропущенный шаг**,
3 сбоя оркестратора подряд, отказ контракта завершения (`contract_enforce`). Иначе `completed`.

## Что выполняется при смене статуса на `completed` / `needs_manual_review` (`updateJobStatus`, стр. ~574–700)
По порядку, внутри такта супервизора, ошибки только пишутся в журнал (задачу не валят):
1. `drainLexeme360Queue` — очередь обновления 360;
2. `d10_verify_bound_gray_cards_v1` — запись проверки серым карточкам с привязанной статьёй Ordbøkene;
3. `d10_log_job_content_changes_v1` — версии содержимого «после» (переводы, формы, примеры);
4. `d10_synonym_after_job_v1` — синонимы (этап 11), **в том числе при `needs_manual_review`**;
5. разбудить `synonym-verifier`, если ждут пары (до 15 с);
6. разбудить `expression-category-worker`, если есть очередь категорий (до 15 с).
При контракте завершения статус ставится дважды (сначала предварительный `completed`, потом итоговый) — шаги 1–6
выполняются оба раза (код называет их повторяемыми).

## Что сейчас считается проблемой — два вида

> **С 12.11 (C-1112-12, D10_job_continuity_v2) правила ниже изменены:** ни один шаг не останавливает задачу
> (оркестратор → лёгкий режим → пропуск стадии; шаги аудита пропускаются после попыток); задача, дошедшая до конца,
> всегда `completed` + `execution_completed` + отчёт (`problem_message`, списки, `audit_skipped_steps`,
> `orchestrator_light_mode` / `orchestrator_skipped`). `needs_manual_review` из супервизора больше не ставится.
 [проверено по коду 12.11, pipeline-supervisor]
**А. Задача останавливается на середине** (оставшиеся пункты не обрабатываются, итог `needs_manual_review`):
| # | Где | Условие |
|---|---|---|
| А1 | orchestrator | ответ `permanent_error` / `blocked_manual_review` (стр. ~888) |
| А2 | orchestrator | 3 временные ошибки подряд, в т. ч. таймаут (стр. ~911; 63b77ce6) |
| А3 | orchestrator / продвижение | продвижение застряло и закрыть застрявшие пункты не удалось (стр. ~1046; запасной путь) |
| А4 | конец цепочек | есть отметки «нет официальных форм» → этап `audit` пропускается (стр. ~1148, ~1285). Отметки `__d10_missing_official_forms__` в коде **никто не ставит** — ветка, вероятно, мёртвая |
| А5 | audit | проекция выражений / страница допуска / обновление корней — 3 неудачи (стр. ~1332–1405) |
| А6 | audit | `job-completion-auditor` ответил `permanent_error` (стр. ~1439) |
| А7 | контракт | ошибка вычисления контракта завершения (стр. ~776) |

**Б. Задача прошла до конца, но статус `needs_manual_review`** (все остальные пункты обработаны):
| # | Условие | В приложении |
|---|---|---|
| Б1 | пункт на `admission_gate` без причины «на проверку» (D12 GATE) и не служебное слово / проба | `review_items` / «Проблемні слова» |
| Б2 | после 2 проходов дообработки остались неполные пункты | `completion_audit.incomplete_items` |
| Б3 | любой `failed` пункт цепочки, пункт, не продвинутый после застоя, пропущенная страница, пропущенный шаг семейства | `enrichment_failed_items`, `promotion_failed_items`, `enrichment_skipped_pages` в summary |
| Б4 | контракт завершения не дал `allow_completed` | `completion_contract_enforcement` |

**Приложение** (`reading.tsx` стр. ~730, `AnalysisHistory.tsx` стр. ~111): `needs_manual_review` и
`execution_state = completed` → «Готово, часть слов на проверку» со списком; иначе — «Остановлена».
`execution_state` даёт `get_completion_evidence_snapshot_v2`: при `job.status = needs_manual_review` она возвращает
`needs_manual_review`, а не `completed` → **[проверено 475, 12.11]: все 10 последних задач `needs_manual_review` получают `execution_state = needs_manual_review`,
хотя 9 из них прошли до конца** → приложение показывает «Остановлена»; ветка «Готово, часть слов на проверку» не
срабатывает никогда. Задачи вида А и Б сейчас неотличимы ни в базе, ни в приложении.
