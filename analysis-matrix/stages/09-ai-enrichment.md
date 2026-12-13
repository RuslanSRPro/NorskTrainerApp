# 09 — ИИ: перевод, пример, «≈»

## M302a · 13.12.2026 · Локальный пакет

Собственные статьи BM. Импорт без перезаписи, группировка по разделам, контекст и проверка показа. Node 165/165, SQL только на временных объектах. Не применено в Production. Старые строки требуют отдельной сверки. [C-1213-03](../decisions/C-1213-03-ordbokene-example-sections.md).


## Код [проверено]
`ai-enrichment-worker/index.ts`, `pos-sense-guard.ts` (контекст статьи `loadSelectedContext`, проверка
`reviewGenerated`, `sourceSenseError`), `source-cascade.ts`, `homograph-translation-guard.ts`, `openai-json.ts`
(повтор слова), `expression-ai.ts` (выражения, OpenAI), `expression-quality.ts` (контекст выражения),
`_shared/ai-review-binding.ts`, `_shared/example-evidence.ts` (привязка доказательства).
Запись — напрямую из `ai-enrichment-worker`. SQL `bind_reviewed_ai_*` удалены 25.11 (C-1123-28): их вызывали только
ручные инструменты ai-example-review / ai-translation-review (теперь `_archive`).

## Контекст для ИИ
- Слово со своей статьёй: определения и примеры только этой статьи этой части речи; «jf. X» → `see_also` (D11).
- Несколько статей, карточка привязана к одной → её статья (`boundArticleContext`).
- «≈»-пути: привязка NAOB (определение статьи NAOB) / нет статьи (NAOB, Lexin, Wiktionary, Lexin_ru) / статья без
  толкования (каскад NAOB → Wiktionary → Lexin → ничего). Запрещено для второй карточки-омонима и группы омонимов.
- Омонимы: ограничение «не повторять переводы соседей, уточнение в скобках» (не источник смысла).
- Выражение: свои толкования Ordbøkene / NAOB; без толкования — «≈», если подтверждено целиком или синоним NAOB (D9).

## Генерация и проверка (D10)
Попытка 1: Gemini генерирует, Gemini проверяет. Отказ (`REVIEW_RETRY_REASONS`) → попытка 2: OpenAI генерирует с
причиной отказа, OpenAI проверяет. Попытка 2 не прошла только по примеру → попытка 3: только перевод (слова).
Запись: перевод → `entity_translations` (source `ai_fallback`), пример → `entity_examples`.
Отказ после повторов → `private.d10_ai_review_rejections_v1` (отметка «на проверку»).

## Повторный анализ
AI-строки без актуального доказательства проверки переписываются (Аудит, 15.10). С 26.10 цепочки задачи передают
`audit_rewrite_ai: true` (`ai-enrichment-worker` стр. ~2066): прежние AI-строки карточки не считаются готовыми даже с
принятой проверкой — ИИ пишет заново и заменяет (`ai_fallback` по языку); строки Lexin / ручные не трогаются, язык,
где они есть, ИИ не вызывает. [проверено 12.11]
Слово с отметкой «на проверку» (`d10_ai_review_rejections_v1`) **не пропускается**: воркер отметку только пишет
(`d10_record_ai_review_rejection_v1`) и снимает при успехе (`d10_clear_ai_review_rejection_v1`, стр. ~1886) — при
каждом Аудите такое слово снова идёт в ИИ. Отметка влияет только на аудитор (10). [проверено grep 12.11]

## Известные проблемы
- si (сущ.) «десятка» (11.11) — ссылка «jf. ti» как толкование; исправлено D11, слово не перепрогонялось.
- Модель генерирует и сама одобряет (GPT на повторе) — следить.

## Правила
D8, D9, D10, D11, D12.

## История
C-1110-01, C-1110-10, C-1111-01, -02, -03, -08, -11.

