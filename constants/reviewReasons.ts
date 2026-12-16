// D10 12.11.2026 (agreed, D10_job_continuity_v2): ONE dictionary of the reasons a
// word or a step of a job is listed as a problem. Used by the job window
// (app/(tabs)/reading.tsx) and the job history (components/AnalysisHistory.tsx),
// so both show the same text for the same code. Unknown codes are shown as they are.
//
// Sources of the codes:
//  - admission codes of the promotion (result_summary.admission_reason, D12 GATE);
//  - TRANSLATION_REVIEW (translation marked for review);
//  - reasons of public.get_job_problem_items_v1 (no_translation, step_skipped ...).

export type ReasonLang = 'ua' | 'en' | 'no';
type Text3 = { ua: string; en: string; no: string };

export const REVIEW_REASONS: Record<string, Text3> = {
  // admission codes (the word did not become a learning card)
  AMBIGUOUS_POS_WITHOUT_ARTICLE: { ua: 'незрозуміла частина мови, немає статті', en: 'part of speech unclear, no article', no: 'uklar ordklasse, ingen artikkel' },
  CONFIRMED_ORDBOKENE_POS_CONFLICT: { ua: 'словник вказує іншу частину мови', en: 'the dictionary gives another part of speech', no: 'ordboka oppgir en annen ordklasse' },
  CONFIRMED_ARTICLE_POS_CONFLICT: { ua: 'словник вказує іншу частину мови', en: 'the dictionary gives another part of speech', no: 'ordboka oppgir en annen ordklasse' },
  NO_CONFIRMED_WHOLE_UNIT_REGISTRATION: { ua: 'не знайдено як ціле слово чи вираз', en: 'not found as a whole word or expression', no: 'ikke funnet som helt ord eller uttrykk' },
  unknown_pos_requires_review: { ua: 'невідома частина мови', en: 'unknown part of speech', no: 'ukjent ordklasse' },
  // C-1206-03: a source did not answer after its attempts (not "not found"); re-run from «Проблемні слова»
  SOURCE_CHECK_INCOMPLETE: { ua: 'джерело не відповіло після повторних спроб — запустіть ще раз з «Проблемні слова»', en: 'a source did not answer after retries - run again from “Problem words”', no: 'en kilde svarte ikke etter nye forsøk - kjør på nytt fra «Problemord»' },
  check_incomplete: { ua: 'джерело не відповіло після повторних спроб — запустіть ще раз з «Проблемні слова»', en: 'a source did not answer after retries - run again from “Problem words”', no: 'en kilde svarte ikke etter nye forsøk - kjør på nytt fra «Problemord»' },
  // C-1206-06: the report could not read the AI review marks (the list may be incomplete; open the job again)
  REVIEW_MARKS_READ_FAILED: { ua: 'не вдалося прочитати позначки перевірки ШІ — звіт може бути неповним', en: 'AI review marks could not be read - the report may be incomplete', no: 'KI-kontrollmerker kunne ikke leses - rapporten kan være ufullstendig' },
  // C-1206-07: a confirmed expression without a catalog row could not take the expression route (listed, not hidden)
  EXPRESSION_ROUTE_MISSING: { ua: 'вираз підтверджено, але він не отримав запису в каталозі виразів — обробку не виконано, запустіть ще раз', en: 'expression confirmed but it got no catalog entry - not processed, run it again', no: 'uttrykket er bekreftet, men fikk ingen katalogoppføring - ikke behandlet, kjør på nytt' },
  expression_route_missing: { ua: 'вираз підтверджено, але він не отримав запису в каталозі виразів — обробку не виконано, запустіть ще раз', en: 'expression confirmed but it got no catalog entry - not processed, run it again', no: 'uttrykket er bekreftet, men fikk ingen katalogoppføring - ikke behandlet, kjør på nytt' },
  // C-1206-07: the review model answered in a form that could not be read (no / two verdicts, another word) - not a
  // judgement of the translation; run it again
  AI_REVIEW_PROTOCOL_ERROR: { ua: 'відповідь перевірки ШІ не вдалося прочитати (немає або кілька вердиктів, інше слово) — це не оцінка перекладу, запустіть ще раз', en: 'the AI review answer could not be read (no or several verdicts, another word) - not a judgement of the translation, run it again', no: 'KI-kontrollens svar kunne ikke leses (ingen eller flere vurderinger, et annet ord) - ingen vurdering av oversettelsen, kjør på nytt' },
  ai_review_protocol_error: { ua: 'відповідь перевірки ШІ не вдалося прочитати (немає або кілька вердиктів, інше слово) — це не оцінка перекладу, запустіть ще раз', en: 'the AI review answer could not be read (no or several verdicts, another word) - not a judgement of the translation, run it again', no: 'KI-kontrollens svar kunne ikke leses (ingen eller flere vurderinger, et annet ord) - ingen vurdering av oversettelsen, kjør på nytt' },
  // C-1207-01: the NAOB article under a stored address is no longer proven to be the card's own (renumbering)
  NAOB_ARTICLE_IDENTITY_RECHECK: { ua: 'ідентичність статті NAOB потребує повторної перевірки (статтю під цією адресою змінено або перенумеровано) — збережені дані залишено, картку не вимкнено', en: 'NAOB article identity needs a recheck (the article under this address changed or was renumbered) - the stored data are kept, the card is not disabled', no: 'NAOB-artikkelens identitet må kontrolleres på nytt (artikkelen under denne adressen er endret eller omnummerert) - lagrede data beholdes, kortet er ikke deaktivert' },
  naob_article_identity_recheck: { ua: 'ідентичність статті NAOB потребує повторної перевірки (статтю під цією адресою змінено або перенумеровано) — збережені дані залишено, картку не вимкнено', en: 'NAOB article identity needs a recheck (the article under this address changed or was renumbered) - the stored data are kept, the card is not disabled', no: 'NAOB-artikkelens identitet må kontrolleres på nytt (artikkelen under denne adressen er endret eller omnummerert) - lagrede data beholdes, kortet er ikke deaktivert' },
  card_not_found: { ua: 'картку не знайдено в жодному джерелі (сіра)', en: 'card not found in any source (grey)', no: 'kortet ikke funnet i noen kilde (grått)' },
  FAMILY_EXPRESSION_NOT_VERIFIED: { ua: 'вираз сімейства не підтверджено словником (сіра картка)', en: 'family expression not confirmed by a dictionary (grey card)', no: 'familieuttrykk ikke bekreftet av ordbok (grått kort)' },
  TRANSLATION_REVIEW: { ua: 'переклад потребує перевірки', en: 'translation needs review', no: 'oversettelsen må sjekkes' },
  // reasons of get_job_problem_items_v1
  no_translation: { ua: 'немає перекладу (укр.)', en: 'no translation (uk)', no: 'ingen oversettelse (uk)' },
  no_translation_en: { ua: 'немає перекладу (англ.)', en: 'no translation (en)', no: 'ingen oversettelse (en)' },
  // C-1216-02 (R-EN): the Ukrainian is confirmed; the English of the dictionary is of another sense (detail: which one)
  english_other_sense: { ua: 'англійська зі словника має інше значення (український переклад підтверджено)', en: 'the dictionary English has another meaning (the Ukrainian translation is confirmed)', no: 'den engelske ordboksoversettelsen har en annen betydning (den ukrainske er bekreftet)' },
  // C-1216-13: the review did not confirm the old translation and no better one was accepted; it stays, not trained
  old_translation_unconfirmed: { ua: 'старий переклад не підтверджено перевіркою — у навчанні не показується, запустіть ще раз', en: 'the old translation was not confirmed by the review — not used in training, run it again', no: 'den gamle oversettelsen ble ikke bekreftet av kontrollen — brukes ikke i treningen, kjør på nytt' },
  no_example: { ua: 'немає прикладу', en: 'no example', no: 'ingen eksempel' },
  expression_card_unpublished: { ua: 'вираз підтверджено, але картку не опубліковано', en: 'expression confirmed but its card is not published', no: 'uttrykket er bekreftet, men kortet er ikke publisert' },
  example_reserve: {ua:'Запасні приклади — основний уже перекладено',en:'Spare examples — the main example is already translated',no:'Reserveeksempler — hovedeksemplet er allerede oversatt'},
  NO_OWN_MEANING_FOR_POS: {ua:'для цієї частини мови немає власного підтвердженого значення',en:'no supported meaning of its own for this part of speech',no:'ingen bekreftet egen betydning for denne ordklassen'},
  example_no_translation: { ua: 'приклад без перекладу', en: 'example without translation', no: 'eksempel uten oversettelse' },
  ai_rejected: { ua: 'переклад ШІ відхилено перевіркою', en: 'AI translation rejected by the review', no: 'KI-oversettelse avvist av kontrollen' },
  ai_example_highlight: { ua: 'приклад ШІ: виділення не збігається з реченням', en: 'AI example: highlight does not match the sentence', no: 'KI-eksempel: markeringen stemmer ikke' },
  // C-1116-05: the review approved the translation, only the example was refused (translation kept)
  // C-1117-03: the AI saw only part of the senses (detail: how many of how many)
  senses_truncated: { ua: 'ШІ розглянув не всі значення (частину списку не показано)', en: 'AI did not see all senses (part of the list not shown)', no: 'KI så ikke alle betydningene (en del av listen ble ikke vist)' },
  // C-1117-07: an Ordbokene label unknown to the snapshot or not classified (the sense is not chosen automatically)
  ordbokene_label_unclassified: { ua: 'невідома або некласифікована позначка Ordbøkene (значення не вибирається автоматично)', en: 'unknown or unclassified Ordbøkene label (the sense is not chosen automatically)', no: 'ukjent eller uklassifisert merke i Ordbøkene (betydningen velges ikke automatisk)' },
  // C-1117-27: no justified main sense of the card / a sense outside its basis (detail: what the AI named and what was allowed)
  ai_main_sense_undetermined: { ua: 'не вдалося обґрунтувати головне значення картки', en: 'the main sense of the card could not be justified', no: 'kortets hovedbetydning kunne ikke begrunnes' },
  ai_example_rejected: { ua: 'приклад ШІ відхилено перевіркою (переклад збережено)', en: 'AI example rejected by the review (translation kept)', no: 'KI-eksempel avvist av kontrollen (oversettelsen beholdt)' },
  no_unique_article: { ua: 'кілька статей або жодної — не можна вибрати значення', en: 'several articles or none - no sense can be chosen', no: 'flere artikler eller ingen - kan ikke velge betydning' },
  not_confirmed: { ua: 'не підтверджено словником (сіра картка)', en: 'not confirmed by a dictionary (grey card)', no: 'ikke bekreftet av ordbok (grått kort)' },
  pos_unconfirmed: { ua: 'частину мови не підтверджено', en: 'part of speech not confirmed', no: 'ordklasse ikke bekreftet' },
  // C-1114-13: the same reason as a review code of the completion check (was shown as the raw code)
  POS_NOT_CONFIRMED_BY_FRESH_SOURCES: { ua: 'частину мови не підтверджено свіжими джерелами', en: 'part of speech not confirmed by fresh sources', no: 'ordklasse ikke bekreftet av ferske kilder' },
  not_found: { ua: 'не знайдено в жодному джерелі', en: 'not found in any source', no: 'ikke funnet i noen kilde' },
  // C-1207-13: the continuity of the meaning basis of an old AI translation was not proven (the dictionary article or the
  // selected sense could not be shown to be the same); the old translation is kept and not re-checked - not a refusal,
  // and not «the expression is not in the dictionary»
  ai_basis_continuity: { ua: 'не вдалося підтвердити, що словникова основа значення та сама (стаття або вибране значення); старий переклад збережено, повторно не перевірено', en: 'could not confirm that the dictionary basis of the meaning is the same (article or selected sense); the old translation is kept, not re-checked', no: 'kunne ikke bekrefte at ordbokgrunnlaget for betydningen er det samme (artikkel eller valgt betydning); den gamle oversettelsen er beholdt, ikke kontrollert på nytt' },
  enrichment_error: { ua: 'помилка кроку обробки', en: 'processing step failed', no: 'behandlingssteg feilet' },
  not_processed: { ua: 'не оброблено: перевірку джерел не завершено', en: 'not processed: source checks not finished', no: 'ikke behandlet: kildesjekk ikke fullført' },
  step_skipped: { ua: 'крок обробки пропущено', en: 'processing step skipped', no: 'behandlingssteg hoppet over' },
  // C-1114-09: synonyms of stage 2 (no child jobs any more)
  // C-1201-09: parked for a manual run (no child jobs): «Проблемні слова» → «Відправити синоніми ще раз» runs them as an analysis
  synonym_unfinished: { ua: 'синонім не оброблено — запуск вручну: «Проблемні слова» → «Відправити синоніми ще раз»', en: 'synonym not processed - run it manually: “Problem words” → “Send synonyms again”', no: 'synonym ikke behandlet - kjør manuelt: «Problemord» → «Send synonymer på nytt»' },
  synonym_not_found: { ua: 'синонім не знайдено в словнику', en: 'synonym not found in the dictionary', no: 'synonym ikke funnet i ordboka' },
};

