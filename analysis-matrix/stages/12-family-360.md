# 12 — Семейство 360 в приложении

## Код [проверено, живой текст]
`get_lexeme360_ready_expressions_v2(card)`: корни `private.lexeme360_roots_for_lexeme_v2(card)` (сама карточка,
если к ней что-то привязано, + корни выражений) → `private.lexeme360_expression_roots_v1` → `expression_catalog`
(verification_status multi_source / authoritative / usage_verified, отображаемый подтип, активная запись выражения).
`get_lexeme360_root_options_v1`, `get_lexeme360_examples_v1`, `get_lexeme360_candidate_display_v1`.
Обновление снимков: `lexeme360_refresh_drain_v1` (cron 30 с).

## Важно
`expression_catalog.lexeme_id` указывает на собственную запись выражения (pos expression), а не на корень.
Семейство определяется привязками (05, 06). Корни по карточке выбираются правильно (hete / hete II — разные).

## Известные проблемы
hete: привязки NAOB перемешаны (см. 06). Проверка: запрос 460.

## Очередь пересчёта 360 (проверено по живым текстам 12.11)
Назначение: приложение читает готовые поля карточки `lexemes.lexeme360_ready_count / candidate_count / available`
(`services/api.ts`) — иконка 360 без постоянных запросов из приложения. Эти поля считает `private.lexeme360_calc_v1`.
- Наполняют очередь `private.lexeme360_refresh_queue_v1` триггеры: `refresh_lexeme360_expression_update_batch_v1`
  (изменение в `expression_catalog` полей lexeme_id, verification_status, lemma, expression_subtype, ordbokene_status,
  ordbokene_article_id, **verification_evidence**), `refresh_lexeme360_expression_v2` (вставка / удаление выражения),
  привязки `lexeme360_expression_roots_v1`, `d10_lexeme360_card_roots_v1` (is_learning_lexeme / dictionary_status).
- **Множитель:** на изменение одного выражения ставятся в очередь корень **и карточки всех выражений этого корня**
  (для gå — ≈163 строки). Когда выражения меняются отдельными операторами (по одному), это 162 × 163 ≈ 26 тыс. строк
  за задачу; отсюда 144 тыс. вставок / удалений (477).
- Разбор: `lexeme360_refresh_drain_v1` (cron каждые 30 с, до 300 карточек, 20 с бюджет; дубли сливаются по карточке)
  + `drainLexeme360Queue(job)` в супервизоре при завершении задачи. 468: 6 302 запуска за 48 ч, в среднем 1,0 с.
- Очередь — «только добавление» без уникального ключа намеренно (записи не ждут друг друга). Простое «не добавлять,
  если уже в очереди» небезопасно: изменение, которое ещё не зафиксировано, может потеряться, если разбор успеет
  раньше. Это не старый мост, а действующий механизм готовых данных для приложения.
- **С 12.11 (C-1112-17, D10_lexeme360_queue_narrow_v1/v2):** триггер ставит в очередь только корень и изменённые
  карточки; разборщик добавляет родню корня в расчёт сам (один раз за проход), занятую родню ставит на следующий
  проход. Тест 484: 1 строка → 99 карточек, 0 расхождений.

## История
Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-22 C-1122-20 (M108): prefix-equivalent canonical expression lookup. Проверка: 6 tests + type check; own DB IDs audited.
- 2026-11-22 C-1122-19 (M109): canonical example follows explicit displayed sense. Проверка: live stri RPC + rollback fixture checks.
- 2026-11-22 C-1122-19 (M110): dictionary translation beats current expression AI. Проверка: rollback expression priority check.
- 2026-11-23 C-1123-02 (M112): secure expression lookup and cached ID resolution. Проверка: 11 client tests; role checks.
- 2026-11-23 C-1123-14 (M127): get_lexeme360_examples_v1 display rule. Проверка: live 672 (kjenne + 5 duplicate cards).
- 2026-11-24 C-1123-21 (M134): search by a Russian word. Проверка: d10-read-preview 16/16 + 5/5; device confirmed 24.11 after eas update.
- 2026-12-01 C-1201-05 (M203): Opened card is not a member of its own 360 family. Проверка: local PostgreSQL 16 test: anchors + semantics + rerun no-op. [запись добавлена 01.12 по матрице]
- 2026-12-02 C-1201-18 (M236): иконка 360 и для прилагательного (`isLexeme360RootPos`).
- 2026-12-06 C-1206-01 (M256): открытие 360 из выражения — отмена устаревшего кадра прокрутки, scrollToOffset. Проверка: 3 теста; iOS cf3a527d; на телефоне ожидается.
