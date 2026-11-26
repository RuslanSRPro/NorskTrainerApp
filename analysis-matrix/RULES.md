# Правила

Номера используются в `matrix.csv`, файлах этапов и CHANGELOG.

## W — взаимодействие

- **W1** Не придумывать ответы, не обманывать, не скрывать. Не знаю — сказать и проверить.
- **W2** Прежде чем исправлять, убедиться в точности ошибки на данных: запрос, живой текст функции,
  воспроизведение тем же кодом. Не строить правку на догадке.
- **W3** Сначала превью: что будет изменено, почему, что затронет. Делать после согласия.
- **W4** Искать лучшее устойчивое решение, а не заплатку на одно слово.
- **W5** Не удалять и не ломать то, что работает; менять только нужное; перед изменением — резервная копия
  (файлы `*.bak`, строки базы — `private.*_backup_*`).
- **W6** Всегда проверять целостность и отказоустойчивость: кто ещё использует изменённое, что переразвернуть,
  не появится ли нагрузка на базу, что будет при сбое на середине.
- **W7** Найденное по пути — сообщать и обсуждать, не чинить молча.
- **W8** Признавать свои ошибки сразу и прямо.
- **W9** Эффективность: без лишних тяжёлых запросов и фоновых опросов.

## Q — запросы, миграции, скрипты

- **Q1** SQL и PowerShell — готовые к запуску, без ручных правок.
- **Q2** Диагностика — только чтение, лёгкая, с `statement_timeout`.
- **Q3** Изменения — миграцией в `supabase/migrations`, защищённой: точка привязки совпадает ровно один раз,
  иначе ничего не меняется; повторный запуск безопасен; в конце отчёт.
- **Q4a** (12.11) Многострочные точки привязки сравнивать **без CR** с обеих сторон: живые тексты бывают с CRLF и LF,
  а вставка скрипта через буфер обмена превращает LF скрипта в CRLF (v1 очереди 360 остановилась на этом).
- **Q4** Функцию в базе править по её **живому** тексту (`pg_get_functiondef`), не по старому файлу миграции
  (11.11 точка привязки не нашлась именно из-за этого).
- **Q5** Исправленный / перевыпущенный файл получает новый номер и имя.
- **Q6** Файлы — в «Загрузки». Для сохранённых — команда в буфер:
  `Get-Content -Raw -Encoding UTF8 "$env:USERPROFILE\Downloads\<файл>" | Set-Clipboard`.
  Миграции — тот же вид с путём `C:\Users\subbo\NorskTrainerApp\supabase\migrations\<файл>`.
- **Q7** Развёртывание: `supabase functions deploy <функция>` — для всех функций, использующих изменённый общий файл.
- **Q8** PowerShell: `-ProjectRoot`, UTF-8; сообщения коммита только ASCII (PowerShell 5 читает скрипт без BOM
  в старой кодировке).
- **Q9** Ключи и токены не выводить (скрипты читают `.env.local`). E-mail пользователя — личные данные.
- **Q10** Редактор SQL показывает только последний результат — проверки давать отдельными файлами или `UNION ALL`.
- **Q11** (12.11) PowerShell → REST API (`/rest/v1/...`) с секретным ключом: задавать `-UserAgent` скрипта
  (например `NorskTrainer-Test/1.0`). Windows PowerShell шлёт «браузерный» User-Agent, и API отказывает секретному ключу
  («Forbidden use of secret API key in browser»; ключ не скомпрометирован). Вызовы `/functions/v1/` это не проверяют.
- **Q12** (12.11) Журналы функций — не SQL Editor, а Logs → **Explorer**: одна таблица `logs`, поле `source`
  (`function_edge_logs` — вызовы: «POST | код | адрес» в `event_message`, подробности в `log_attributes`;
  `function_logs` — вывод функций; `edge_logs` — шлюз). Обязателен `LIMIT`; время — переключателем над редактором
  (или параметры адреса `its` / `ite`). Хранение журналов ограничено — смотреть в тот же день.

- **Q13** (18.11) Применена ли миграция: метка / ключ в живой функции не всегда отличает версии — v2 могла поставить
  ту же метку, что v1 (так 18.11 по ошибке закоммичена неприменявшаяся `20261112120000_…queue_narrow_v1`). Перед
  коммитом или повтором сверяться с CHANGELOG / HANDOFF: какая версия применена, какая заменена.
- **Q14** (18.11) Дифф собирать только на свежих файлах проекта: перед правкой скопировать их во временную копию и
  сверить — пользователь меняет файлы сам. Концы строк сохранять (Python `newline=''`, замена с `\r?\n`).
  Перед выдачей — `git apply --check` на проекте.
- **Q15** (18.11) Дифф применяется один раз. «trailing whitespace» при применении = применилось; «patch does not apply»
  / «already exists» при повторе — ожидаемо, не ошибка.