export function reviewReasonLabel(code: unknown, lang: ReasonLang): string {
  const c = String(code ?? '');
  return REVIEW_REASONS[c]?.[lang] ?? c;
}

// Detail of a problem row in the app language: which step was skipped, which
// chain failed. Technical keys of pipeline-supervisor become short text.
const STEP_TEXT: Array<[string, Text3]> = [
  ['__d10_orchestrator_light_v2__', { ua: 'без сімейства 360 і омонімів', en: 'without 360 family and homographs', no: 'uten 360-familie og homografer' }],
  ['__d10_orchestrator_skipped_v2__', { ua: 'перевірку і просування слів зупинено', en: 'checks and promotion stopped', no: 'kontroll og godkjenning stoppet' }],
  ['__d10_family_injection_skipped_v1__', { ua: 'сімейство 360 не додано', en: '360 family not added', no: '360-familie ikke lagt til' }],
  ['__d10_audit_skipped__', { ua: 'перевірку завершення пропущено', en: 'completion check skipped', no: 'fullføringskontroll hoppet over' }],
  ['__d10_pre_admission_skipped_page__', { ua: 'сторінку допуску пропущено', en: 'admission page skipped', no: 'godkjenningsside hoppet over' }],
  ['__d10_skipped_page__', { ua: 'сторінку збагачення пропущено', en: 'enrichment page skipped', no: 'berikelsesside hoppet over' }],
];