Добавлено 25.11 при сверке матрицы (подробно — CHANGELOG, строки M):
- 2026-11-22 C-1122-03 (M092): requested-field review. Проверка: synthetic verified.
- 2026-11-22 C-1122-09 (M098): reviewer feedback survives expression retry. Проверка: code/type checked.
- 2026-11-22 C-1122-10 (M099): 2-star exact source usage translates approximately. Проверка: real fixtures + live stars verified.
- 2026-11-22 C-1122-12 (M101): empty success reason accepted. Проверка: reproduced locally.
- 2026-11-22 C-1122-13 (M102): morphology/source-context compatibility. Проверка: source fixtures + regression tests.
- 2026-11-22 C-1122-15 (M104): scoped expression check read; retain refusal. Проверка: mock query/error tests; focused EXPLAIN.
- 2026-11-22 C-1122-17 (M106): release fixed pair after newer joint refusal. Проверка: 12 new + regression tests; type check.
- 2026-11-22 C-1122-18 (M107): literal highlight repair and explicit repetition. Проверка: 106 tests + type check.
- 2026-11-23 C-1123-11 (M124): expression AI call size 3; orchestrator deadline 32 s. Проверка: queries 663/664: retries 10 min -> 2.7 min.
- 2026-11-23 C-1123-13 (M126): in-call AI retry only within 18 s of the call. Проверка: 683: expression AI avg 16 s, max below deadline.
- 2026-11-24 C-1123-16 (M129): diagnostics: pending highlight reason, worker_calls. Проверка: tests/highlight-pending-reason 5/5; live 683 (3 runs).
- 2026-11-24 C-1123-17 (M130): example pattern: optional groups with slot; model highlight repair split once. Проверка: tests/example-pattern-groups 5/5; 684: 17 lemmas; live pending.
- 2026-11-24 C-1123-18 (M131): latest expression source check in two steps. Проверка: tests/expression-source-check 3/3; 687: ~4.4 GB temp before; live pending (688).
- 2026-11-25 C-1123-26 (M139): highlights: kept-example repair, adjacent fragments merged, no infinitive å. Проверка: tests/highlight-tidy 5/5; live 683 pending.
- 2026-11-25 C-1123-27 (M144): принятый ответ без причины — фиксированная причина (запись больше не отклоняет его как AI_REVIEWED_CONTENT_MISMATCH); ошибка записи называет условие. Проверка: tests/c1123-27-review-reason 7/7; живая — прогон 7 слов + 704.
- 2026-11-25 C-1123-28 (M019, M145): убраны ai-example-review / ai-translation-review и SQL bind_reviewed_ai_*. Проверка: вызовов нет (код, cron, SQL, приложение, скрипты); миграция с защитой и копией текстов.

Сессия 17–18.11 (добавлено 25.11, C-1118-09; подробно — CHANGELOG 17.11, строки M):
- 2026-11-17 C-1117-06 (M018): второй перевод — только для другого значения основы. Проверка: tests/second-translation.
- 2026-11-17 C-1117-07/08 (M141): метки Ordbøkene по справочнику понятий; толкование из ссылок — see_also. Проверка: тесты на фикстурах lyse, ta, stråle.
- 2026-11-17 C-1117-19 (M018): главное значение не выбирается предложением (флаг `MAIN_SENSE_BY_SENTENCE_ENABLED = false`). Проверка: tests/main-sense.
- 2026-11-17 C-1117-21 (M069, M070): проверка частотности ИИ главного значения. Проверка: живая — sette → «ставити», vare → «товар».
- 2026-11-17 C-1117-25/26 (M018, M143): прежнее главное значение держится только при принятой проверке, в основе, без дублей и ограничительной метки. Проверка: тесты; 611 / 612.
- 2026-11-18 C-1117-29 (M076): пример выражения публикуется отдельно, если G7 сохранила переводы. Проверка: 614 (было 17 NOT_REVIEWED).
- 2026-11-18 C-1117-30/31 (M018): ответ ИИ приводится к правилам; «;» в переводе → AI_SINGLE_TRANSLATION_REQUIRED. Проверка: тесты; 616 / 617.
- 2026-11-18 C-1117-35/36 (M018): единое правило выделения; G7 сохраняет старые перевод и пример. Проверка: тесты; живая — после деплоя.
- 2026-11-25 C-1123-30 (M147): authoritative_ai_fallback пропускает пункт с неподтверждённой частью речи (no_data / pos_unconfirmed_skipped). Проверка: tests/c1123-30-pos-unconfirmed 3/3.

