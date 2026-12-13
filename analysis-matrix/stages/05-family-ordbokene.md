# 05 — Семейство из Ordbøkene (подстатьи)

## M302a · 13.12.2026 · Локальный пакет

Собственные статьи BM. Импорт без перезаписи, группировка по разделам, контекст и проверка показа. Node 165/165, SQL только на временных объектах. Не применено в Production. Старые строки требуют отдельной сверки. [C-1213-03](../decisions/C-1213-03-ordbokene-example-sections.md).


## Назначение
Для глагола-корня — выражения из подстатей его статьи Ordbøkene, привязка к корню для семейства 360.

## Код
job-orchestrator `runFamilyDictionaryStep` → SQL `d10_family_dictionary_roots_page_v2(job, limit)` (отбор корней) →
Edge `ordbokene-lexeme-pipeline-worker` → запись `d10_family_dictionary_record_v1`.
Связи подстатей: `ordbokene-sub-article-relation-worker` (кандидаты `ordbokene_expression_candidates`).

## Отбор корней [проверено по `20261107170000_d10_naob_family_v1`; живой текст сверить]
Пункт задачи: token, done, `semantic_audit`, `promotion_status='promoted'`, глагол; проверка Ordbokene done, found,
registered, whole_unit, ровно один `article_id` (или `article_selection='bound_lexeme_article_set'`).
`need_ordbokene`: нет привязки `ordbokene_parent_article` к этой статье и нет записи в журнале (done / failed / retry < 2 мин).

## Таблицы
`private.lexeme360_expression_roots_v1` (source_kind `ordbokene_parent_article`, `source_article_id`),
`private.d10_family_dictionary_runs_v1` (журнал), `ordbokene_expression_candidates`.

## Повторный анализ
**Не перезапускается**, если журнал `done` / `failed` или привязка уже есть. [проверено по тексту отбора]

## Известные проблемы
- 10.11: кандидаты ссылались на удалённые выражения → цепочка падала `EXPRESSION_CATALOG_ID_MISSING`;
  с 11.11 воркер пропускает (C-1111-05).
- brenne — образец правильного разделения: подстатьи 7434 → brenne, 7433 → brenne I.

## История
C-1111-05.

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-22 C-1122-04 (M093): Lexin own-card NAOB form comparison. Проверка: synthetic verified.

Сессия 17–18.11 (добавлено 25.11, C-1118-09; подробно — CHANGELOG 17.11, строки M):
- 2026-11-17 C-1117-11 (M140, M079): семейство существительного — член только со своим толкованием, не пословица и с ответом ИИ «ядро»; ответ приходил после задачи, семейство — только в следующем анализе. Заменено C-1118-05 (по источнику, без ИИ). Проверка: живой анализ hånd 18.11 — разрыв найден.

## Цепочка `ordbokene` (этап 08) и ошибка `has_expression_relations` — 12.11
`ordbokene-lexeme-pipeline-worker` (v4, `force_refresh: true` из цепочки): для слова-родителя вызывает по очереди
`ordbokene-sub-article-relation-worker` (шаг `has_expression_relations`), `ordbokene-article-ref-relation-worker`,
затем распознавание связей; любой `ok: false` шага останавливает воркер (`failed_step`). Для выражения из одного
слова и для самостоятельной статьи-выражения эти шаги пропускаются. [проверено: index.ts стр. 646–760, 870–910]
471: `failed_step: has_expression_relations` у leve (6 задач), bruke (2), finger (1). Воркер подстатей исправлен
11.11 (C-1111-05: отсутствующий id каталога пропускается, не валит). [проверить: были ли эти сбои после C-1111-05]
- 2026-12-02 C-1201-18 (M236): корни семейства — и прилагательные (подстатьи Ordbøkene их статьи). Проверка: локальный PostgreSQL 16.