export function problemDetailText(reason: unknown, detail: unknown, lang: ReasonLang): string | null {
  const d = String(detail ?? '').trim();
  if (!d) return null;
  if (String(reason) === 'step_skipped') {
    for (const [prefix, text] of STEP_TEXT) {
      if (d.startsWith(prefix)) {
        const rest = d.slice(prefix.length).replace(/__/g, ' ').trim();
        return rest ? `${text[lang]}: ${rest}` : text[lang];
      }
    }
    return d;
  }
  if (['example_no_translation','example_reserve'].includes(String(reason))) {
    try {
      const payload = JSON.parse(d);
      if (!Array.isArray(payload?.examples)) return null;
      const examples = payload.examples.map((x: any) => typeof x?.example_nb === 'string' ? x.example_nb.trim() : '')
        .filter(Boolean);
      if (!examples.length) return null;
      const shown = examples.slice(0, 3).map((text: string) => `«${text}»`).join('; ');
      return shown + (examples.length > 3 ? ` (+${examples.length - 3})` : '');
    } catch { return null; }
  }
  if (String(reason) === 'enrichment_error') return d;
  // C-1206-03: which sources did not answer («SOURCE_CHECK_INCOMPLETE: NAOB, Lexin» -> «NAOB, Lexin»)
  if (String(reason) === 'check_incomplete') {
    const m = d.match(/^SOURCE_CHECK_INCOMPLETE:\s*(.+)$/);
    return m ? m[1].trim() || null : null;
  }
  // C-1117-27: what the AI named, the previous choice, the allowed senses and the default (the part in braces)
  if (String(reason) === 'ai_main_sense_undetermined') {
    const m = d.match(/\{([^}]*)\}/);
    return m ? m[1].trim() || null : null;
  }
  // C-1116-05: the reviewer's own words (after " - "), so the job shows WHY the AI result was refused
  if (String(reason) === 'ai_rejected' || String(reason) === 'ai_example_rejected') {
    try {
      const snapshot = JSON.parse(d);
      if (snapshot?.refusal?.code) {
        const label = REVIEW_REASONS[snapshot.refusal.code]?.[lang] ?? snapshot.refusal.reason ?? snapshot.refusal.code;
        const fields = Array.isArray(snapshot.missing_fields) ? snapshot.missing_fields.map((code:string)=>REVIEW_REASONS[code]?.[lang] ?? code).join(', ') : '';
        return fields ? `${label}; ${fields}` : label;
      }
    } catch { /* earlier report format remains supported */ }
    const at = d.indexOf(' - ');
    return at >= 0 ? d.slice(at + 3).trim() || null : null;
  }
  return !d.startsWith('{') && !d.startsWith('[') ? d : null;
}

// C-1201-08 (decided 01.12.2026): final (hopeless) problems - a decision of the AI or the reviewing model, no confirmed
// part of speech, spare examples - are hidden behind this checkbox in the job window, the job history and the problem
// words; off by default; they come back when a later analysis or evidence changes them. The rule is on the server.
export const FINAL_TOGGLE_UI: Text3 = { ua: 'Показати остаточні', en: 'Show final', no: 'Vis endelige' };
export const FINAL_TOGGLE_HINT: Text3 = {
  ua: 'Остаточні: ШІ не зміг або перевірка відхилила, частину мови не підтверджено, запасні приклади. Новий аналіз може це змінити.',
  en: 'Final: the AI could not or the review rejected it, part of speech not confirmed, spare examples. A new analysis may change this.',
  no: 'Endelige: KI klarte det ikke eller kontrollen avviste det, ordklasse ikke bekreftet, reserveeksempler. En ny analyse kan endre dette.' };
export function finalToggleLabel(n: number, on: boolean, lang: ReasonLang): string {
  return `${on ? '☑' : '☐'} ${FINAL_TOGGLE_UI[lang]} (${n})`;
}