Сессия 26–27.11 (сводка — sessions/D10_handoff_2026-11-27.md; подробно — CHANGELOG, строки M):
- 2026-11-26 C-1123-48 (M155): одна основа «значение карточки» (d10_card_translation_basis_v1) для показанного примера, якоря примера ИИ, шага 12 и удаления. Проверка: bry вживую.
- 2026-11-27 R3 (M160): значение статьи Ordbøkene, заданное одним синонимом («= brevveksling»), сохраняет ID, место и примеры; «jf.» / «se» — see also. Проверка: тест r3, ordbokene-labels.
- 2026-11-27 R2+R8 (M161): ожидаемое основное значение по сегодняшней основе (упорядоченная — первое обычное; прежний выбор только у неупорядоченной); G7 до проверки — оставить / переставить / заново; запись main_sense. Проверка: тест r2, main-sense / expression-g2 обновлены намеренно.
- 2026-11-27 R4 (M162): толкования выражения из Ordbøkene / NAOB — записи значений с адресом (два и больше); старая строка без адреса проверяется как ожидаемое значение. Проверка: тест r4.
- 2026-11-27 R6/R7 (M164): связь-синоним NAOB — подсказка смысла и при подтверждении «≈» выражения; запись Lexin с одним украинским толкованием — запись значения; источник слова без толкования — по содержанию (cascade_choice). Проверка: тест r6-r7; масштаб — 782.
- 2026-11-27 G7 UK/EN (M165): пары собираются по адресу во всех ветках. Проверка: тест r2.
- 2026-11-27 C-1127 (M166–M168): одно правило «пример карточки» для показа, Lexeme360, удаления и обогащения; непроверенная переведённая пара — кандидат на проверку против текущего перевода; ускорение основы (две индексные ветки); порядок — пример, передающий перевод карточки; непереведённая фраза словаря — последней; старый пример ИИ без записи проверяется. Миграции 20261127150000 / 160000 / 180000. Проверка: синтетика на настоящих функциях, 787 / 790 / 792 вживую, тесты c1127.
- 2026-11-27 R8 выражения (M169): main_sense и в строках перевода выражений. Проверка: ждёт 794 (synge på siste verset).
- 2026-11-27 C-1127 G7 (M170): основная пара старых строк без адресов / неравных — на проверку (ранг 1); перевод слова пишется одной транзакцией для обоих языков (20261127190000). Проверка: функция на локальном Postgres; тест r2; живая — первый анализ карточки старого вида.
- 2026-11-27 C-1127 v7 (M171): Lexeme360 — фраза без перевода только если у карточки нет переведённого примера (регрессия v4). Проверка: локальный Postgres; живая — synge в 360.
- 2026-11-27 (M172): Lexin idiom UK and EN equivalents preserve parenthesized content; Norwegian heading matching still uses the parsed expression. Проверка: local patch. [запись добавлена 01.12 по матрице]
- 2026-11-27 (M173): Linked active expression candidates use the stored card tier and open by lexeme ID from usage evidence upwards. Проверка: local patch. [запись добавлена 01.12 по матрице]
- 2026-11-28 (M174): Completed weak-evidence checks for existing active expressions enter enrichment; page and primary item share eligibility. Проверка: Production SQL verified: seven gray items selected. [запись добавлена 01.12 по матрице]
- 2026-11-28 (M175): Verify source participants in Norwegian examples and preserve them in Ukrainian. Проверка: Production worker v219. [запись добавлена 01.12 по матрице]
- 2026-11-29 (M183): translation structure audit 29.11. Проверка: 135 functional tests passed; one script; one suite not run. [запись добавлена 01.12 по матрице]
- 2026-11-29 (M184): mixed expression translation bases. Проверка: reproduced function mismatch; no wrong live publication proved. [запись добавлена 01.12 по матрице]
- 2026-11-29 (M185): optional variants reject own NAOB definition. Проверка: three reproduced function mismatches. [запись добавлена 01.12 по матрице]
- 2026-11-29 (M186): cross evidence coverage. Проверка: bounded functional coverage; not end-to-end. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-01 (M188): Invariable form evidence for example review. Проверка: mock reviewer+negative tests; accepted old pair not proof of fresh review. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-01 (M189): No-gloss refusal retains identity evidence. Проверка: functional test and live refusal diagnostic with article 18087. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-01 (M190): Same main sense across retained and generated languages. Проверка: functional tests; live cross-language conflict outcome pending. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-01 (M191): Repeated Lexin texts already deduplicated for display. Проверка: read-only live SQL; no runtime change. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-01 (M192): English examples and accepted bare example not defective. Проверка: read-only SQL+negative tests; no runtime change. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-03 (M198): Recheck carried Lexin example after rule change. Проверка: old-version and current-version carry tests. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-05 (M202): Code check: expression meaning never given as the word's meaning. Проверка: 7 new tests; frisk refused; bare verb kept; all suites unchanged. [запись добавлена 01.12 по матрице]
- 2026-12-01 C-1201-06 (M216): подтверждённый отказ «нет своего значения» снимает ИИ-перевод и ИИ-пример карточки (резерв), вместо G7. Проверка: локальный PostgreSQL 16 (frisk снят, fremst не затронут), 3 теста.
- 2026-12-01 C-1201-07 (M218, M219): выражение без подтверждения целиком получает путь «≈» с честными отказами (`NOT_A_FIXED_EXPRESSION`, `MEANING_UNKNOWN`); старое ИИ-обогащение, не прошедшее проверку, при неудаче новой генерации снимается с резервом (вместо «≈»); снятие только по настоящему вердикту. Проверка: 8 тестов, локальный PostgreSQL 16, наборы без изменений.

