# db-live — живые определения из базы

Снимок того, что реально стоит в базе (не в файлах миграций). Выгружено 12.11.2026, см. `EXPORT.md`.

**Внимание (25.11): снимок устарел** — после 12.11 много функций менялось миграциями C-1112…C-1123. Брать текст
функции по живой базе (`pg_get_functiondef`, правило Q4). Обновить: запрос 465 + `Export-DbLive_v1.ps1`.

| Файл | Что внутри |
|---|---|
| `functions/<схема>.<имя>.sql` | живой текст функции (`pg_get_functiondef`), все перегрузки в одном файле |
| `migration-match.csv` | сверка с миграциями: `matches_last` — совпадает с последним CREATE; `differs` — патчилась на месте (DO-блок), текст миграции устарел; `matches_older` — совпадает с более старым CREATE; `live_only` — CREATE нет ни в одной миграции |
| `live-only.csv` | функции, созданные прямо в базе |
| `cron.csv`, `indexes.csv`, `triggers.csv` | задачи по расписанию, индексы и триггеры схем public и private |
| `EXPORT.md` | счётчики последней выгрузки |

Итог 12.11: 846 функций — 633 `matches_last`, 45 `differs`, 167 `live_only`, 1 `matches_older`.
Из функций анализа патчились на месте (брать только живой текст, Q4): `expand_multi_pos_occurrences_for_job`,
`d10_promote_gray_pos_clones_v1`, `d10_homograph_candidates_for_job_v1`, `d10_record_homograph_decision_v1`,
`d10_naob_split_candidates_for_job_v1`, `d10_record_naob_homograph_v1`, `bind_reviewed_ai_translation_v1`,
`bind_reviewed_ai_example_v1`, почти все `d10_synonym_*`. Только в базе: `build_text_analysis_result`,
`create_processing_job_from_text`, `create_source_checks_for_item/_job`, `extract_all_pos_from_source_evidence`,
`claim_job_orchestrator_run`, `claim_pipeline_supervisor_job`, `resolve_surface_form_v2`, `get_stranded_expression_candidates`
и др. (`live-only.csv`; заметная часть — теневой контур грамматики).

## Как обновить

1. Запрос `tools/465_d10_db_live_export_v1.sql` в редакторе SQL, лимит строк **No limit**, Export → Download CSV.
2. `powershell -ExecutionPolicy Bypass -File tools\Export-DbLive_v1.ps1 -ProjectRoot C:\Users\subbo\NorskTrainerApp`
   (берёт самый свежий CSV в «Загрузках»; сверяет количество со строкой meta; ничего не удаляет —
   файлы исчезнувших функций перечисляет в `EXPORT.md`).
3. `migration-match.csv` пересчитывает `tools/migration_match.py` (запускается из корня проекта).
4. Коммит: изменения в базе видны в истории Git как изменения файлов `db-live/`.

Правило Q4: перед правкой любой функции брать живой текст — отсюда (если выгрузка свежая) или `pg_get_functiondef`.