## P — платформа (12.11)

- **P1** Supabase ограничивает вызовы **функция → функция**: 30 на цепочку вызовов за 60 с (все вызовы, начатые одним
  вызовом, — один бюджет), сверх — `RateLimitError { retryAfterMs }`. Вызовы внешних сайтов и входящие не считаются.
  Поэтому: в горячих путях не вызывать свои функции по HTTP на каждый пункт — общий модуль (`_shared`) или пакет
  (`items[]`) одним вызовом; если вызов всё же упёрся — отвечать 429 + `retry_after`, а не 500.
  [проверено 12.11: docs + `function_edge_logs` задачи ceb88be2]

## D — предметные правила анализа

- **D1** Часть речи ИИ не придумывает. Новая карточка части речи — только при зарегистрированной статье словаря
  этой части речи (`registered_entry = true` и `pos_match = 'match'`; Ordbøkene, NAOB, Lexin; Wiktionary пока нет).
  [проверено: `d10_gray_clone_pos_evidence_v1/v2`, 10.11]
- **D2** Серая карточка = низкий уровень проверки (растёт по мере появления источников), а не «вне обучения».
- **D3** Строгие правила сейчас — чтобы накопить чистую базу; проблемное разбирать потом.
- **D4** «Аудит» = полная перезапись результатов слова. [на 11.11 НЕ выполняется полностью — см. HANDOFF]
- **D5** Отдельно отправленное слово (`mode='word_list'`) получает все свои части речи; правило пропуска
  (`analysis_skip_config_v1.skip_since` = 08.11) на списки слов не действует.
- **D6** R8 / R9 (омонимы одной части речи): одинаковые формы → одна карточка, остальные статьи — запись-решение
  без карточки (R8); разные формы → своя карточка с римским номером (R9); разные формы, то же значение
  (вариант / ссылка на главную) → `skipped` + «на проверку». Скрытых подчинённых карточек нет.
  [проверено: `_shared/d10-homograph-cards.ts`, `private.d10_homograph_article_decisions_v1`]
- **D7** Существительное без статьи Ordbøkene делится по статьям NAOB тем же правилом.
  [проверено: `20261024100000_d10_naob_homographs_v1`]
- **D8** Каждая карточка получает контекст только своей статьи своей части речи; переводы соседних карточек-омонимов —
  только чтобы не повторять, не источник смысла. [проверено: `ai-enrichment-worker`, `homograph-translation-guard.ts`]
- **D9** «≈» (низкая надёжность, рекомендована проверка): слово без статьи / статья без толкования / привязка к
  статье NAOB; выражение, подтверждённое словарём целиком, но без толкования; выражение, которое NAOB назвал
  синонимом слова (значение корня). Все «≈» получают перевод + пример + перевод примера; заметки не генерируются.
  Выражения, только упомянутые в тексте без связи, — не «≈», остаются в проблемных. [11.11]
- **D10** ИИ: первая попытка — Gemini генерирует, Gemini проверяет; при отказе — повтор: OpenAI `gpt-6-luna`
  генерирует с причиной отказа и проверяет. Выражения — всегда OpenAI. Защита записи принимает `gemini` и `openai`.
  Если не проходит только пример — перевод записывается отдельным проходом. [11.11]
- **D11** Ссылка «jf. X» (толкование = только ссылка на статью) — `see_also`, никогда не значение. [11.11]
- **D12** Решения о слове, а не сбой задачи (`_shared/d10-review-decisions.ts`): GATE — AMBIGUOUS_POS_WITHOUT_ARTICLE,
  CONFIRMED_*_POS_CONFLICT, NO_CONFIRMED_WHOLE_UNIT_REGISTRATION, unknown_pos_requires_review,
  FAMILY_EXPRESSION_NOT_VERIFIED; ENRICHMENT — AI_POS_SENSE_REVIEW_REJECTED, AI_SINGLE_TRANSLATION_REQUIRED,
  AI_REQUESTED_EXAMPLE_MISSING, AI_SOURCE_PERIOD_CHANGED_TO_NEW_MOON, pos_mismatch_filtered,
  SELECTED_BM_ARTICLE_REQUIRED, SELECTED_ARTICLE_DEFINITION_MISSING, AI_EXAMPLE_HIGHLIGHTS_INVALID,
  AI_EXPRESSION_OWN_DEFINITION_REQUIRED. Всё остальное — сбой (needs_manual_review).
- **D13** Синонимы: только то, что выходит из анализа (дочерние задачи), без мониторинга всей базы;
  показываются чистые синонимы, контекстные — по настройке приложения.