- 2026-12-05 C-1205-01 (M251–M253): явные отсылки NAOB на выражение доходят до основания перевода; проверка выражений v3. Проверка: 25 тестов; выложено v235; живой анализ 05.12: en sterk en исправлен (971).
- 2026-12-05 C-1205-02 (M254): аудит выбранного содержимого карточек `tools/C-1205-02-selected-card-content.sql` (штатные селекторы приложения).

### 06.12.2026 — C-1206-02 (D72, M257–M258)
Перевод ≈ подтверждённого слова и части речи без своего толкования остаётся допустимым; пример должен соответствовать смыслу. Отдельные критерии качества обязательны только для запрошенных переводов. Целевые тесты: 36/37, ответы моделей подставлены; старый тест области полей расходится с кодом по example. Локально, без выкладки. Подробности: ../decisions/C-1206-02-quality-review.md.

### 06.12.2026 — C-1206-02: выкладка проверки качества

Выложены ai-enrichment-worker v236, lexin-example-translation-worker v30, lexical-worker v143; общий код согласован. 79 тестов и Deno check трёх функций прошли. Реальное качество требует нового анализа; M258 открыта. Подробности в decisions/C-1206-02-quality-review.md.

- 2026-12-06 C-1206-05 (M261, D75, D70): одна основа значения выражения, остальные словари — `hint_definitions`; два перевода только по двум значениям основы; единое прочтение скобок `unitSpellings`.

