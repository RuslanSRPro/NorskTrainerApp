# tools

- `465_d10_db_live_export_v1.sql` — чтение: функции public/private, cron, индексы, триггеры + строка meta со счётчиками.
- `Export-DbLive_v1.ps1` — раскладывает CSV запроса 465 в `db-live/` (без ключей, ничего не удаляет).
- `migration_match.py` — сверяет `db-live/functions` с телами CREATE в `supabase/migrations` → `db-live/migration-match.csv`.

Повторяемые диагностические запросы (442, 443, 452, 454, 460–465) лежат в «Загрузках» пользователя.
- `1147_audit_export_v1.sql` + `audit_read_v1.py` — выгрузка последнего аудита одной ячейкой и краткая сводка (правило Q15).