- **D14** Омонимы и семейство NAOB: для карточки из группы омонимов берутся только статьи NAOB, чьи формы
  совпадают с её собственными формами (не с формами соседей). [11.11, развёрнуто, не закоммичено]
- **D15** Источники и кэш (12.11, правило пользователя): кэш остаётся. **Аудит** берёт у источников свежий отпечаток
  нужных данных (уровень проверки и обогащение могут измениться), но **за один анализ каждая страница / запись
  источника читается один раз**; дальше в этом анализе — из кэша, обновлённого этим же анализом (≈30 обращений, а не
  900). **Чтение**: слово / выражение есть в базе → сразу открывается его карточка (источники и кэш источников не
  нужны); нет в базе → выборочное обращение к источникам только для предпросмотра (без ИИ, без полного анализа;
  уже работает). Кэш источников в режиме чтения, скорее всего, не понадобится.
  Ordbøkene и NAOB: берём все статьи и все данные слова; для выражений — все варианты адресов, каждый — один раз.
- **D16** (17–18.11) Главное значение карточки — свойство карточки, не предложения: закрепляется
  (`private.d10_card_main_sense_v1`) по порядку Lexin (первая запись с украинским переводом; омоним — по формам
  карточки), для выражения — первое значение по порядку; затем проверка частотности ИИ (`main-sense-ai-worker`) может
  перенести закрепление. Предложение вхождения главное значение не выбирает (`MAIN_SENSE_BY_SENTENCE_ENABLED = false`).
  Прежний выбор держится, только если его проверка принята, он есть в нынешней основе, без двух переводов одного
  значения и без ограничительной метки. Частотность слова и Kelly — отдельная задача.
- **D17** (17.11) Омонимы R8 / R9 (два lexeme_id одной части речи): ИИ получает только источники, привязанные к
  карточке — свои строки Lexin и привязанную статью NAOB (без толкования → отказ на проверку). Wiktionary, сырой
  фрагмент Lexin и Lexin_ru для таких карточек не используются.
- **D18** (18.11) Один перевод = одно значение. Строка с несколькими значениями через «;» не проходит проверку — и
  новая, и старая, которую держит G7. Неудачный второй перевод отбрасывается, первый остаётся.
- **D19** (18.11) Одно правило выделения в примерах для генерации и проверки (`HIGHLIGHT_RULE`,
  `main-sense-rules.ts`): слова выражения в своей форме; соседние — один фрагмент; noen/noe — словом-заполнителем;
  дополнение без noen/noe не выделяется.
- **D20** (18.11) G7 при полной перезаписи: старый перевод и старый пример проверяются вместе (один вызов); прошли —
  оба остаются. Не прошёл только пример — перевод остаётся, пример новый (публикуется отдельно,
  `d10_publish_expression_example_v1`). «Проверка дешевле генерации», но проверка должна реально проверять.


- **D21** (22.11, C-1122-10, явно согласовано пользователем) Выражение с точным примером/цитатой Ordbøkene или NAOB
  может получить перевод ≈ после независимой проверки по этому контексту. Остаётся 2★, не регистрация. Требуются
  прочитанная статья, точный текст, адрес, время и отпечаток источника; в аудите — свежий снимок. Поиск, компоненты,
  чужое определение и 1★ не разрешают перевод. Правило слов не меняется. Старый отказ для упоминаний без такого
  структурированного доказательства сохраняется.


- **D22** (22.11, C-1122-11, explicitly agreed): stage-2 membership is fixed at initial collection. Later resolver answers never append members or create automatic analysis child jobs. Unresolved targets and subsequent concrete review failures stay in Problems for explicit manual rerun. Keep saved card data, without a card warning for now; record this as an accepted temporary consistency limitation. Data presence alone must not close or hide a failed review.


- **D23** (22.11, C-1122-12..15): an empty success reason cannot reject an all-positive identity-matched verdict. Missing morphology is not a grammatical or semantic failure by itself; exact lemma realization and source wording are evidence of wording, not automatic semantic/grammar approval. Evaluate the target expression rather than an auxiliary. Every expression is not necessarily verbal. Own-source and homonym boundaries, independent example/translation/highlight review and current-review publication gate remain required.


- **D24** (22.11 C-1122-17): a later current-source joint rejection of example sense/translation/target/form releases a previously fixed pair. A subset approval cannot override it or freeze the rejected text forever. Highlight-only failure leaves the pair fixed. At most one additional repair after this release; no automatic job or unbounded retry.
- **D25** (22.11 C-1122-18): explicit repeated identical fragments may cover all whole-word occurrences when counts agree exactly; selecting an ambiguous subset is forbidden. Structural fragment repair never changes the sentence or invents target words, and still requires independent review. Sentence negation is highlighted only when it belongs to the exact lemma/slot.
- **D22 clarification**: stage 1 processes only requested units and word homographs; expressions remain whole units and never supply a root for 360 expansion. Stage 2 processes synonyms of stage-1 words/expressions and 360 families of stage-1 words only, without recursive expansion. Old whole-family-at-intake code remains switched off.