- 2026-12-07 C-1206-07 (M263, D77): `AI_REVIEW_PROTOCOL_ERROR` (нет / несколько вердиктов, чужая лемма или часть речи, нет причины) вместо `AI_POS_SENSE_REVIEW_REJECTED`, тот же один повтор, не снимает старое содержимое; причина отказа выражения — решившая проверка (качество: `TRANSLATION_QUALITY_FAILED: критерии`); `generation_requests` — запрос генератору как отправлен (поставщик, модель, попытка, версия правил; > 12 000 символов — начало + `truncated`).

- 2026-12-07 C-1206-07b (M263): одиночный путь (`processSingleCandidate`) записывает каждый запрос генерации до отправки и при отказе отдаёт ту же полную запись, что пакетный (`refusal-entry.ts`, `AiRefusalError` → `errors[]` ответа).

12.12.2026 C-1212-01: технические исключения подготовки/проверки G7 становятся per-item retry без генерации; 15 тестов и типы двух потребителей проходят. Аудит одного языка остаётся открытым. Подробно: decisions/C-1212-01-g7-technical-deferral.md.

12.12.2026 C-1212-01 (919f88c) выложен: ai-enrichment-worker ACTIVE v266, verify_jwt=false сохранён. Миграций и анализа нет. ai-review-experiment проверен типами, но index.ts воркера не импортирует и в этой выкладке не менялся. Живой журнал повторов и аудит одного языка остаются открытыми.

12.12.2026 C-1212-02 локально: G7 проверяет старый ИИ-перевод одного запрошенного языка при сохранённом словарном втором языке; публикация только запрошенного. 33 теста и deno check проходят. Не выложено; живой контроль ожидается. Подробно: decisions/C-1212-02-single-language-audit.md.

C-1212-03 · M296 (12.12.2026) — обязательное продолжение при публикации выражений и повторное использование отказа перевода после отказа примера. 93/103 до исправления, 103/103 после, локально с имитацией RPC и моделей. См. decisions/C-1212-03-g7-publication.md.

12.12.2026 · C-1212-04 · M297 — при ошибке чтения перевода и неподтверждённой записи проверки словарного примера откладывается только затронутая карточка. 112/112 локально с имитацией. См. decisions/C-1212-04-example-confirmation.md.

12.12.2026 · C-1212-05 · M298 — открыт аудит актуальности переводов. M299 — выражение сохраняет доступный второй язык с его собственным адресом при дополнении UK или EN. См. decisions/C-1212-05-retained-language.md.

12.12.2026 · M301 · Единая запись перевода и пары с примером. 139/139 Node, deno check PASS на Windows. В pg_temp 16 публикаций, 16 повторов, 170 отказов, 16 контролей без перестановки. Откат подтверждён. См. decisions/C-1212-07-rank-collision.md.

12.12.2026 · M301e · PASS на сервере Production в pg_temp. 8 совместных записей, 36 проверок отката, предыдущие сценарии M301b/d. Временные объекты удалены откатом. 7/7 контрольных сумм рабочих функций совпали.

12.12.2026 · M301d · PG17 PASS в изоляции, 8 пар, 8 повторов, 80 отказов и 2 старых примера. Совместная запись с примером открыта.

12.12.2026 · M301a–c · Прототип выбора и перестановки проверен раздельно. 136 тестов Node, deno check, PostgreSQL 17, 28 проверок отката. Открыт случай Lexin без адреса. См. decisions/C-1212-07-rank-collision.md.

12.12.2026 · M301 · PostgreSQL 17 с M300 воспроизвёл 4 конфликта ключа и 4 записи двух текстов с общим sense_ref. Исправление открыто. См. decisions/C-1212-07-rank-collision.md.

12.12.2026 · M300 · C-1212-06 — защита ранее принятого второго AI-перевода при записи только первого ранга одного языка. PostgreSQL 17 — запись и откат в изолированной БД прошли. В Production не применено. См. decisions/C-1212-06-preserve-rank2.md.