- **D26** (22.11 C-1122-19): Lexin/manual translations outrank AI in the SAME language for words and expressions. A current expression AI review cannot override a dictionary translation. English Lexin does not mean a Ukrainian translation exists. An example's explicit entry/sense match precedes source priority; do not substitute a known different meaning or invent cross-source sense mappings.
- **D27** (22.11 C-1122-20): å-prefixed and bare lookup spellings are equivalent; stored heading/display_form stays unchanged. A unique explicit catalog binding precedes an old prefix-only duplicate. Read lookup never creates/merges/deletes cards. Multiple catalog identities stay ambiguous rather than guessed.

- **D28** (23.11): confirmed identity duplicates use a separate reason from R8/R9. Preserve canonical ID and history; ambiguous source identity or colliding learning states require review. Same spelling alone never merges homonyms.
- **D29** (23.11): progress markers follow supervisor lifecycle; early physical item completion cannot finish active enrichment. Empty transient snapshots retain the known stage; terminal status clears active row markers.

- **D30** (23.11): the current analysis report excludes links to earlier reused processing. Preserve historical jobs and queue provenance; report filtering does not dispatch or delete tasks.
- **D31** (23.11): prepare stored server rating, own definitions and help context with card loading. Popup opening must not invalidate the snapshot or trigger independent reads. Analysis completion refreshes the shared help; pre-refresh responses cannot overwrite it. A read failure is not evidence of an unchecked unit.
- **D32** (25.11, C-1123-27): принятый ответ ИИ всегда несёт непустую причину — свою или фиксированную
  `ACCEPTED_WITHOUT_REASON`, если модель её не дала. Проверки записи и чтения причину по-прежнему требуют; проверку не
  ослабляют под новое правило ответа. Меняешь правило проверки — проверь все места записи и чтения тех же данных (W6).
- **D33** (25.11, C-1123-29): до создания карточки — та же лемма и часть речи, своя статья (таблица форм или привязка),
  словоформа существующей карточки. Дубли и карточки с неподтверждённой частью речи скрываются автоматически (связь D28,
  без удаления) и возвращаются сами, когда доказательство перестаёт выполняться. Главная — по доказательствам наполнения,
  потом по прогрессу. Своя статья = самостоятельная карточка, даже если её лемма совпадает с формой другого слова
  (sette / se). Ручной проверки нет: не доказано — карточка остаётся.
- **D34** (25.11, C-1123-31): одна запись словаря с вариантами написания (`[a|b]`, `(x)`, `a/b` внутри выражения) — одна
  карточка. Нотацию читает только `_shared/expression-variants.ts` (распознавание, частотность, заголовок, упражнения,
  цвет вариантов); лемма в базе не меняется. Карточка одного варианта без своей записи каталога скрывается за записью (R1v). Та же запись с вариантами
  в другом порядке (одинаковый набор вариантов) — тоже одна карточка (R1o, C-1123-32).
- **D35** (25.11, C-1123-33): пример карточки выбирается по одному правилу во всех функциях показа (окно 360 и карточка):
  сначала с украинским переводом, пример без перевода — только если переведённого нет; затем значение, источник (Lexin
  выше ИИ), новее. Меняешь правило показа — меняй его во всех функциях, которые выбирают тот же пример (W6).
- **D36** (25.11, C-1123-34): за один анализ карточка проходит шаг ИИ один раз — главным пунктом; другие пункты той же
  карточки записываются same_card_other_item без вызова ИИ. Принятый результат (перевод или пример) снимает отметку отказа.
- **D37** (25.11, C-1123-35): перевод, пример и перевод примера — одна тройка, главный в ней перевод. Есть в базе —
  проверяем вместе, ок — оставляем; нет или не ок — генерируем заново и проверяем. Пример всегда под перевод карточки:
  его значение и слово перевода карточки (или форма / близкий синоним). Словарный перевод из-за примера не меняется.
- **D38** (26.11, C-1123-42): упорядоченная основа главного значения — Ordbøkene, одна статья NAOB, Lexin и Wiktionary
  (нумерация значений одной части речи). Главное по умолчанию — первое значение без ограничительной пометы.
- **D39** (26.11, C-1123-45): патч функции PL/pgSQL проверяется вызовом на тестовой базе, а не только созданием — имена колонок и переменных PL/pgSQL проверяет при первом выполнении.
- **D40** (26.11, C-1123-50): многострочный якорь патча живого текста функции сравнивается без CR (replace(.., chr(13), '')) — так же, как сам текст; файл, вставленный из Windows, несёт CRLF.
