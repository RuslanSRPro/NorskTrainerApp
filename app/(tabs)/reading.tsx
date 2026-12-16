import { readingOccurrence, readingOccurrences, type ReadingOccurrence } from '../../services/readingOccurrences';
import { tokenize as tokenizeAnalysis } from '../../supabase/functions/_shared/nlp/normalize';
import { analysisInputEntries, isUnitAuditInput, expressionInputKey, analysisUnitQuery } from '../../services/analysisInput';
// app/(tabs)/reading.tsx — themed version
// Logic identical to original. Colours driven by useTheme().
// Semantic status colours (learned=green, in_base=yellow, unknown=red) stay fixed —
// they encode learning state, not UI theme.

import { useEffect, useMemo, useRef, useState } from "react";
import { Ionicons } from "@expo/vector-icons";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { useLocalSearchParams } from "expo-router";
import {
  ActivityIndicator, Modal, Pressable, ScrollView, StyleSheet, Keyboard, KeyboardAvoidingView, Platform, useWindowDimensions,
  Text, TextInput, TouchableOpacity, View,
} from "react-native";

import {
  addLexemeToLearningFromSupabase, addPreviewWordViaAppsScript,
  addExpressionCandidateToSupabase, analyzeTextViaAppsScript,
  boostReadingLexemeHitsInSupabase, getReadingLexemesFromSupabase, getFunctionWordKeysFromSupabase,
  getLexemesByIdsFromSupabase,
  inspectWordViaAppsScript, searchLexemeInSupabase, searchLexemesByFormInSupabase, translateSentenceWithAI,
  getJobProgress, getJobChainProgress, getJobStatus,
  saveSelectedWordsToDatabase, type TextAnalysisMode, getProblemCardsFromSupabase,
  isCyrillicWord, searchLexemesByTranslationInSupabase, getProblemCardsCountFromSupabase, getProblemCardsCountsFromSupabase,
  cyrillicLanguage, norwegianLemmasFromRussian,
  previewWordFromSources, getSynonymProblemsFromSupabase, markSynonymsRerunByAnalysis, type SynonymProblem,
  getSourceIncompleteUnitsFromSupabase, type SourceIncompleteUnit,
} from "@/services/api";
import { speakNorwegian, stopSpeech } from "@/services/speech";
import { useSettingsStore } from "@/store/settingsStore";
import { VerificationBadge } from "@/components/VerificationBadge";
// C-1119-07: display level of the card (A1 ... C2) from the frequency of C-1119-05
import { LevelBadge } from "@/components/LevelBadge";
import { SynonymsBadge } from "@/components/SynonymsBadge";
import { Lexeme360, Lexeme360Sheet } from "@/components/Lexeme360";
import { HighlightedExample } from "@/components/HighlightedExample";
import { formatVariantLemma } from "../../supabase/functions/_shared/expression-variants";
import { TrainingFormsList } from "@/components/training/TrainingFormsList";
import type { TrainingFormItem } from "@/components/training/types";
import {
  formatDisplayLemma,
  formatInfinitive,
  formatNounIndefinite,
  getFormTierValues,
  isIrregularMorphology,
} from "@/services/formPresentation";
import { cardPos } from "@/services/partOfSpeech";
import { t } from "@/services/i18n";
import * as Haptics from "expo-haptics";
// D10 12.11.2026 (D10_job_continuity_v2): one dictionary of reasons with the job history
import { problemDetailText, reviewReasonLabel, finalToggleLabel, FINAL_TOGGLE_HINT } from "@/constants/reviewReasons";
import { resolveVerification } from "@/services/verification";
import { invalidateAllServerRatings, useServerRating } from "@/services/serverStars";
import { useTheme } from "@/contexts/ThemeContext";
import { GlassOverlay } from "@/components/ui/glass/GlassOverlay";
import { CompoundWordText } from "@/components/CompoundWordText";
import { categoryLabel } from "@/services/categoryLabels";
import { ReadingWordActions } from "@/components/ReadingWordActions";
// D10 28.10.2026 (agreed): recent analyses (up to 20, on this device)
import { AnalysisHistory } from "@/components/AnalysisHistory";
import { recordAnalysis, recordChildJob } from "@/services/analysisHistory";

// "function": a function word (jeg, det, i ...) - recognised, never offered for learning (D10 F4).
type WordStatus = "learned" | "in_base" | "unknown" | "function";
type AnalysisSource = "pwa" | "ai";
type AnalysisItem = { text: string; normalized: string; status: WordStatus; translation?: string; lexeme?: any };
type SentenceAIResult = { translation?: string; grammarNotes?: string[]; expressions?: string[]; literalMeaning?: string; difficulty?: string };
type AnalyzerCandidate = {
  id: string; selected: boolean; source: AnalysisSource; kind: "missing" | "expression" | "known";
  status: WordStatus; text?: string; lemma?: string; type?: string;
  meaning_ua?: string; meaning_en?: string; meaning_no?: string;
  example?: string; confidence?: string; cefr?: string; frequency_level?: string;
  expression_subtype?: string; raw: any; lexeme?: any; added?: boolean; error?: string;
};
type AppLanguage = "ua" | "en" | "no";
type ReadingTextKey = keyof typeof READING_TEXT.en;

// ДОБАВЛЕНО (05.08.2026): состояние прогресса фоновой обработки job'а
// (job-orchestrator → enrichment-цепочки), запущенного через analyze-text.
// См. getJobProgress/getJobChainProgress/getJobStatus в services/api.ts —
// там же объяснено, почему статус завершённости берётся из
// lexeme_processing_jobs.status, а не из progress_percent.
type JobChainRow = {
  chain_index: number;
  chain_key: string;
  display_label: string;
  done_count: number;
  total_count: number;
  is_current: boolean;
  is_complete: boolean;
};

// D10 26.10.2026: completed_review = the job ended, some words are "for review"
// C-1114-10: texts of the two-stage job view (job pill, job window)
// C-1207-02: a job waiting behind an earlier analysis (queue D67) - not 0 %
const QUEUE_UI={
  pill:{ua:"черга",en:"queue",no:"kø"},
  text:{
    ua:(n:number)=>`У черзі: спершу завершиться попередній аналіз${n>1?` (попереду ${n})`:""}`,
    en:(n:number)=>`Queued: the previous analysis finishes first${n>1?` (${n} ahead)`:""}`,
    no:(n:number)=>`I kø: den forrige analysen fullføres først${n>1?` (${n} foran)`:""}`,
  },
};
const STAGE_UI={
  short:{ua:"Етап",en:"Stage",no:"Trinn"},
  title:{ua:(n:number)=>`Етап ${n}`,en:(n:number)=>`Stage ${n}`,no:(n:number)=>`Trinn ${n}`},
  done:{ua:"готово",en:"done",no:"ferdig"},
  waiting:{ua:"очікує",en:"waiting",no:"venter"},
  step_checks:{ua:"перевірка джерел",en:"source checks",no:"kildesjekk"},
  step_chains:{ua:"ланцюжок",en:"chain",no:"kjede"},
  step_audit:{ua:"перевірка завершення",en:"completion check",no:"fullføringskontroll"},
  step_resolver:{ua:"шукаємо синоніми в словнику…",en:"looking up synonyms in the dictionary…",no:"slår opp synonymer i ordboka…"},
  words:{ua:"слова",en:"words",no:"ord"},
  expressions:{ua:"вирази",en:"expressions",no:"uttrykk"},
  homonyms:{ua:"омоніми",en:"homonyms",no:"homonymer"},
  // C-1117-20: proverbs counted on their own line (stage 1: of the text, stage 2: of a noun's 360 family)
  proverbs:{ua:"прислів'я",en:"proverbs",no:"ordtak"},
  family:{ua:"сімейство 360",en:"360 family",no:"360-familie"},
  synonyms:{ua:"синоніми",en:"synonyms",no:"synonymer"},
} as any;
type JobPhase = "processing" | "completed" | "completed_review" | "needs_review";

const OVERALL_POLL_MS = 4000;
const CHAIN_POLL_MS = 4000;

const READING_TEXT = {
  ua: {
    reading_title:"📖 Аналіз тексту",reading_subtitle:"PWA аналіз і AI аналіз працюють окремо, але обидва використовують локальну базу для підсвітки.",
    word_analysis_title:"🔎 Аналіз слова",word_input_placeholder:"Введи слово будь-якою мовою...",searching:"Пошук...",check:"Перевірити",clear:"Очистити",
    to_learning_short:"В навчання",to_database_short:"У базу",text_analysis_title:"🧾 Аналіз тексту",
    pwa_analyzing:"PWA аналіз...",pwa_analysis:"🧾 Аналіз як у PWA",ai_analyzing:"AI аналіз...",ai_analysis:"✨ AI аналіз",
    total:"Усього",learned:"Вивчені",in_base:"Є в базі",not_in_base:"Немає в базі",learned_legend:"Вивчено",in_database:"Є в базі",
    not_in_database_candidate:"Немає в базі / кандидат",function_word_legend:"Службове слово (не для вивчення)",homonym_legend:"Омонім / друге значення",homonyms_section:"🟣 Омоніми та інші значення",ai_candidates:"✨ AI кандидати",pwa_candidates:"🧾 PWA кандидати",
    select_new:"Вибрати нові",clear_all:"Зняти всі",already_in_learning:"вже в навчанні",in_database_short:"є в базі",not_in_database_short:"немає в базі",
    expression:"вираз",open_card:"📖 Відкрити картку",already_in_base_by_analyzer:"✅ Уже є в базі за аналізом",nothing_found:"Нічого не знайдено.",
    text_methodology:"📊 Методологія тексту",sentences:"🧾 Речення",word_map:"🧩 Розмітка слів",not_in_base_section:"🔴 Не в базі",no_new_words_found:"Нових слів не знайдено.",
    stop_audio:"Зупинити звук",close:"Закрити",forms:"Форми",pronounce:"Озвучити",add_to_learning:"➕ Додати до навчання",
    in_learning:"У навчанні",sentence:"Речення",translate_explain:"✨ Перекласти й пояснити",translation:"Переклад",literal_meaning:"Дослівно",
    grammar:"Граматика",expressions:"Вирази",ai_explanation:"AI пояснення",ai_explanation_hint:"Натисни кнопку AI, щоб отримати переклад і пояснення.",
    pronounce_sentence:"Озвучити речення",enter_word_to_check:"Введи слово для перевірки.",word_found:"Слово знайдено.",
    new_word_review_preview:"Нове слово. Перевір preview перед додаванням.",could_not_process_word:"Не вдалося обробити слово.",
    preview_ready:"Preview готовий. Можна додати в базу.",word_added_global:"Слово додано до глобальної бази.",
    pwa_ready:"PWA аналіз готовий. У базі: {inBase}, кандидатів на додавання: {unknown}. Галочки зняті — вибери потрібні.",
    ai_ready:"AI аналіз готовий. У базі: {inBase}, кандидатів на додавання: {unknown}. Галочки зняті — вибери потрібні.",
    select_words_to_add:"Вибери слова для додавання.",adding_selected:"Додаю вибрані елементи: {count}...",
    already_exists:"Вже є в базі",added_to_database:"Додано в базу",preview_not_created:"Preview не створено",
    done_counts:"Готово. Додано: {ok}, вже було: {duplicate}, помилок: {fail}.",
    candidates_summary:"У базі: {inBase} · Кандидати на додавання: {unknown} · Вибрано: {selected}",
    add_selected_count:"➕ Додати вибрані ({count})",adding_short:"Додаю...",
    unique_words_not_in_base:"Унікальних слів не в базі: {count}",words_in_base_not_learned:"Слів є в базі, але не вивчено: {count}",database_coverage:"Покриття базою: {coverage}%",
    job_progress_title:"⚙️ Фонова обробка",job_processing:"Обробка триває...",job_completed:"Готово! Усі дані оброблено.",
    job_needs_review:"Потрібна ручна перевірка.",job_completed_review:"Готово. Деякі слова потребують перевірки.",job_close:"Закрити",
    mode_read:"📖 Читання",mode_audit:"🧪 Аудит",
    mode_read_hint:"Читання: у словникову базу нічого не записується. Вибери слова й натисни «Зберегти в базу».",
    mode_audit_hint:"Аудит: усі слова тексту автоматично записуються в базу й обробляються.",
    save_selected_count:"💾 Зберегти вибрані в базу ({count})",saving_selected:"Зберігаю...",
    saved_selected_queued:"Відправлено в базу: {count}. Після обробки статуси оновляться автоматично.",
    added_selected_learning:"Додано до навчання: {count}.",saved_words_added_learning:"Збережені слова додано до навчання: {count}.",
  },
  en: {
    reading_title:"📖 Reading Mode",reading_subtitle:"PWA analysis and AI analysis work independently, but both use the local base for highlighting.",
    word_analysis_title:"🔎 Word Analysis",word_input_placeholder:"Enter word in any language...",searching:"Searching...",check:"Check",clear:"Clear",
    to_learning_short:"To training",to_database_short:"To database",text_analysis_title:"🧾 Text Analysis",
    pwa_analyzing:"PWA analyzing...",pwa_analysis:"🧾 PWA-style analysis",ai_analyzing:"AI analyzing...",ai_analysis:"✨ AI analysis",
    total:"Total",learned:"Learned",in_base:"In base",not_in_base:"Not in base",learned_legend:"Learned",in_database:"In database",
    not_in_database_candidate:"Not in database / candidate",function_word_legend:"Function word (not for learning)",homonym_legend:"Homonym / other meaning",homonyms_section:"🟣 Homonyms and other meanings",ai_candidates:"✨ AI candidates",pwa_candidates:"🧾 PWA candidates",
    select_new:"Select new",clear_all:"Clear all",already_in_learning:"already in learning",in_database_short:"in database",not_in_database_short:"not in database",
    expression:"expression",open_card:"📖 Open card",already_in_base_by_analyzer:"✅ Already in base by analyzer",nothing_found:"Nothing found.",
    text_methodology:"📊 Text Methodology",sentences:"🧾 Sentences",word_map:"🧩 Word map",not_in_base_section:"🔴 Not in database",no_new_words_found:"No new words found.",
    stop_audio:"Stop audio",close:"Close",forms:"Forms",pronounce:"Pronounce",add_to_learning:"➕ Add to learning",
    in_learning:"In learning",sentence:"Sentence",translate_explain:"✨ Translate & explain",translation:"Translation",literal_meaning:"Literal meaning",
    grammar:"Grammar",expressions:"Expressions",ai_explanation:"AI explanation",ai_explanation_hint:"Press AI button to get translation and explanation.",
    pronounce_sentence:"Pronounce sentence",enter_word_to_check:"Enter a word to check.",word_found:"Word found.",
    new_word_review_preview:"New word. Review preview before adding.",could_not_process_word:"Could not process word.",
    preview_ready:"Preview ready. You can add it to database.",word_added_global:"Word added to global database.",
    pwa_ready:"PWA analysis ready. In base: {inBase}, candidates to add: {unknown}. Nothing is preselected.",
    ai_ready:"AI analysis ready. In base: {inBase}, candidates to add: {unknown}. Nothing is preselected.",
    select_words_to_add:"Select words to add.",adding_selected:"Adding selected items: {count}...",
    already_exists:"Already in database",added_to_database:"Added to database",preview_not_created:"Preview was not created",
    done_counts:"Done. Added: {ok}, already existed: {duplicate}, errors: {fail}.",
    candidates_summary:"In base: {inBase} · Add candidates: {unknown} · Selected: {selected}",
    add_selected_count:"➕ Add selected ({count})",adding_short:"Adding...",
    unique_words_not_in_base:"Unique words not in base: {count}",words_in_base_not_learned:"Words in base, not learned: {count}",database_coverage:"Database coverage: {coverage}%",
    job_progress_title:"⚙️ Background processing",job_processing:"Still processing...",job_completed:"Done! All data processed.",
    job_needs_review:"Needs manual review.",job_completed_review:"Done. Some words need review.",job_close:"Close",
    mode_read:"📖 Reading",mode_audit:"🧪 Audit",
    mode_read_hint:"Reading: nothing is written to the dictionary database. Select words and press “Save to database”.",
    mode_audit_hint:"Audit: every word of the text is written to the database and processed automatically.",
    save_selected_count:"💾 Save selected to database ({count})",saving_selected:"Saving...",
    saved_selected_queued:"Sent to the database: {count}. Statuses update automatically after processing.",
    added_selected_learning:"Added to learning: {count}.",saved_words_added_learning:"Saved words added to learning: {count}.",
  },
  no: {
    reading_title:"📖 Lesemodus",reading_subtitle:"PWA-analyse og AI-analyse fungerer separat, men begge bruker den lokale databasen til markering.",
    word_analysis_title:"🔎 Ordanalyse",word_input_placeholder:"Skriv inn et ord på valgfritt språk...",searching:"Søker...",check:"Sjekk",clear:"Tøm",
    to_learning_short:"Til trening",to_database_short:"Til databasen",text_analysis_title:"🧾 Tekstanalyse",
    pwa_analyzing:"PWA analyserer...",pwa_analysis:"🧾 PWA-lignende analyse",ai_analyzing:"AI analyserer...",ai_analysis:"✨ AI-analyse",
    total:"Totalt",learned:"Lært",in_base:"I basen",not_in_base:"Ikke i basen",learned_legend:"Lært",in_database:"I databasen",
    not_in_database_candidate:"Ikke i databasen / kandidat",function_word_legend:"Funksjonsord (ikke for læring)",homonym_legend:"Homonym / annen betydning",homonyms_section:"🟣 Homonymer og andre betydninger",ai_candidates:"✨ AI-kandidater",pwa_candidates:"🧾 PWA-kandidater",
    select_new:"Velg nye",clear_all:"Fjern alle",already_in_learning:"allerede i læring",in_database_short:"i databasen",not_in_database_short:"ikke i databasen",
    expression:"uttrykk",open_card:"📖 Åpne kort",already_in_base_by_analyzer:"✅ Allerede i basen ifølge analysen",nothing_found:"Ingenting funnet.",
    text_methodology:"📊 Tekstmetodikk",sentences:"🧾 Setninger",word_map:"🧩 Ordkart",not_in_base_section:"🔴 Ikke i databasen",no_new_words_found:"Ingen nye ord funnet.",
    stop_audio:"Stopp lyd",close:"Lukk",forms:"Former",pronounce:"Uttal",add_to_learning:"➕ Legg til i læring",
    in_learning:"I læring",sentence:"Setning",translate_explain:"✨ Oversett og forklar",translation:"Oversettelse",literal_meaning:"Bokstavelig betydning",
    grammar:"Grammatikk",expressions:"Uttrykk",ai_explanation:"AI-forklaring",ai_explanation_hint:"Trykk på AI-knappen for å få oversettelse og forklaring.",
    pronounce_sentence:"Uttal setningen",enter_word_to_check:"Skriv inn et ord for å sjekke.",word_found:"Ordet ble funnet.",
    new_word_review_preview:"Nytt ord. Sjekk forhåndsvisningen før du legger det til.",could_not_process_word:"Kunne ikke behandle ordet.",
    preview_ready:"Forhåndsvisningen er klar. Du kan legge det til i databasen.",word_added_global:"Ordet ble lagt til i den globale databasen.",
    pwa_ready:"PWA-analysen er klar. I basen: {inBase}, kandidater å legge til: {unknown}. Ingenting er forhåndsvalgt.",
    ai_ready:"AI-analysen er klar. I basen: {inBase}, kandidater å legge til: {unknown}. Ingenting er forhåndsvalgt.",
    select_words_to_add:"Velg ord som skal legges til.",adding_selected:"Legger til valgte elementer: {count}...",
    already_exists:"Finnes allerede i databasen",added_to_database:"Lagt til i databasen",preview_not_created:"Forhåndsvisning ble ikke opprettet",
    done_counts:"Ferdig. Lagt til: {ok}, fantes fra før: {duplicate}, feil: {fail}.",
    candidates_summary:"I basen: {inBase} · Kandidater å legge til: {unknown} · Valgt: {selected}",
    add_selected_count:"➕ Legg til valgte ({count})",adding_short:"Legger til...",
    unique_words_not_in_base:"Unike ord ikke i basen: {count}",words_in_base_not_learned:"Ord i basen, men ikke lært: {count}",database_coverage:"Database-dekning: {coverage}%",
    job_progress_title:"⚙️ Bakgrunnsbehandling",job_processing:"Behandling pågår...",job_completed:"Ferdig! All data er behandlet.",
    job_needs_review:"Trenger manuell gjennomgang.",job_completed_review:"Ferdig. Noen ord må gjennomgås.",job_close:"Lukk",
    mode_read:"📖 Lesing",mode_audit:"🧪 Revisjon",
    mode_read_hint:"Lesing: ingenting lagres i ordbokdatabasen. Velg ord og trykk «Lagre i databasen».",
    mode_audit_hint:"Revisjon: alle ord i teksten lagres og behandles automatisk.",
    save_selected_count:"💾 Lagre valgte i databasen ({count})",saving_selected:"Lagrer...",
    saved_selected_queued:"Sendt til databasen: {count}. Statusene oppdateres etter behandlingen.",
    added_selected_learning:"Lagt til i læring: {count}.",saved_words_added_learning:"Lagrede ord lagt til i læring: {count}.",
  },
} as const;

function normalizeAppLanguage(v: any): AppLanguage { return v==="ua"||v==="en"||v==="no"?v:"ua"; }
// D10 16.10.2026: part of speech and "choose part of speech" in the app language.
const POS_UI:Record<string,Record<AppLanguage,string>>={noun:{ua:"іменник",en:"noun",no:"substantiv"},verb:{ua:"дієслово",en:"verb",no:"verb"},adjective:{ua:"прикметник",en:"adjective",no:"adjektiv"},adverb:{ua:"прислівник",en:"adverb",no:"adverb"},preposition:{ua:"прийменник",en:"preposition",no:"preposisjon"},pronoun:{ua:"займенник",en:"pronoun",no:"pronomen"},conjunction:{ua:"сполучник",en:"conjunction",no:"konjunksjon"},determiner:{ua:"детермінатив",en:"determiner",no:"determinativ"},numeral:{ua:"числівник",en:"numeral",no:"tallord"},interjection:{ua:"вигук",en:"interjection",no:"interjeksjon"},expression:{ua:"вираз",en:"expression",no:"uttrykk"}};
function posUi(pos:any,lang:AppLanguage){const raw=String(pos||"");return POS_UI[raw.toLowerCase().split("_")[0]]?.[lang]||raw;}
// D10 25.10.2026 (agreed): clear text for a request that got no answer
// (code NETWORK_UNAVAILABLE from services/api.ts); any other error as before.
const NETWORK_UI:Record<"preview"|"send",Record<AppLanguage,string>>={
  preview:{ua:"Немає зв'язку із сервером, спробуйте ще раз.",en:"No connection to the server, please try again.",no:"Ingen forbindelse med serveren, prøv igjen."},
  send:{ua:"Не вдалося надіслати на сервер (немає зв'язку). Спробуйте ще раз.",en:"Could not send to the server (no connection). Please try again.",no:"Kunne ikke sende til serveren (ingen forbindelse). Prøv igjen."},
};
function errorText(err:any,lang:AppLanguage):string{
  if(err?.code==="NETWORK_UNAVAILABLE")return NETWORK_UI[err?.networkAction==="send"?"send":"preview"][lang];
  // the same failure on a database read (word search) before any function call
  if(/Network request failed|Failed to fetch|Failed to send a request to the Edge Function/i.test(String(err?.message||err)))return NETWORK_UI.preview[lang];
  return String(err?.message||err);
}
// D10 25.10.2026 (agreed, point 4): a completed job may list words "for
// review" (not made learning cards, the job is not stopped by them).
const REVIEW_TITLE_UI:Record<AppLanguage,(n:number)=>string>={
  ua:(n)=>`Слова на перевірку: ${n}`,en:(n)=>`Words for review: ${n}`,no:(n)=>`Ord til gjennomgang: ${n}`,
};
// D10 12.11.2026: the reason texts moved to constants/reviewReasons.ts (shared with the job history)
function reviewReasonText(code:any,lang:AppLanguage){return reviewReasonLabel(code,lang);}
// D10 25.10.2026 (agreed, point 4): reading-mode list of problem cards.
const PROBLEM_UI:Record<string,Record<AppLanguage,string>>={
  button:{ua:"Проблемні слова",en:"Problem words",no:"Problemord"},
  title:{ua:"Картки без перекладу, прикладу або не повністю оброблені",en:"Cards without a translation or example, or not fully processed",no:"Kort uten oversettelse eller eksempel, eller ikke ferdig behandlet"},
  no_translation:{ua:"немає перекладу українською або англійською",en:"Ukrainian or English translation missing",no:"ukrainsk eller engelsk oversettelse mangler"},
  no_example:{ua:"немає прикладу",en:"no example",no:"ingen eksempel"},
  // D10 23.11.2026 (C-1123-15): examples without a Ukrainian translation
  no_translated_example:{ua:"приклад без перекладу",en:"example without translation",no:"eksempel uten oversettelse"},
  untranslated_sentences:{ua:"частина прикладів без перекладу",en:"some examples without translation",no:"noen eksempler uten oversettelse"},
  sentences_title:{ua:"Частина прикладів без перекладу",en:"Some examples without translation",no:"Noen eksempler uten oversettelse"},
  sentences_note:{ua:"Довідка: на картці показується перевірений приклад з перекладом, а ці словникові речення без перекладу приховані. Повторний прогін їх не перекладає.",en:"For information: the card shows a checked example with a translation; these dictionary sentences without a translation are hidden. A re-run does not translate them.",no:"Til informasjon: kortet viser et kontrollert eksempel med oversettelse; disse ordbokssetningene uten oversettelse er skjult. Ny kjøring oversetter dem ikke."},
  deferred:{ua:"сімейство 360: обробку відкладено",en:"360 family: processing deferred",no:"360-familie: behandling utsatt"},
  synonym_error:{ua:"синоніми: перевірку не завершено",en:"synonyms: verification incomplete",no:"synonymer: kontroll ikke fullført"},
  synonym_waiting:{ua:"синоніми: очікується обробка",en:"synonyms: processing pending",no:"synonymer: venter på behandling"},
  synonym_deferred:{ua:"синоніми: наступне покоління відкладено",en:"synonyms: next generation deferred",no:"synonymer: neste generasjon utsatt"},
  legacy:{ua:"Старі записи (невідома частина мови) — для аудиту бази",en:"Old records (unknown part of speech) — for the database audit",no:"Gamle oppføringer (ukjent ordklasse) — til revisjon"},
  select_all:{ua:"Вибрати всі",en:"Select all",no:"Velg alle"},
  rerun:{ua:"Прогнати повторно",en:"Process again",no:"Kjør på nytt"},
  rerun_started:{ua:"Повторна обробка запущена.",en:"Processing started again.",no:"Ny behandling startet."},
  hidden_note:{ua:"Картки без перекладу не показуються в навчанні, поки переклад не з'явиться.",en:"Cards without a translation are not trained until a translation appears.",no:"Kort uten oversettelse trenes ikke før en oversettelse finnes."},
  none:{ua:"Проблемних карток немає.",en:"No problem cards.",no:"Ingen problemkort."},
  without_translation:{ua:"без перекладу",en:"no translation",no:"uten oversettelse"},
  // D10 28.10.2026 (D10_synonym_expressions_v1): NAOB synonyms without a card
  syn_title:{ua:"Синоніми NAOB без картки",en:"NAOB synonyms without a card",no:"NAOB-synonymer uten kort"},
  syn_not_dispatchable:{ua:"не відправлено в обробку",en:"not sent for processing",no:"ikke sendt til behandling"},
  syn_no_card:{ua:"оброблено, картки немає",en:"processed, no card",no:"behandlet, uten kort"},
  syn_from:{ua:"до",en:"for",no:"til"},
  syn_rerun:{ua:"Відправити синоніми ще раз",en:"Send synonyms again",no:"Send synonymer på nytt"},
  // C-1201-09: an ordinary analysis of the chosen synonyms (no child job)
  syn_started:{ua:"Запущено аналіз вибраних синонімів — див. «Останні аналізи».",en:"Analysis of the chosen synonyms started — see “Recent analyses”.",no:"Analyse av valgte synonymer startet — se «Siste analyser»."},
  // C-1206-03: a source did not answer after its attempts (not "not found") - re-run from here
  src_title:{ua:"Джерело не відповіло — перевірку не завершено",en:"A source did not answer — check not finished",no:"En kilde svarte ikke — kontrollen ikke fullført"},
  src_rerun:{ua:"Перевірити ще раз",en:"Check again",no:"Kontroller på nytt"},
  src_card_kept:{ua:"картку залишено як була",en:"card kept as it was",no:"kortet beholdt som før"},
  syn_waiting:{ua:"Синоніми поставлено в чергу: денний ліміт задач вичерпано, підуть після наступної задачі.",en:"Synonyms queued: the daily job limit is reached, they go after the next job.",no:"Synonymer i kø: dagens jobbgrense er nådd, de går etter neste jobb."},
};
// D10 25.10.2026 (agreed): reverse search, a note when the word was found as
// an English word (Ukrainian input needs no note).
const FOUND_AS_ENGLISH_UI:Record<AppLanguage,string>={ua:"знайдено як англійське слово",en:"found as an English word",no:"funnet som engelsk ord"};
// D10 24.11.2026 (C-1123-21): the same note for a Russian word
const FOUND_AS_RUSSIAN_UI:Record<AppLanguage,string>={ua:"знайдено як російське слово",en:"found as a Russian word",no:"funnet som russisk ord"};
function withEnglishNote(message:string,items:any[],lang:AppLanguage){
  if(items.some((i:any)=>i?.matchedLanguage==="ru"))return `${message} · ${FOUND_AS_RUSSIAN_UI[lang]}`;
  return items.some((i:any)=>i?.matchedLanguage==="en")?`${message} · ${FOUND_AS_ENGLISH_UI[lang]}`:message;
}
// D10 25.10.2026 (agreed): in the "choose part of speech" list, the form the
// word was found by is always shown: "bar (preteritum) → bære",
// "bar (imperativ) → bare", "bar (ubestemt entall)" for a lemma match.
// The card itself keeps its forms. Norwegian grammar names, as in the card.
const FORM_KEY_LABEL:Record<string,string>={
  lemma:"grunnform",infinitive:"infinitiv",present:"presens",past:"preteritum",preterite:"preteritum",
  imperative:"imperativ",present_perfect:"perfektum",past_perfect:"pluskvamperfektum",
  past_participle:"perfektum partisipp",present_participle:"presens partisipp",passive:"s-passiv",s_passive:"s-passiv",
  singular_indefinite:"ubestemt entall",singular_definite:"bestemt entall",
  plural_indefinite:"ubestemt flertall",plural_definite:"bestemt flertall",
  positive_common:"positiv",positive_neuter:"positiv intetkjønn",positive_plural:"positiv flertall",
  comparative:"komparativ",superlative:"superlativ",superlative_definite:"bestemt superlativ",
};
function oneFormKeyLabel(raw:string):string{
  const k=String(raw||"").toLowerCase().replace(/^(noun|verb|adj|adjective)_/,"");
  if(!k||k==="needs_review")return "";
  // D10 27.10.2026: the only form of an indeclinable word (spille I, noun)
  if(k==="unmarked")return "ubøyelig";
  if(FORM_KEY_LABEL[k])return FORM_KEY_LABEL[k];
  // unknown keys: the closest name by its parts
  if(k.includes("imperative"))return "imperativ";
  if(k.includes("passive"))return "s-passiv";
  if(k.includes("present_participle"))return "presens partisipp";
  if(k.includes("past_participle"))return "perfektum partisipp";
  if(k.includes("superlative"))return "superlativ";
  if(k.includes("comparative"))return "komparativ";
  if(k.includes("plural"))return k.includes("indefinite")?"ubestemt flertall":k.includes("definite")?"bestemt flertall":"flertall";
  if(k.includes("singular"))return k.includes("indefinite")?"ubestemt entall":k.includes("definite")?"bestemt entall":"entall";
  return "";
}
function matchedFormLabel(keys:any):string{
  const list=(Array.isArray(keys)?keys:[keys]).map((k:any)=>oneFormKeyLabel(String(k??""))).filter(Boolean);
  return [...new Set(list)].join(" / ");
}
// a lemma match: the base form name by part of speech (words without forms get none)
function baseFormLabel(pos:any):string{
  const p=String(pos||"").toLowerCase();
  if(p.startsWith("verb"))return "infinitiv";
  if(p.startsWith("noun")||p==="substantiv")return "ubestemt entall";
  if(p.startsWith("adj"))return "positiv";
  return "";
}
function matchRowText(item:any):string{
  const lemma=String(item?.lemma||item?.word||"");
  const form=String(item?.matchedForm||"");
  const isForm=!!form&&normalizeToken(form)!==normalizeToken(lemma);
  if(isForm){
    const label=matchedFormLabel(item?.matchedFormKeys);
    return `${form}${label?` (${label})`:""} → ${lemma}`;
  }
  const keyLabel=matchedFormLabel(item?.matchedFormKeys);
  const label=keyLabel||(item?.indeclinable?"ubøyelig":baseFormLabel(item?.pos||item?.category||""));
  return `${lemma}${label?` (${label})`:""}`;
}
const CHOOSE_POS_UI:Record<AppLanguage,string>={ua:"Оберіть частину мови:",en:"Choose part of speech:",no:"Velg ordklasse:"};
function formatTemplate(tmpl: string, vals?: Record<string,string|number>) {
  if (!vals) return tmpl;
  return Object.entries(vals).reduce((a,[k,v])=>a.replace(new RegExp(`\\{${k}\\}`,"g"),String(v)),tmpl);
}
function makeReadingTranslator(lang: AppLanguage) {
  return (key: ReadingTextKey, vals?: Record<string,string|number>) => {
    const fb = READING_TEXT[lang]?.[key]??READING_TEXT.en[key]??key;
    const g = t(key as any,lang as any);
    return formatTemplate(g&&g!==key?g:fb,vals);
  };
}
// D10 15.10.2026: "≈ " before an AI translation of a word without its own
// Ordbøkene article (low reliability). Display only.
// D10 15.10.2026: source line of a Read-mode preview (word not in the
// database, looked up in Ordbøkene + Lexin; nothing saved yet).
function previewSourceLabel(word: any, lang: AppLanguage): string {
  const src = word?.previewSource;
  if (!src) return "";
  const notFound = src.ordbokene === "not_found";
  const failed = src.ordbokene === "error";
  const more = Number(src.moreArticles || 0);
  // D10 25.10.2026: card divided by NAOB (no Ordbøkene article)
  if (src.naob) {
    const lx = src.lexin === "found";
    if (lang === "ua") return "З NAOB" + (lx ? " і Lexin" : "") + ", немає в Ordbøkene. Слово ще не в базі.";
    if (lang === "no") return "Fra NAOB" + (lx ? " og Lexin" : "") + ", ikke i Ordbøkene. Ordet er ikke i databasen ennå.";
    return "From NAOB" + (lx ? " and Lexin" : "") + ", not in Ordbøkene. Not in the database yet.";
  }
  if (lang === "ua") {
    if (failed) return "Ordbøkene зараз недоступний. Слово ще не в базі.";
    if (notFound) return "Немає в Ordbøkene" + (src.lexin === "found" ? " (переклад з Lexin)" : "") + ". Слово ще не в базі; його можна зберегти.";
    return "З Ordbøkene" + (src.lexin === "found" ? " і Lexin" : "") + ", ще не в базі." + (more ? ` Ще статей: ${more}.` : "");
  }
  if (lang === "no") {
    if (failed) return "Ordbøkene er utilgjengelig nå. Ordet er ikke i databasen ennå.";
    if (notFound) return "Ikke i Ordbøkene" + (src.lexin === "found" ? " (oversettelse fra Lexin)" : "") + ". Ordet er ikke i databasen; det kan lagres.";
    return "Fra Ordbøkene" + (src.lexin === "found" ? " og Lexin" : "") + ", ikke i databasen ennå." + (more ? ` Flere artikler: ${more}.` : "");
  }
  if (failed) return "Ordbøkene is unavailable now. The word is not in the database yet.";
  if (notFound) return "Not in Ordbøkene" + (src.lexin === "found" ? " (translation from Lexin)" : "") + ". Not in the database yet; it can be saved.";
  return "From Ordbøkene" + (src.lexin === "found" ? " and Lexin" : "") + ", not in the database yet." + (more ? ` More articles: ${more}.` : "");
}
function approxMark(item: any, code: "ua"|"en") {
  return item?.[`${code}_approx`]===true?"≈ ":"";
}
// C-1216-13: the review did not confirm this old translation; the card is not trained until it is checked again
function unconfirmedNote(lang: AppLanguage) {
  if(lang==="ua")return "Переклад не підтверджено. У навчанні не показується — запустіть перевірку в «Проблемні слова».";
  if(lang==="no")return "Oversettelsen er ikke bekreftet og brukes ikke i treningen. Kjør kontrollen på nytt under problemord.";
  return "Translation not confirmed. Not used in training — run the check again in the problem words.";
}
function pickTranslation(item: any, lang: AppLanguage) {
  if (!item) return "";
  const ua=item.ua||item.meaning_ua||"";
  const en=item.en||item.meaning_en||"";
  const no=item.no||item.translation_no||item.meaning_no||"";
  const uaM=ua?approxMark(item,"ua")+ua:"";
  const enM=en?approxMark(item,"en")+en:"";
  if(lang==="ua")return uaM||enM||no||"";
  if(lang==="no")return no||enM||uaM||"";
  return enM||uaM||no||"";
}
// Ukrainian and English together (one per line), as on the 360 cards; falls
// back to the single translation for the app language.
function bothTranslations(item: any, lang: AppLanguage) {
  if (!item) return "";
  const ua=String(item.ua||item.meaning_ua||"").trim();
  const en=String(item.en||item.meaning_en||"").trim();
  const uaM=ua?approxMark(item,"ua")+ua:"";
  const enM=en?approxMark(item,"en")+en:"";
  return [...new Set([uaM,enM].filter(Boolean))].join("\n")||pickTranslation(item,lang);
}
function pickCandidateMeaning(c: AnalyzerCandidate,lang: AppLanguage){return pickTranslation({meaning_ua:c.meaning_ua,meaning_en:c.meaning_en,meaning_no:c.meaning_no},lang);}
function hasVerificationData(item: any){return Boolean(item?.verification_tier||item?.tier||item?.verification_evidence||item?.evidence||item?.source_verified||item?.sourceVerified);}
// D10 16.10.2026: the dot uses the server stars when the word has them.
function getVerificationDotColor(item: any,serverStars?: number|null){if(!hasVerificationData(item))return "";return resolveVerification({...item,server_stars:serverStars??null}).dot;}
function VerificationMiniDot({item}:{item:any}){const server=useServerRating(item?.id);const c=getVerificationDotColor(item,server?.stars);if(!c)return null;return <View style={[s.miniDot,{backgroundColor:c}]}/>;}

function getFormLabels(word: any):TrainingFormItem[]{
  // D10 16.11.2026 (C-1116-10): exact part of speech ('adverb' is not a verb, 'pronoun' is not a noun)
  const pos=cardPos(word);
  const isV=pos==="verb",isN=pos==="noun",isA=pos==="adjective";
  const definitions=isV?[
    ["infinitiv","infinitiv"],["presens","presens"],["preteritum","preteritum"],["perfektum","perfektum"],
  ]:isN?[
    ["ubest_entall","ub. ent."],["best_entall","best. ent."],["ubest_flertall","ub. flt."],["best_flertall","best. flt."],
  ]:isA?[
    ["positiv","positiv"],["intetkjonn","intetkjønn"],["flertall","flertall"],["komparativ","komparativ"],["superlativ","superlativ"],["best_superlativ","best. superlativ"],
  ]:[];
  // D10 27.10.2026: an indeclinable word (the article says "ubøyelig", only
  // the unmarked form exists): one row "ubøyelig" with the word itself,
  // instead of an empty forms table.
  if(word?.indeclinable){
    const lemma=String(word?.lemma||word?.word||"").trim();
    const hasOther=definitions.some(([formKey])=>getFormTierValues(word,formKey,"").primaryValues.length>0);
    if(lemma&&!hasOther)return [{label:"ubøyelig",formKey:"ubøyelig",value:lemma,primaryValues:[lemma],alternativeValues:[]}];
  }
  return definitions.flatMap(([formKey,label])=>{
    const fallback=word?.verb_forms?.[formKey]||word?.noun_forms?.[formKey]||word?.adjective_forms?.[formKey]||"";
    const tiers=getFormTierValues(word,formKey,fallback);
    // D10 27.10.2026 (agreed): perfektum is shown with "har" (har brent), the
    // same rule as the training cards (explore.tsx getAllForms)
    const decorate=(value:string)=>isV&&formKey==="infinitiv"
      ?formatInfinitive(value)
      :isV&&formKey==="perfektum"
      ?`har ${value.replace(/^har\s+/i,"")}`
      :isN&&formKey==="ubest_entall"
      ?formatNounIndefinite(value,word)
      :value;
    const primaryValues=tiers.primaryValues.map(decorate);
    const alternativeValues=tiers.alternativeValues.map(decorate);
    return primaryValues.length?[{
      // D10 15.10.2026: "≈ " = forms built from the head of a compound word
      // without its own Ordbøkene article (vinterjakke <- jakke).
      // D10 16.10.2026: " · NAOB" = forms listed in the NAOB article of a noun
      // without Ordbøkene forms (brenne, noun).
      // D10 26.10.2026: "≈ " also before a form built by us from the NAOB
      // forms (presens of a verb, bestemt superlativ of an adjective).
      label:(word?.formsByHead||(Array.isArray(word?.derivedFormKeys)&&word.derivedFormKeys.includes(formKey))?"≈ ":"")+label+(word?.formsSource==="naob"?" · NAOB":""),
      formKey,
      value:primaryValues.join(", "),
      primaryValues,
      alternativeValues,
    }]:[];
  });
}

function normalizeToken(v:string){return String(v||"").toLowerCase().replace(/[.,!?;:()"«»]/g,"").replace(/^å\s+/i,"").replace(/^(en|ei|et)\s+/i,"").trim();}

function adaptV7ResponseToLegacyFormat(v7:any,dict:Map<string,any>,resolvedLexemes:Map<string,any>):{ok:boolean;known:any[];missing:any[];expressions:any[];occurrences:ReadingOccurrence[]}{
  const occurrences:ReadingOccurrence[]=[];
  const items:any[]=v7?.ingestion?.planned_items??[];
  const isOk=v7?.ok===true&&items.length>0;
  const known:any[]=[],missing:any[]=[],expressions:any[]=[];
  for(const item of items){
    const sk=normalizeToken(item.surface_form??""),lk=normalizeToken(item.normalized_lemma??"");
    const lm=(sk&&dict.get(sk))||(lk&&dict.get(lk))||null;
    const resolvedId=item.resolved?.lexeme_id?String(item.resolved.lexeme_id):null;
    const exact=resolvedId?resolvedLexemes.get(resolvedId)||null:null;
    if(item.match_type==="expression"){
      occurrences.push(readingOccurrence(item,exact));
      expressions.push({text:item.surface_form||item.normalized_lemma,lemma:item.normalized_lemma,type:"expression",expression_subtype:item.expression_subtype??null,in_base:!!exact,
        found:exact,
        meaning_ua:exact?.ua||"",meaning_en:exact?.en||"",cefr:exact?.cefr||item.cefr||"",frequency_level:exact?.frequency_level||item.frequency_level||"",chunk_index:item.chunk_index??0});
    } else {
      const r=item.resolved;
      const ld=resolvedId
        ? exact
        : lm;
      occurrences.push(readingOccurrence(item,ld));
      if(ld)known.push({text:item.surface_form,lemma:ld.lemma||item.normalized_lemma,match_type:"single",in_base:true,found:ld,meaning_ua:ld.ua||"",meaning_en:ld.en||""});
      else missing.push({text:item.surface_form,lemma:item.normalized_lemma,type:item.pos??null,in_base:false,found:null,meaning_ua:"",meaning_en:""});
    }
  }
  return{ok:isOk,known,missing,expressions,occurrences};
}

function splitWords(t:string){return String(t||"").split(/\s+/).map(i=>i.trim()).filter(Boolean);}
function splitSentences(t:string){return String(t||"").replace(/\s+/g," ").trim().match(/[^.!?]+[.!?]?/g)?.map(i=>i.trim()).filter(Boolean)||[];}
function makeCandidateId(src:string,kind:string,item:any,idx:number){return `${src}-${kind}-${item?.lemma||item?.text||"item"}-${idx}`;}
function displayCandidateText(item:AnalyzerCandidate){return item.lemma||item.text||"";}
async function boostReadingHits(items:AnalysisItem[],user:string){
  try{const ids=Array.from(new Set(items.map(i=>i.lexeme?.id).filter(Boolean)));if(!ids.length)return;await boostReadingLexemeHitsInSupabase({preferred_user:user,lexemeIds:ids});}catch{}
}

export default function ReadingScreen() {
  const insets = useSafeAreaInsets();
  const window = useWindowDimensions();
  const { theme, fonts, themeName } = useTheme();
  const { preferred_user, app_language } = useSettingsStore();
  const lang = normalizeAppLanguage(app_language);
  const tr = useMemo(()=>makeReadingTranslator(lang),[lang]);

  const [text,setText]=useState("");
  const wordQuery=text;
  const setWordQuery=setText;
  const [wordSearchMessage,setWordSearchMessage]=useState("");
  const [loading,setLoading]=useState(false);
  const [wordLoading,setWordLoading]=useState(false);
  const [pwaLoading,setPwaLoading]=useState(false);
  const [aiTextLoading,setAiTextLoading]=useState(false);
  const [batchAdding,setBatchAdding]=useState(false);
  const [analysis,setAnalysis]=useState<AnalysisItem[]>([]);
  // D10 stage D: other cards of the same lemma (other POS, second card II/III) - separate purple markup.
  const [homonyms,setHomonyms]=useState<any[]>([]);
  const [sentences,setSentences]=useState<string[]>([]);
  const [error,setError]=useState("");
  const [activeSource,setActiveSource]=useState<AnalysisSource|null>(null);
  const [analyzerResult,setAnalyzerResult]=useState<any>(null);
  const [analyzerCandidates,setAnalyzerCandidates]=useState<AnalyzerCandidate[]>([]);
  const [analyzerMessage,setAnalyzerMessage]=useState("");
  const [selectedWord,setSelectedWord]=useState<any>(null);
  const [previewWord,setPreviewWord]=useState<any>(null);
  const [searchCardScale,setSearchCardScale]=useState(1);
  const [searchCardViewport,setSearchCardViewport]=useState(0);
  const [searchCardContent,setSearchCardContent]=useState(0);
  useEffect(()=>{setSearchCardScale(1);setSearchCardContent(0);},[selectedWord?.id,previewWord,lang,window.width,window.height,window.fontScale]);
  useEffect(()=>{
    if(searchCardViewport>0&&searchCardContent>searchCardViewport+3){
      setSearchCardScale(current=>Math.max(0.78,current*Math.min(0.94,searchCardViewport/searchCardContent)));
    }
  },[searchCardViewport,searchCardContent]);
  const searchCardFonts={...fonts,
    word:Math.max(25,Math.min(34,fonts.word))*searchCardScale,
    translation:Math.max(18,Math.min(23,fonts.translation))*searchCardScale,
    base:Math.max(15,Math.min(20,fonts.base)*searchCardScale),
    meta:Math.max(12,Math.min(15,fonts.meta)*searchCardScale)};
  const [wordMatches,setWordMatches]=useState<any[]>([]);
  const [selectedSentence,setSelectedSentence]=useState<string|null>(null);
  const [sentenceAI,setSentenceAI]=useState<SentenceAIResult|null>(null);
  const [sentenceUsage,setSentenceUsage]=useState<any>(null);
  const [sentenceLoading,setSentenceLoading]=useState(false);
  const [sentenceError,setSentenceError]=useState("");
  const [addingWord,setAddingWord]=useState(false);
  const [show360,setShow360]=useState(false);
  const [word360,setWord360]=useState<{id:string;lemma:string;pos?:string}|null>(null);
  const [addingGlobalWord,setAddingGlobalWord]=useState(false);

  // ДОБАВЛЕНО (05.08.2026): прогресс фоновой обработки job'а
  const [jobId,setJobId]=useState<string|null>(null);
  const [jobPhase,setJobPhase]=useState<JobPhase>("processing");
  const [jobPercent,setJobPercent]=useState(0);
  const [jobReviewItems,setJobReviewItems]=useState<any[]>([]);
  const [jobExampleReserves,setJobExampleReserves]=useState<any[]>([]);
  const [problemCards,setProblemCards]=useState<any[]>([]);
  const [showProblems,setShowProblems]=useState(false);
  const [problemSelected,setProblemSelected]=useState<Set<string>>(new Set());
  const [problemBusy,setProblemBusy]=useState(false);
  const [problemMessage,setProblemMessage]=useState("");
  const [problemCount,setProblemCount]=useState<number|null>(null);
  const [problemPageBusy,setProblemPageBusy]=useState(false);
  const [sentenceCards,setSentenceCards]=useState<any[]>([]);
  const [sentenceCount,setSentenceCount]=useState<number|null>(null);
  const [showSentenceCards,setShowSentenceCards]=useState(false);
  const problemOffset=useRef(0);
  // C-1201-08 (decided 01.12.2026): final (hopeless) problems are hidden behind a checkbox, off by default
  const [showFinalProblems,setShowFinalProblems]=useState(false);
  const showFinalProblemsRef=useRef(false);   // read by reloads started from timers (no stale state)
  const [problemFinalCount,setProblemFinalCount]=useState(0);
  const [showFinalJob,setShowFinalJob]=useState(false);
  const jobFinalCount=jobReviewItems.filter((item:any)=>item?.final===true).length+jobExampleReserves.length;
  const visibleJobReviewItems=showFinalJob?jobReviewItems:jobReviewItems.filter((item:any)=>item?.final!==true);
  const [synProblems,setSynProblems]=useState<SynonymProblem[]>([]);
  const [synSelected,setSynSelected]=useState<Set<string>>(new Set());
  // C-1206-03: units whose sources did not answer (own list, re-run as an ordinary analysis)
  const [srcProblems,setSrcProblems]=useState<SourceIncompleteUnit[]>([]);
  const [srcSelected,setSrcSelected]=useState<Set<string>>(new Set());
  const [jobChainRows,setJobChainRows]=useState<JobChainRow[]>([]);
  // C-1114-10: progress of the two-stage job (get-job-status progress.stage_progress)
  const [jobStage,setJobStage]=useState<any>(null);
  const [jobQueue,setJobQueue]=useState<{ahead:number;running_since?:string|null}|null>(null); // C-1207-02
  const stage1RefreshedRef=useRef<string|null>(null);
  const [showJobModal,setShowJobModal]=useState(false);
  const overallPollRef=useRef<ReturnType<typeof setInterval>|null>(null);
  const chainPollRef=useRef<ReturnType<typeof setInterval>|null>(null);
  const resolvedLexemesRef=useRef<Map<string,any>>(new Map());
  const functionWordsRef=useRef<Set<string>>(new Set());
  const analysisRef=useRef<AnalysisItem[]>([]);
  const trackedJobRef=useRef<string|null>(null);
  // C-1123-43 (26.11.2026): a poll starts only when the previous one has answered; after a failed poll the next ticks
  // wait (2, 4, then 8 ticks). Before, every 4 s three requests were sent whatever the database did - on a slow
  // database (Disk IO budget spent, 26.11) they piled up and added to the load
  const overallBusyRef=useRef(false);const chainBusyRef=useRef(false);
  const overallSkipRef=useRef(0);const overallFailRef=useRef(0);
  // Reading mode writes nothing until the user saves selected words; audit
  // mode writes the whole text. The mode used for the shown result is kept
  // so that saving and the refresh after saving follow that same mode.
  const [analysisMode,setAnalysisMode]=useState<TextAnalysisMode>("read");
  const resultModeRef=useRef<TextAnalysisMode>("read");
  // D10 25.10.2026: the "AI analysis" button is removed, the default re-run is PWA
  const lastSourceRef=useRef<AnalysisSource>("pwa");
  const readSaveJobRef=useRef<string|null>(null);
  // D10: audit job started by "Check" for single words; on completion the
  // word list is searched again so new cards (e.g. bok II) appear.
  const wordCheckJobRef=useRef<string|null>(null);
  const wordCheckQueriesRef=useRef<string[]>([]);
  const wordCheckTextRef=useRef<string>("");
  const readSaveTextRef=useRef<string>("");
  // Words sent to the database from reading mode: once processed they are
  // added to the user's learning (the user chose them).
  const readSaveWordsRef=useRef<Set<string>>(new Set());
  // D10 28.10.2026: the analysis that jobs started now belong to (recent analyses)
  const historyIdRef=useRef<string|null>(null);
  const textRef=useRef<string>("");
  useEffect(()=>{textRef.current=text;},[text]);
  useEffect(()=>{analysisRef.current=analysis;},[analysis]);

  async function refreshAnalyzedCards(completedJobId:string){
    const ids=[...new Set(analysisRef.current.map(item=>item.lexeme?.id).filter(Boolean))] as string[];
    const fresh:any[]=[];
    for(let offset=0;offset<ids.length;offset+=150){
      fresh.push(...await getLexemesByIdsFromSupabase(ids.slice(offset,offset+150)));
    }
    if(trackedJobRef.current!==completedJobId)return;
    const byId=new Map(fresh.filter(Boolean).map(word=>[word.id,word]));
    for(const word of fresh.filter(Boolean))resolvedLexemesRef.current.set(word.id,word);
    setAnalysis(previous=>previous.map(item=>{
      const current=item.lexeme;
      const update=current?.id?byId.get(current.id):null;
      return update?{...item,lexeme:{...current,...update}}:item;
    }));
    setSelectedWord((current:any)=>current?.id&&byId.has(current.id)
      ?{...current,...byId.get(current.id)}:current);
  }

  // D10 25.10.2026 (agreed, point 4): problem cards (no translation / no example).
  async function loadProblemCards(includeFinal:boolean=showFinalProblemsRef.current){
    setProblemPageBusy(true);
    try{const rows=await getProblemCardsFromSupabase(300,0,'main',includeFinal);problemOffset.current=rows.length;
      setProblemCards(Array.from(new Map(rows.map(c=>[c.lexeme_id,c])).values()));}
    catch(e:any){console.warn('[problem cards] load failed',e?.message||e);}
    // C-1201-08: the count follows the checkbox; without the new count function the old one (all cards)
    const counts=await getProblemCardsCountsFromSupabase('main').catch(()=>null);
    if(counts){setProblemFinalCount(counts.final);setProblemCount(includeFinal?counts.total:Math.max(counts.total-counts.final,0));}
    else{setProblemFinalCount(0);setProblemCount(await getProblemCardsCountFromSupabase().catch(()=>null));}
    // D10 23.11.2026 (C-1123-15): read-only group "some examples without translation"
    try{setSentenceCards(await getProblemCardsFromSupabase(300,0,'sentences'));}
    catch(e:any){console.warn('[problem cards] sentences load failed',e?.message||e);}
    setSentenceCount(await getProblemCardsCountFromSupabase('sentences').catch(()=>null));
    // D10 28.10.2026: NAOB synonyms without a card (own list, own re-run)
    try{setSynProblems(await getSynonymProblemsFromSupabase(300));}
    catch(e:any){console.warn('[synonym problems] load failed',e?.message||e);}
    // C-1206-03: a missing function (migration not applied yet) leaves the list empty
    try{setSrcProblems(await getSourceIncompleteUnitsFromSupabase(300));}
    catch(e:any){console.warn('[source incomplete] load failed',e?.message||e);}
    setProblemPageBusy(false);
  }
  async function loadMoreProblemCards(){
    if(problemPageBusy)return;
    setProblemPageBusy(true);
    try{const rows=await getProblemCardsFromSupabase(300,problemOffset.current,'main',showFinalProblemsRef.current);
      problemOffset.current+=rows.length;
      setProblemCards(prev=>Array.from(new Map([...prev,...rows].map(c=>[c.lexeme_id,c])).values()));
      if(!rows.length)setProblemCount(problemOffset.current);
    }catch(e:any){setProblemMessage(String(e?.message||e));}
    finally{setProblemPageBusy(false);}
  }
  async function rerunSynonymProblems(){
    const chosen=synProblems.filter((p)=>synSelected.has(`${p.target_kind}:${p.target_text}`));
    const ids=Array.from(new Set(chosen.flatMap((p)=>p.candidate_ids||[]).map(String)));
    const words=Array.from(new Set(chosen.map((p)=>String(p.target_text||"").trim()).filter(Boolean)));
    if(!ids.length||!words.length)return;
    setProblemBusy(true);setProblemMessage("");
    try{
      // C-1201-09 (decided 02.12.2026): no child jobs - the chosen synonyms are run as an ordinary analysis in Audit mode
      // (as the re-run of problem cards, C-1119-12): own entry in the list of analyses, progress window and report; the
      // candidates are marked with this job and recorded when it ends
      const result=await saveSelectedWordsToDatabase(words);
      if(!result?.job?.id)throw new Error(String(result?.message||"analyze-text: no job created"));
      const jobId=String(result.job.id);
      const marked=await markSynonymsRerunByAnalysis(ids,jobId);
      if(!marked?.ok)console.warn('[synonym rerun] mark failed',marked?.error);
      startJobTracking(jobId);
      historyIdRef.current=recordAnalysis({jobId,kind:"word",mode:"audit",preview:words.join(", ")});
      setSynSelected(new Set());
      setProblemMessage(PROBLEM_UI.syn_started[lang]);
      void loadProblemCards();
    }catch(err:any){setProblemMessage(errorText(err,lang));}
    finally{setProblemBusy(false);}
  }
  // C-1206-03: the chosen units are analysed again (Audit, word list: one unit per line); a complete answer removes
  // them from the list on the server
  async function rerunSourceIncomplete(){
    const words=Array.from(new Set(srcProblems.filter((p)=>srcSelected.has(`${p.unit_kind}:${p.unit_text}:${p.pos??""}`))
      .map((p)=>String(p.unit_text||"").trim()).filter(Boolean)));
    if(!words.length)return;
    setProblemBusy(true);setProblemMessage("");
    try{
      const result=await saveSelectedWordsToDatabase(words);
      if(!result?.job?.id)throw new Error(String(result?.message||"analyze-text: no job created"));
      startJobTracking(String(result.job.id));
      historyIdRef.current=recordAnalysis({jobId:String(result.job.id),kind:"word",mode:"audit",preview:words.join(", ")});
      setSrcSelected(new Set());setProblemMessage(PROBLEM_UI.rerun_started[lang]);
    }catch(err:any){setProblemMessage(errorText(err,lang));}
    finally{setProblemBusy(false);}
  }
  useEffect(()=>{void loadProblemCards();},[]);
  async function rerunProblemCards(){
    const words=Array.from(new Set(problemCards.filter((c:any)=>!c.legacy&&problemSelected.has(String(c.lexeme_id)))
      .map((c:any)=>String(c.lemma||"").trim()).filter(Boolean)));
    if(!words.length)return;
    setProblemBusy(true);setProblemMessage("");
    try{
      const result=await saveSelectedWordsToDatabase(words);
      // C-1119-12 (agreed 20.11.2026): a re-run of problem cards is an analysis of its own in Audit mode - its own entry in
      // the list of analyses (was a child under the latest analysis, not visible as a task), progress window and report
      // as for any analysis. No job id = say so instead of "started".
      if(!result?.job?.id)throw new Error(String(result?.message||"analyze-text: no job created"));
      startJobTracking(String(result.job.id));
      historyIdRef.current=recordAnalysis({jobId:String(result.job.id),kind:"word",mode:"audit",preview:words.join(", ")});
      setProblemSelected(new Set());setProblemMessage(PROBLEM_UI.rerun_started[lang]);
    }catch(err:any){setProblemMessage(errorText(err,lang));}
    finally{setProblemBusy(false);}
  }

  // A card is refreshed by exact ID when opened. No analysis/job polling is
  // restarted and the chosen POS, text and sentence selection are preserved.
  useEffect(()=>{
    const id=String(selectedWord?.id||'');
    if(!id)return;
    let active=true;
    getLexemesByIdsFromSupabase([id]).then(([fresh])=>{
      if(!active||!fresh)return;
      resolvedLexemesRef.current.set(id,fresh);
      setSelectedWord((current:any)=>current?.id===id?{...current,...fresh}:current);
      // D10 17.10.2026: the row of this card in the "choose part of speech"
      // list shows the same fresh translation as the card.
      setWordMatches((rows:any[])=>rows.some((row:any)=>row?.id===id)
        ?rows.map((row:any)=>row?.id===id?{...row,...fresh,learned:row.learned,searchQuery:row.searchQuery,ua:fresh.ua||"",en:fresh.en||""}:row)
        :rows);
    }).catch((e:any)=>{if(active)setError(String(e?.message||e));});
    return()=>{active=false;};
  },[selectedWord?.id]);

  // D10 16.10.2026: open a card from another screen (training homonym list):
  // /reading?openLexemeId=<id>&t=<nonce>. Same card view as the search.
  const routeParams=useLocalSearchParams<{openLexemeId?:string;t?:string}>();
  useEffect(()=>{
    const id=typeof routeParams.openLexemeId==="string"?routeParams.openLexemeId:"";
    if(/^[0-9a-f-]{36}$/i.test(id))void openRelatedLexeme(id);
  },[routeParams.openLexemeId,routeParams.t]);

  async function openRelatedLexeme(id:string){
    const cached=resolvedLexemesRef.current.get(id);
    if(cached){setSelectedWord(cached);return;}
    try{
      const [word]=await getLexemesByIdsFromSupabase([id]);
      if(word){resolvedLexemesRef.current.set(id,word);setSelectedWord(word);}
      else setError(`Lexeme ${id} was not found`);
    }catch(e:any){setError(String(e?.message||e));}
  }

  const stats=useMemo(()=>{
    const total=analysis.length,learned=analysis.filter(i=>i.status==="learned").length;
    const inBase=analysis.filter(i=>i.status==="in_base").length,unknown=analysis.filter(i=>i.status==="unknown").length;
    const functionWords=analysis.filter(i=>i.status==="function").length;
    return{total,learned,inBase,unknown,functionWords,coverage:total>0?Math.round(((learned+inBase+functionWords)/total)*100):0};
  },[analysis]);

  // Reading mode: a word in the database (yellow) can be chosen for learning;
  // a word not in the database (red) is saved to the database first.
  const isSelectable=(i:AnalyzerCandidate)=>!i.added&&(i.status==="unknown"||(resultModeRef.current==="read"&&i.status==="in_base"&&Boolean(i.lexeme?.id)));
  const selectedCandidates=analyzerCandidates.filter(i=>i.selected&&isSelectable(i));
  const unknownCandidatesCount=analyzerCandidates.filter(i=>i.status==="unknown").length;
  const inBaseCandidatesCount=analyzerCandidates.filter(i=>i.status==="in_base"||i.status==="learned").length;
  const uniqueUnknownWords=Array.from(new Set(analysis.filter(i=>i.status==="unknown"&&i.normalized).map(i=>i.normalized)));
  const uniqueInBaseWords=Array.from(new Map(analysis.filter(i=>i.status==="in_base"&&i.normalized).map(i=>[i.normalized,i])).values());

  // ─── job progress polling ──────────────────────────────────────────────
  function stopOverallPolling(){if(overallPollRef.current){clearInterval(overallPollRef.current);overallPollRef.current=null;}}
  function stopChainPolling(){if(chainPollRef.current){clearInterval(chainPollRef.current);chainPollRef.current=null;}}

  async function pollOverallProgress(id:string){
    if(overallBusyRef.current)return;
    if(overallSkipRef.current>0){overallSkipRef.current--;return;}
    overallBusyRef.current=true;
    try{
      // Статус — источник истины про завершённость (см. комментарий в
      // services/api.ts у getJobStatus). Percent — только для отображения
      // числа на иконке, пока обработка идёт.
      const statusRow=await getJobStatus(id);
      const status=String(statusRow?.status||"");

      if(status==="completed"){
        setJobPhase("completed");
        void loadProblemCards();
        setJobReviewItems(Array.isArray((statusRow as any)?.review_items)?(statusRow as any).review_items:[]);
        setJobExampleReserves(Array.isArray((statusRow as any)?.example_reserves)?(statusRow as any).example_reserves:[]);
        setJobPercent(100);
        stopOverallPolling();
        stopChainPolling();
        // C-1116-16: the job changed the cards - stars and help popups are read again from the server
        invalidateAllServerRatings();
        void refreshAnalyzedCards(id).catch(error=>console.error('Reading card refresh failed:',error));
        if(wordCheckJobRef.current===id){
          wordCheckJobRef.current=null;
          const queries=wordCheckQueriesRef.current;wordCheckQueriesRef.current=[];
          if(textRef.current.trim()===wordCheckTextRef.current){
            void refreshWordMatches(queries).catch(error=>console.error('Word check refresh failed:',error));
          }
        }
        if(readSaveJobRef.current===id){
          // Words saved from reading mode are now in the database: re-read the
          // same text (still without writing) so statuses and cards update.
          // Skipped when the user has changed the text in the meantime.
          readSaveJobRef.current=null;
          const savedWords=readSaveWordsRef.current;readSaveWordsRef.current=new Set();
          if(textRef.current.trim()===readSaveTextRef.current){
            void runAnalysis(lastSourceRef.current,{mode:"read",keepJobTracking:true})
              .then(candidates=>addSavedWordsToLearning(candidates,savedWords));
          }
        }
        return;
      }
      if(status==="needs_manual_review"){
        // D10 26.10.2026 (agreed): the job itself ran to the end (execution
        // completed) and only some words did not pass the completion check:
        // "Done, some words need review" with the list, not "manual review".
        // A job that really stopped keeps "needs_review".
        const executionDone=String((statusRow as any)?.execution_state||"")==="completed";
        if(executionDone){
          setJobPhase("completed_review");
          setJobReviewItems(Array.isArray((statusRow as any)?.review_items)?(statusRow as any).review_items:[]);
        setJobExampleReserves(Array.isArray((statusRow as any)?.example_reserves)?(statusRow as any).example_reserves:[]);
          void loadProblemCards();
        }else{
          setJobPhase("needs_review");
        }
        stopOverallPolling();
        stopChainPolling();
        invalidateAllServerRatings(); // C-1116-16
        // D10 17.10.2026 (agreed): a job that ended "for review" has still
        // written most cards; the shown cards and the "choose part of speech"
        // list are re-read from the database too (read only, nothing saved).
        void refreshAnalyzedCards(id).catch(error=>console.error('Reading card refresh failed:',error));
        if(wordCheckJobRef.current===id){
          wordCheckJobRef.current=null;
          const queries=wordCheckQueriesRef.current;wordCheckQueriesRef.current=[];
          if(textRef.current.trim()===wordCheckTextRef.current){
            void refreshWordMatches(queries).catch(error=>console.error('Word check refresh failed:',error));
          }
        }
        return;
      }

      const progress=await getJobProgress(id);
      // C-1207-02: waiting in the analysis queue (get-job-status progress.queue)
      setJobQueue(progress?.queue?.waiting?{ahead:Number(progress.queue.ahead)||1,running_since:progress.queue.running_since??null}:null);
      const percent=Number(progress?.progress_percent??0);
      setJobPercent(Number.isFinite(percent)?percent:0);
      setJobPhase("processing");
      // C-1114-10: stage view; when stage 1 is done its cards are shown at once (stage 2 still runs)
      const stage=progress?.stage_progress??null;
      if(stage)setJobStage(stage); // retain stage arrows across a transient missing progress snapshot
      if(stage?.stage1?.state==="done"&&stage1RefreshedRef.current!==id){
        stage1RefreshedRef.current=id;
        invalidateAllServerRatings(); // C-1116-16: stage 1 rewrote the cards
        void refreshAnalyzedCards(id).catch(error=>console.error('Reading card refresh after stage 1 failed:',error));
      }
      overallFailRef.current=0;
    }catch{
      // transient errors (network hiccup) — keep previous state, try again
      // on the next tick rather than showing a broken icon.
      overallFailRef.current=Math.min(overallFailRef.current+1,3);
      overallSkipRef.current=2**overallFailRef.current; // C-1123-43: back off on a slow / failing database
    }finally{overallBusyRef.current=false;}
  }

  async function pollChainProgress(id:string){
    if(chainBusyRef.current)return; // C-1123-43: one request at a time
    chainBusyRef.current=true;
    try{
      const rows=await getJobChainProgress(id);
      setJobChainRows(rows);
    }catch{
      // keep last known rows on transient error
    }finally{chainBusyRef.current=false;}
  }

  function startJobTracking(id:string){
    trackedJobRef.current=id;
    overallSkipRef.current=0;overallFailRef.current=0; // C-1123-43: a new job starts without a back-off
    setJobId(id);
    setJobPhase("processing");
    setJobPercent(0);
    setJobReviewItems([]);
    setJobExampleReserves([]);
    setJobChainRows([]);
    setJobStage(null);
    setJobQueue(null);
    stopOverallPolling();
    pollOverallProgress(id);
    overallPollRef.current=setInterval(()=>pollOverallProgress(id),OVERALL_POLL_MS);
  }

  // C-1116-08: a running job opened from the analysis history gets the same full window (stages, chains) and
  // live polling as a job started on this screen; it becomes the tracked job of the screen
  function openJobFromHistory(id:string){
    startJobTracking(id);
    setShowJobModal(true);
    pollChainProgress(id);
    stopChainPolling();
    chainPollRef.current=setInterval(()=>pollChainProgress(id),CHAIN_POLL_MS);
  }

  function clearJobTracking(){
    trackedJobRef.current=null;
    stopOverallPolling();
    stopChainPolling();
    setJobId(null);
    setJobPhase("processing");
    setJobPercent(0);
    setJobChainRows([]);
    setShowJobModal(false);
  }

  function openJobModal(){
    if(!jobId)return;
    setShowJobModal(true);
    if(jobPhase==="processing"){
      pollChainProgress(jobId);
      stopChainPolling();
      chainPollRef.current=setInterval(()=>pollChainProgress(jobId),CHAIN_POLL_MS);
    }
  }

  function closeJobModal(){
    setShowJobModal(false);
    stopChainPolling();
  }

  useEffect(()=>{
    return()=>{stopOverallPolling();stopChainPolling();};
  },[]);
  // ─────────────────────────────────────────────────────────────────────

  function clearText(){setText("");setAnalysis([]);setHomonyms([]);setSentences([]);setError("");setSelectedWord(null);setSelectedSentence(null);setSentenceAI(null);setSentenceUsage(null);setSentenceError("");setAddingWord(false);setActiveSource(null);setAnalyzerResult(null);setAnalyzerCandidates([]);setAnalyzerMessage("");setWordSearchMessage("");setWordMatches([]);setPreviewWord(null);clearJobTracking();}
  function clearWordSearch(){setWordQuery("");setWordSearchMessage("");setPreviewWord(null);setWordMatches([]);setSelectedWord(null);}
  function openSentence(sentence:string){setSelectedSentence(sentence);setSentenceAI(null);setSentenceUsage(null);setSentenceError("");}

  async function buildLocalDictionary(){
    const lexemes=await getReadingLexemesFromSupabase(preferred_user);
    // Function words are not learning lexemes: kept apart, never in dict.
    try{
      const keys=await getFunctionWordKeysFromSupabase();
      functionWordsRef.current=new Set([...keys].map(k=>normalizeToken(k)).filter(Boolean));
    }catch(e){console.warn("Function word list not loaded:",e);}
    const dict=new Map<string,any>();
    function addKey(raw:any,word:any){const k=normalizeToken(String(raw||""));if(!k)return;const ex=dict.get(k);if(!ex||(word.learned&&!ex.learned)||(!word.homograph_key&&ex.homograph_key&&!(ex.learned&&!word.learned)))dict.set(k,word);}
    function addVariants(raw:any,word:any){const v=String(raw||"").trim();if(!v)return;[v,v.replace(/^å\s+/i,""),v.replace(/^(en|ei|et)\s+/i,"")].forEach(x=>addKey(x,word));}
    lexemes.forEach((w:any)=>[w.lemma,w.word,w.display_form,w.canonical,w.f1,w.f2,w.f3,w.f4,w.f5].forEach(k=>addVariants(k,w)));
    return {dict,byId:new Map(lexemes.filter((w:any)=>w.id).map((w:any)=>[String(w.id),w])),learnedIds:new Set<string>(lexemes.filter((w:any)=>w.learned&&w.id).map((w:any)=>String(w.id)))};
  }

  // D10 stage D: cards of the same lemma as a word of the text, other than the
  // card shown in the text (other POS, homograph card II/III). Shown purple in a
  // separate list, never in the sentence markup.
  function collectHomonyms(items:AnalysisItem[],byId:Map<string,any>){
    const byLemma=new Map<string,any[]>();
    for(const w of byId.values()){const k=normalizeToken(String(w?.lemma||""));if(!k)continue;const list=byLemma.get(k)||[];list.push(w);byLemma.set(k,list);}
    const shown=new Set(items.map(i=>String(i.lexeme?.id||"")).filter(Boolean));
    const out=new Map<string,any>();
    for(const i of items){if(!i.lexeme)continue;for(const w of byLemma.get(normalizeToken(String(i.lexeme.lemma||"")))||[]){const id=String(w?.id||"");if(id&&!shown.has(id)&&!out.has(id))out.set(id,w);}}
    return [...out.values()];
  }

  async function analyzeTextLocal(options?:{countReadingHits?:boolean}){
    const {dict,byId,learnedIds}=await buildLocalDictionary();
    resolvedLexemesRef.current=byId;
    const result=splitWords(text).map(raw=>{
      const normalized=normalizeToken(raw),found=dict.get(normalized);
      let status:WordStatus="unknown";
      if(found?.learned)status="learned";else if(found)status="in_base";else if(functionWordsRef.current.has(normalized))status="function";
      return{text:raw,normalized,status,lexeme:found||null,translation:found?pickTranslation(found,lang):""};
    });
    setAnalysis(result);setHomonyms(collectHomonyms(result,byId));setSentences(splitSentences(text));if(options?.countReadingHits!==false)boostReadingHits(result,preferred_user);
    return{dictionary:dict,resolvedLexemes:byId,learnedIds,localAnalysis:result};
  }

  function rebuildAnalysisFromEdgeResult(result:any,learnedIds:Set<string>,countReadingHits=true){
    const na:AnalysisItem[]=readingOccurrences(text,result.occurrences,tokenizeAnalysis).map(({raw,card})=>{
      const k=normalizeToken(raw);
      const found=card?{...card,learned:learnedIds.has(card.id)}:null;
      const status:WordStatus=found?(found.learned?"learned":"in_base"):(functionWordsRef.current.has(k)?"function":"unknown");
      return {text:raw,normalized:k,status,lexeme:found,translation:found?pickTranslation(found,lang):""};
    });
    setAnalysis(na);setHomonyms(collectHomonyms(na,resolvedLexemesRef.current||new Map()));setSentences(splitSentences(text));if(countReadingHits)boostReadingHits(na,preferred_user);
  }

  function getCandidateLocalStatus(item:any,dict:Map<string,any>){
    if(item?.in_base===true){const lx=item?.found||null;if(lx?.learned)return{status:"learned" as WordStatus,lexeme:lx};return{status:"in_base" as WordStatus,lexeme:lx};}
    const isFunctionWord=()=>[item?.lemma,item?.text,item?.word].some(raw=>functionWordsRef.current.has(normalizeToken(String(raw||""))));
    if(item?.in_base===false)return{status:(isFunctionWord()?"function":"unknown") as WordStatus,lexeme:null};
    const keys=new Set<string>();
    [item?.lemma,item?.text,item?.word,item?.canonical,item?.display_form,item?.found?.lemma,item?.found?.word,item?.found?.display_form,item?.found?.canonical].forEach(raw=>{const v=String(raw||"").trim();if(!v)return;[v,v.replace(/^å\s+/i,""),v.replace(/^(en|ei|et)\s+/i,"")].map(normalizeToken).filter(Boolean).forEach(k=>keys.add(k));});
    for(const k of keys){const f=dict.get(k);if(f?.learned)return{status:"learned" as WordStatus,lexeme:f};if(f)return{status:"in_base" as WordStatus,lexeme:f};}
    if(item?.found)return{status:"in_base" as WordStatus,lexeme:item.found};
    if(isFunctionWord())return{status:"function" as WordStatus,lexeme:null};
    return{status:"unknown" as WordStatus,lexeme:null};
  }

  function buildAnalyzerCandidates(result:any,source:AnalysisSource,dict:Map<string,any>,mode:TextAnalysisMode="audit",learnedIds:Set<string>=new Set()){
    const map=(item:any,index:number,kind:AnalyzerCandidate["kind"]):AnalyzerCandidate=>{
      const local=getCandidateLocalStatus(item,dict);
      return{id:makeCandidateId(source,kind,item,index),selected:false,source,kind,status:local.status,lexeme:local.lexeme,
        text:item.text||item.lemma||"",lemma:item.lemma||item.text||"",type:item.type||(kind==="expression"?"expression":""),
        meaning_ua:item.meaning_ua||item.translation_ua||item.ua||"",meaning_en:item.meaning_en||item.translation_en||item.en||"",
        meaning_no:item.meaning_no||item.translation_no||item.no||"",example:item.example||"",confidence:item.confidence||"",
        cefr:item.cefr||"",frequency_level:item.frequency_level||"",expression_subtype:item.expression_subtype||"",raw:item};
    };
    // Function words are recognised but never offered as candidates (D10 F4).
    const base=[...(result?.missing||[]).map((i:any,idx:number)=>map(i,idx,"missing")),...(result?.expressions||[]).map((i:any,idx:number)=>map(i,idx,"expression"))]
      .filter(c=>c.status!=="function");
    if(mode!=="read")return base;
    // Reading mode: words of the text that are in the database but not yet in
    // the user's learning are offered too, so the user decides what to learn.
    const seen=new Set(base.map(c=>c.lexeme?.id).filter(Boolean));
    const known:AnalyzerCandidate[]=[];
    (result?.known||[]).forEach((item:any,idx:number)=>{
      const id=item?.found?.id;
      if(!id||seen.has(id)||learnedIds.has(String(id))||item?.found?.learned)return;
      seen.add(id);
      const c=map(item,idx,"known");
      known.push({...c,status:"in_base",lexeme:item.found,type:item.found?.pos||item.found?.type||c.type});
    });
    return[...base,...known];
  }

  function toggleCandidate(id:string){setAnalyzerCandidates(prev=>prev.map(item=>{if(item.id!==id)return item;if(!isSelectable(item))return item;return{...item,selected:!item.selected};}));}
  function selectAllUnknownCandidates(){setAnalyzerCandidates(prev=>prev.map(item=>({...item,selected:item.status==="unknown"&&!item.added})));}
  function unselectAllCandidates(){setAnalyzerCandidates(prev=>prev.map(item=>({...item,selected:false})));}

  // D10 23.10.2026: a checked word is found by its lemma/headword AND as a
  // form of other cards (tok -> ta, er -> være, var -> være). Lemma matches
  // first; a form lookup that fails only adds nothing.
  async function searchWordWithForms(query:string):Promise<any[]>{
    // D10 25.10.2026 (agreed): Ukrainian input -> cards whose translation is
    // exactly the word; Latin input -> Norwegian as before, English only when
    // nothing Norwegian was found. The list itself is unchanged.
    if(isCyrillicWord(query)){
      // D10 24.11.2026 (C-1123-21, agreed): Ukrainian first, as before (common letters too); a Russian word (or a
      // common-letters word Ukrainian did not find) -> Norwegian word(s) through Lexin bokmål-russisk, then the
      // usual Norwegian database search. Nothing in the database -> [] -> the usual preview path.
      const language=cyrillicLanguage(query);
      if(language!=="ru"){
        try{const uk=await searchLexemesByTranslationInSupabase(query,"uk");if(uk.length||language==="uk")return uk;}
        catch(e){console.warn("Translation lookup failed:",e);if(language==="uk")return [];}
      }
      try{
        const lemmas=await norwegianLemmasFromRussian(query);
        const out:any[]=[];
        for(const lemma of lemmas){
          const items=(await searchWordWithFormsNorwegian(lemma)).filter((i:any)=>!i?.isPreviewVariant);
          out.push(...items.map((i:any)=>({...i,matchedTranslation:query,matchedLanguage:"ru"})));
        }
        return Array.from(new Map(out.map((i:any)=>[String(i?.id||i?.lemma||""),i])).values());
      }catch(e){console.warn("Russian lookup failed:",e);return [];}
    }
    const norwegian=await searchWordWithFormsNorwegian(query);
    if(norwegian.length)return norwegian;
    try{return await searchLexemesByTranslationInSupabase(query,"en");}catch(e){console.warn("Translation lookup failed:",e);return [];}
  }

  async function searchWordWithFormsNorwegian(query:string):Promise<any[]>{
    const r=await searchLexemeInSupabase(query);
    const byLemma:any[]=r?.found&&Array.isArray(r.items)?r.items:[];
    let byForm:any[]=[];
    try{byForm=await searchLexemesByFormInSupabase(query);}catch(e){console.warn("Form lookup failed:",e);}
    const seen=new Set(byLemma.map((item:any)=>String(item?.id||"")));
    const merged=[...byLemma,...byForm.filter((item:any)=>!seen.has(String(item?.id||"")))];
    // D10 27.10.2026 (agreed, B): Read mode, the word is in the database only
    // as a form of other cards (bar -> bære, bare) -> the dictionary cards
    // whose headword IS the word (bar noun / adjective) are listed too, as
    // preview rows (nothing is written). Cards reached through a form
    // (matchedForm set: bære, bare again) are dropped, so nothing is doubled.
    if(analysisMode!=="audit"&&!byLemma.length&&byForm.length){
      try{
        const preview=await previewWordFromSources(query);
        const variants:any[]=preview?Array.isArray(preview.variants)&&preview.variants.length?preview.variants:[preview]:[];
        const asked=normalizeToken(query);
        for(const v of variants){
          if(v?.matchedForm)continue;
          if(normalizeToken(String(v?.lemma||""))!==asked)continue;
          merged.push({...v,isPreviewVariant:true,isHeadwordPreview:true});
        }
      }catch(e){console.warn("Headword preview failed:",e);}
    }
    return merged;
  }

  // D10: re-reads the checked words after their audit job (same mapping as checkWord).
  async function refreshWordMatches(queries:string[]){
    const found:any[]=[];
    for(const query of queries){
      const items=await searchWordWithForms(query);
      if(items.length){
        found.push(...items.map((item:any)=>({...item,learned:false,ua:item.ua||"",en:item.en||"",category:item.type||item.category||"",searchQuery:query})));
      }
    }
    if(textRef.current.trim()!==wordCheckTextRef.current)return;
    setWordMatches(found);
    setWordSearchMessage(found.length?tr("word_found"):tr("could_not_process_word"));
  }

  // C-1206-04: one Check at a time - the button was disabled only after the first awaited search, so a double tap ran
  // checkWord twice (two jobs of the same input, 13315e45 / 31294304)
  const checkWordBusyRef=useRef(false);
  async function checkWord(){
    if(checkWordBusyRef.current)return;
    checkWordBusyRef.current=true;
    // C-1207-03: the button answers at once - before, the first awaited dictionary search ran with the button still
    // enabled and without a spinner, a tap looked lost and was repeated (the repeat was ignored, or ran as a new
    // analysis once the first had answered)
    setWordLoading(true);
    try{
      let exactExpression = false;
      if (!isUnitAuditInput(wordQuery) && !/[.!?;\r\n]/.test(wordQuery)) {
        const matches = await searchWordWithForms(wordQuery.trim());
        const asked = expressionInputKey(wordQuery);
        exactExpression = matches.some((item:any) =>
          [item.lemma, item.word, item.display_form].some(value =>
            typeof value === 'string' && expressionInputKey(value) === asked));
      }
      if (!isUnitAuditInput(wordQuery, exactExpression)) {
        await runAnalysis("pwa");return;
      }
      const queries:string[]=[];
      const prefetched=new Map<string,any[]>();
      for(const entry of analysisInputEntries(wordQuery)){
        const full=analysisUnitQuery(entry,true);
        let knownExpression=false;
        if(/^(en|ei|et)\s+\S+$/u.test(full)){
          const matches=await searchWordWithForms(full);
          knownExpression=matches.some((item:any)=>
            String(item.pos??item.category??item.type??'').toLowerCase()==='expression'&&
            [item.lemma,item.word,item.display_form].some(value=>
              typeof value==='string'&&expressionInputKey(value)===full));
          if(matches.length)prefetched.set(analysisUnitQuery(entry,knownExpression),matches);
        }
        const query=analysisUnitQuery(entry,knownExpression);
        if(query&&!queries.includes(query))queries.push(query);
      }
      if(!queries.length){setWordSearchMessage(tr("enter_word_to_check"));return;}
      setWordLoading(true);setWordSearchMessage("");setSelectedWord(null);setWordMatches([]);setPreviewWord(null);
      const found:any[]=[];let firstUnknown:string|null=null;
      for(const query of queries){
        const items=prefetched.get(query)??await searchWordWithForms(query);
        if(items.length){
          found.push(...items.map((item:any)=>({...item,learned:false,ua:item.ua||"",en:item.en||"",category:item.type||item.category||"",searchQuery:query})));
        }else if(!firstUnknown){firstUnknown=query;}
      }
      setWordMatches(found);
      // D10 (14.10.2026): in Audit mode "Check" also writes the words through
      // the audit job, known words included, so the job chain (verification,
      // second homograph cards, enrichment) runs for them. Read mode is unchanged.
      if(analysisMode==="audit"){
        // D10 25.10.2026: a Ukrainian / English word goes to the job as the
        // Norwegian lemma(s) it was found as; a word found nowhere is not sent.
        const jobWords:string[]=[];
        for(const query of queries){
          const own=found.filter((item:any)=>item.searchQuery===query);
          if(own.length&&own.some((item:any)=>item.matchedLanguage)){jobWords.push(...own.map((item:any)=>String(item.lemma||"")));continue;}
          if(own.length||!isCyrillicWord(query)&&query!==firstUnknown){jobWords.push(query);continue;}
          const r=await inspectWordViaAppsScript(query);
          const variants:any[]=r?.preview?Array.isArray(r.preview.variants)&&r.preview.variants.length?r.preview.variants:[r.preview]:[];
          if(r?.preview?.matchedLanguage)jobWords.push(...variants.map((v:any)=>String(v.lemma||v.word||"")));
          else if(!isCyrillicWord(query))jobWords.push(query);
        }
        const sendWords=Array.from(new Set(jobWords.map(w=>w.trim()).filter(Boolean)));
        if(!sendWords.length){setWordSearchMessage(tr("could_not_process_word"));return;}
        const result=await saveSelectedWordsToDatabase(sendWords);
        if(result?.job?.id){
          wordCheckJobRef.current=String(result.job.id);wordCheckQueriesRef.current=queries;wordCheckTextRef.current=wordQuery.trim();
          startJobTracking(String(result.job.id));
          // D10 28.10.2026: a word check in Audit mode is an analysis of its own
          historyIdRef.current=recordAnalysis({jobId:String(result.job.id),kind:"word",mode:"audit",preview:sendWords.join(", ")});
        }
        const queued=tr("saved_selected_queued",{count:sendWords.length});
        setWordSearchMessage(found.length ? withEnglishNote(`${tr("word_found")} · ${queued}`,found,lang) : queued);
        return;
      }
      if(found.length){setWordSearchMessage(withEnglishNote(firstUnknown ? `${tr("word_found")} · ${tr("not_in_base")}: ${firstUnknown}` : tr("word_found"),found,lang));return;}
      if(firstUnknown){
        const r=await inspectWordViaAppsScript(firstUnknown);
        if(r?.preview){showPreview(r.preview,withEnglishNote(tr("new_word_review_preview"),[r.preview],lang));return;}
        setWordSearchMessage((r as any)?.message||tr("could_not_process_word"));
      }
    }catch(err:any){setWordSearchMessage(errorText(err,lang));}finally{setWordLoading(false);checkWordBusyRef.current=false;}
  }

  // D10 25.10.2026 (agreed): a previewed word with several cards (other part of
  // speech, homograph card II/III) is shown like the database matches: first
  // the list, a tap opens the preview of that card. One card -> its preview.
  function showPreview(preview:any,message:string){
    const variants:any[]=Array.isArray(preview?.variants)?preview.variants:[];
    if(variants.length>1){setPreviewWord(null);setWordMatches(variants.map((v:any)=>({...v,isPreviewVariant:true})));setWordSearchMessage(message);return;}
    setPreviewWord(preview);setWordSearchMessage(message);
  }

  async function inspectUnknownWord(value:string){
    const q=normalizeToken(value);if(!q)return;
    setWordQuery(q);setPreviewWord(null);setSelectedWord(null);setWordMatches([]);setWordSearchMessage("");
    try{
      setWordLoading(true);const lookupItems=await searchWordWithForms(q);
      if(lookupItems.length){
        const items=lookupItems.map((item:any)=>({...item,learned:false,ua:item.ua||"",en:item.en||"",category:item.type||item.category||"",searchQuery:q}));
        setWordMatches(items);setWordSearchMessage(withEnglishNote(tr("word_found"),items,lang));return;
      }
      const r=await inspectWordViaAppsScript(q);
      if(r?.found&&r?.item){setSelectedWord({...r.item,learned:false,ua:r.item.ua||"",en:r.item.en||"",category:r.item.type||r.item.category||""});setWordSearchMessage(tr("word_found"));return;}
      if(r?.preview){showPreview(r.preview,withEnglishNote(tr("preview_ready"),[r.preview],lang));return;}
      setWordSearchMessage((r as any)?.message||tr("could_not_process_word"));
    }catch(err:any){setWordSearchMessage(errorText(err,lang));}finally{setWordLoading(false);}
  }

  // D10 15.10.2026: the preview of a word from the dictionaries is saved the
  // same way as words selected in Read mode (job through the audit pipeline,
  // then added to the user's learning). addPreviewWordViaAppsScript was a stub
  // that always failed after enrich-word was removed.
  async function addWordToGlobalBase(){
    try{if(!previewWord)return;setAddingGlobalWord(true);
      const word=String(previewWord.lemma||previewWord.word||"").trim();if(!word)return;
      const result=await saveSelectedWordsToDatabase([word]);
      if(result?.job?.id){
        readSaveJobRef.current=String(result.job.id);readSaveTextRef.current=text.trim();
        readSaveWordsRef.current=new Set([normalizeToken(word)].filter(Boolean));
        // after processing the word list is searched again: its card opens
        wordCheckJobRef.current=String(result.job.id);wordCheckQueriesRef.current=[normalizeToken(word)];wordCheckTextRef.current=text.trim();
        startJobTracking(String(result.job.id));
        recordChildJob(historyIdRef.current,{jobId:String(result.job.id),kind:"save_preview",words:[word],mode:analysisMode});
      }
      setWordSearchMessage(tr("saved_selected_queued",{count:1}));setPreviewWord(null);}
    catch(err:any){setWordSearchMessage(errorText(err,lang));}finally{setAddingGlobalWord(false);}
  }

  async function loadSentenceAI(){
    try{if(!selectedSentence)return;setSentenceLoading(true);setSentenceError("");
      const data=await translateSentenceWithAI({sentence:selectedSentence,profileKey:preferred_user,targetLanguage:lang==="ua"?"ua":"en"});
      setSentenceAI(data.result||null);setSentenceUsage(data.usage||null);
    }catch(err:any){setSentenceError(errorText(err,lang));}finally{setSentenceLoading(false);}
  }

  async function addCurrentWordToLearning(){
    try{if(!selectedWord?.id)return;setAddingWord(true);await addLexemeToLearningFromSupabase({preferred_user,lexemeId:selectedWord.id});
      setAnalysis(prev=>prev.map(item=>item.lexeme?.id===selectedWord.id?{...item,status:"learned",lexeme:{...item.lexeme,learned:true}}:item));
      setSelectedWord({...selectedWord,learned:true});
    }catch(err:any){setError(errorText(err,lang));}finally{setAddingWord(false);}
  }

  async function runAnalysis(source: AnalysisSource,options?:{mode?:TextAnalysisMode;keepJobTracking?:boolean}):Promise<AnalyzerCandidate[]>{
    const isPwa=source==="pwa";
    const mode=options?.mode??analysisMode;
    try{
      if(!text.trim())return[];
      if(isPwa)setPwaLoading(true);else setAiTextLoading(true);
      setLoading(true);setError("");setAnalyzerMessage("");setAnalyzerResult(null);setAnalyzerCandidates([]);setActiveSource(source);
      // A job that is still being processed keeps its ⏳ indicator when another
      // analysis is started; only a finished or failed job is cleared.
      const jobStillRunning=Boolean(jobId)&&jobPhase==="processing";
      if(!options?.keepJobTracking&&!jobStillRunning){clearJobTracking();readSaveJobRef.current=null;}
      lastSourceRef.current=source;resultModeRef.current=mode;
      // The refresh after saving is not a new reading: reading hits are not counted again.
      const countReadingHits=!options?.keepJobTracking;
      const{dictionary,resolvedLexemes,learnedIds}=await analyzeTextLocal({countReadingHits});

      const result=await analyzeTextViaAppsScript(text.trim(),{analysisMode:mode});
      console.log('JOB DEBUG result.ok:', result?.ok);
      console.log('JOB DEBUG result.job:', JSON.stringify(result?.job));
      console.log('JOB DEBUG result keys:', result?Object.keys(result):'no result');
      if(!result?.ok)throw new Error(result?.message||(isPwa?"PWA text analyzer failed":"AI text analyzer failed"));
      const exactIds:string[]=[...new Set<string>((result?.ingestion?.planned_items||[]).map((item:any)=>item?.resolved?.lexeme_id).filter(Boolean).map((id:any):string=>String(id)))]
        .filter(id=>!resolvedLexemes.has(id));
      if(exactIds.length){
        const hydrated=await getLexemesByIdsFromSupabase(exactIds);
        hydrated.forEach((word:any)=>resolvedLexemes.set(String(word.id),word));
      }
      resolvedLexemesRef.current=resolvedLexemes;
      const adapted=adaptV7ResponseToLegacyFormat(result,dictionary,resolvedLexemes);
      rebuildAnalysisFromEdgeResult(adapted,learnedIds,countReadingHits);
      const candidates=buildAnalyzerCandidates(adapted,source,dictionary,mode,learnedIds);
      setAnalyzerResult(adapted);setAnalyzerCandidates(candidates);
      const unk=candidates.filter(i=>i.status==="unknown").length,inB=candidates.filter(i=>i.status==="in_base"||i.status==="learned").length;
      setAnalyzerMessage(tr(isPwa?"pwa_ready":"ai_ready",{inBase:inB,unknown:unk}));
      // D10 28.10.2026 (agreed): a new analysis in "recent analyses" (the
      // re-read after saving, keepJobTracking, is not a new analysis)
      if(!options?.keepJobTracking){
        historyIdRef.current=recordAnalysis({jobId:result?.job?.id?String(result.job.id):null,kind:"text",mode,
          preview:text.trim(),counts:{inBase:inB,unknown:unk},
          unknownWords:candidates.filter(i=>i.status==="unknown").map(c=>String(c.lemma||c.text||""))});
      }
      // ДОБАВЛЕНО (05.08.2026): job.id уже возвращается analyze-text (см.
      // response shape {ok, job, ingestion, orchestrator}) — начинаем
      // отслеживать фоновую обработку сразу после успешного анализа.
      if(result?.job?.id){
        startJobTracking(String(result.job.id));
      }
      return candidates;
    }catch(err:any){setAnalyzerMessage(errorText(err,lang));return[];}
    finally{if(isPwa)setPwaLoading(false);else setAiTextLoading(false);setLoading(false);}
  }

  // Reading mode: write only what the user selected.
  //   red (not in the database)  -> sent as a word list through the audit
  //     pipeline (verification, enrichment, learning admission); added to the
  //     user's learning after processing (addSavedWordsToLearning);
  //   yellow (in the database)   -> added to the user's learning now.
  async function saveSelectedToDatabase(){
    if(!selectedCandidates.length){setAnalyzerMessage(tr("select_words_to_add"));return;}
    setBatchAdding(true);setAnalyzerMessage(tr("saving_selected"));
    const messages:string[]=[];
    try{
      const toLearn=selectedCandidates.filter(c=>c.status==="in_base"&&c.lexeme?.id);
      const toDatabase=selectedCandidates.filter(c=>c.status==="unknown");
      const learnedNow=new Set<string>();
      for(const c of toLearn){
        try{await addLexemeToLearningFromSupabase({preferred_user,lexemeId:String(c.lexeme.id)});learnedNow.add(String(c.lexeme.id));}
        catch(err:any){setAnalyzerCandidates(prev=>prev.map(x=>x.id===c.id?{...x,selected:false,error:errorText(err,lang)}:x));}
      }
      if(learnedNow.size){
        markLearned(learnedNow);
        messages.push(tr("added_selected_learning",{count:learnedNow.size}));
      }
      if(toDatabase.length){
        const words=toDatabase.map(c=>String(c.lemma||c.text||"").trim()).filter(Boolean);
        const result=await saveSelectedWordsToDatabase(words);
        const ids=new Set(toDatabase.map(c=>c.id));
        setAnalyzerCandidates(prev=>prev.map(c=>ids.has(c.id)?{...c,selected:false,added:true,error:""}:c));
        if(result?.job?.id){
          readSaveJobRef.current=String(result.job.id);readSaveTextRef.current=text.trim();
          readSaveWordsRef.current=new Set(words.map(w=>normalizeToken(w)).filter(Boolean));
          startJobTracking(String(result.job.id));
          recordChildJob(historyIdRef.current,{jobId:String(result.job.id),kind:"save_selected",words,mode:resultModeRef.current});
        }
        messages.push(tr("saved_selected_queued",{count:new Set(words).size}));
      }
      setAnalyzerMessage(messages.join(" "));
    }catch(err:any){setAnalyzerMessage([...messages,errorText(err,lang)].join(" "));}
    finally{setBatchAdding(false);}
  }

  // Marks lexemes as being in the user's learning on the current screen.
  function markLearned(ids:Set<string>){
    setAnalyzerCandidates(prev=>prev.map(c=>c.lexeme?.id&&ids.has(String(c.lexeme.id))?{...c,selected:false,added:true,status:"learned",lexeme:{...c.lexeme,learned:true},error:""}:c));
    setAnalysis(prev=>prev.map(item=>item.lexeme?.id&&ids.has(String(item.lexeme.id))?{...item,status:"learned",lexeme:{...item.lexeme,learned:true}}:item));
  }

  // After the save job: the saved words are now in the database (re-read
  // without writing). Those the user chose are added to their learning.
  async function addSavedWordsToLearning(candidates:AnalyzerCandidate[],savedWords:Set<string>){
    if(!savedWords.size||!candidates.length)return;
    const ids=new Set<string>();
    for(const c of candidates){
      const id=c.lexeme?.id;if(!id||c.status==="learned")continue;
      const keys=[c.lemma,c.text,c.lexeme?.lemma].map(v=>normalizeToken(String(v||""))).filter(Boolean);
      if(keys.some(k=>savedWords.has(k)))ids.add(String(id));
    }
    const added=new Set<string>();
    for(const id of ids){
      try{await addLexemeToLearningFromSupabase({preferred_user,lexemeId:id});added.add(id);}catch{}
    }
    if(added.size){markLearned(added);setAnalyzerMessage(tr("saved_words_added_learning",{count:added.size}));}
  }

  async function addSelectedAnalyzerItems(){
    if(resultModeRef.current==="read"){await saveSelectedToDatabase();return;}
    if(!selectedCandidates.length){setAnalyzerMessage(tr("select_words_to_add"));return;}
    setBatchAdding(true);setAnalyzerMessage(tr("adding_selected",{count:selectedCandidates.length}));
    let ok=0,dup=0,fail=0;const proc:Record<string,any>={};
    for(const c of selectedCandidates){
      const q=displayCandidateText(c).trim();if(!q){fail++;proc[c.id]={ok:false,message:"Empty"};continue;}
      try{
        if(c.kind==="expression"){
          const r=await addExpressionCandidateToSupabase({candidate:c.raw,preferred_user});
          if(!r?.ok){fail++;proc[c.id]={ok:false,message:r?.message||"Add failed"};continue;}
          ok+=r.alreadyExists?0:1;dup+=r.alreadyExists?1:0;
          proc[c.id]={ok:true,duplicate:r.alreadyExists,message:r.alreadyExists?tr("already_exists"):tr("added_to_database"),foundItem:r.item||null};continue;
        }
        const ir=await inspectWordViaAppsScript(q);
        if(ir?.found&&ir?.item){dup++;proc[c.id]={ok:true,duplicate:true,message:tr("already_exists"),foundItem:ir.item};continue;}
        if(!ir?.preview){fail++;proc[c.id]={ok:false,message:(ir as any)?.message||tr("preview_not_created")};continue;}
        const ar=await addPreviewWordViaAppsScript(ir.preview);
        if(!ar?.ok){fail++;proc[c.id]={ok:false,message:(ar as any)?.message||"Add failed"};continue;}
        const rr=await inspectWordViaAppsScript(ir.preview.word||q);ok++;
        proc[c.id]={ok:true,message:(ar as any)?.message||tr("added_to_database"),foundItem:rr?.item||null};
      }catch(err:any){fail++;proc[c.id]={ok:false,message:errorText(err,lang)};}
    }
    setAnalyzerCandidates(prev=>prev.map(c=>{const r=proc[c.id];if(!r)return c;if(!r.ok)return{...c,selected:false,error:r.message||"Add failed"};return{...c,selected:false,added:true,status:"in_base",lexeme:r.foundItem||c.lexeme,error:""};}));
    const{dictionary}=await analyzeTextLocal();
    setAnalyzerCandidates(prev=>prev.map(c=>{const local=getCandidateLocalStatus(c.raw,dictionary);return{...c,status:local.status,lexeme:local.lexeme||c.lexeme,selected:false,added:c.added||local.status==="in_base"||local.status==="learned"};}));
    setAnalyzerMessage(tr("done_counts",{ok,duplicate:dup,fail}));setBatchAdding(false);
  }

  async function inspectCandidate(c:AnalyzerCandidate){if(c.lexeme){setSelectedWord(c.lexeme);return;}await inspectUnknownWord(displayCandidateText(c));}

  // ─── theme-derived colours ────────────────────────────────────────────────
  const T = theme; // shorthand
  const F = fonts;
  const cardWord = previewWord ?? selectedWord;
  const cardLemma = previewWord
    ? previewWord.word || previewWord.lemma || wordQuery
    : selectedWord?.lemma || selectedWord?.word || "";
  const cardKey = previewWord ? `preview:${cardLemma}:${previewWord.variantIndex ?? 0}` : selectedWord?.id;
  const cardForms = cardWord ? getFormLabels(cardWord) : [];
  const previewNotes = previewWord?.notes_ua || previewWord?.notes;
  const cardDetailText = [s.exText, {
    color: T.textSecondary, fontSize: searchCardFonts.base, lineHeight: Math.ceil(searchCardFonts.base * 1.35),
  }];
  function closeWordCard() {
    stopSpeech();
    if (previewWord) setPreviewWord(null);
    else setSelectedWord(null);
  }

  return (
    <>
      <KeyboardAvoidingView style={{flex:1}} behavior={Platform.OS === "ios" ? "padding" : undefined}>
        <View style={{paddingTop:insets.top+8,paddingHorizontal:18,paddingBottom:10,gap:10}}>
          <View style={{flexDirection:"row",alignItems:"center",gap:8}}>
            <Text style={[s.title,{flex:1,marginBottom:0,color:T.textPrimary,fontSize:20}]}>{tr("reading_title")}</Text>
            <Pressable accessibilityRole="button" accessibilityLabel={`${PROBLEM_UI.button[lang]}: ${(problemCount ?? problemCards.length) + synProblems.length + srcProblems.length}`}
              onPress={()=>{setProblemMessage("");setShowProblems(true);void loadProblemCards();}}
              style={({pressed})=>[s.toolbarIcon,{opacity:pressed?0.6:1,transform:[{scale:pressed?0.94:1}]}]}>
              <GlassOverlay dark={themeName==="dark"} material="button" shape="card" radius={22}/>
              <Ionicons name="warning-outline" size={23} color={problemCards.length||synProblems.length||srcProblems.length?T.danger:T.textPrimary}/>
            </Pressable>
            <AnalysisHistory iconOnly dark={themeName==="dark"} lang={lang as any} theme={T} reasonText={(code:any)=>reviewReasonText(code,lang)} posText={(pos:any)=>posUi(pos,lang)} onOpenProgress={openJobFromHistory}/>
          </View>
          <View style={{flexDirection:"row",alignItems:"center",gap:8}}>
            {/* C-1207-03: the switch gives width to the Check button (smaller text and inner padding; the 44 pt touch height stays) */}
            <View accessibilityRole="radiogroup" style={{flex:1,flexDirection:"row",padding:2,borderRadius:16,overflow:"hidden",backgroundColor:T.cardAlt}}>
              <GlassOverlay dark={themeName==="dark"} material="button" shape="card" radius={16}/>
              {(["read","audit"] as TextAnalysisMode[]).map(mode=>(
                <Pressable key={mode} accessibilityRole="radio" accessibilityState={{checked:analysisMode===mode,disabled:wordLoading||pwaLoading||aiTextLoading||batchAdding}}
                  accessibilityLabel={tr(mode==="read"?"mode_read":"mode_audit")}
                  disabled={wordLoading||pwaLoading||aiTextLoading||batchAdding}
                  onPress={()=>setAnalysisMode(mode)}
                  style={({pressed})=>({flex:1,flexBasis:0,minWidth:0,height:44,justifyContent:"center",alignItems:"center",paddingHorizontal:3,paddingVertical:4,borderRadius:13,
                    borderWidth:1,borderColor:analysisMode===mode?T.accent:"transparent",
                    backgroundColor:analysisMode===mode?T.accentBg:"transparent",opacity:pressed?0.6:1})}>
                  <Text numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.65}
                    style={{width:"100%",textAlign:"center",flexShrink:1,fontSize:13,fontWeight:analysisMode===mode?"900":"600",color:analysisMode===mode?T.accent:T.textSecondary}}>
                    {tr(mode==="read"?"mode_read":"mode_audit").replace(/^[^\p{L}]+/u,"")}
                  </Text>
                </Pressable>
              ))}
            </View>
            <Pressable accessibilityRole="button" accessibilityLabel={tr("check")} accessibilityState={{busy:wordLoading||pwaLoading||aiTextLoading,disabled:wordLoading||!text.trim()||pwaLoading||aiTextLoading||batchAdding}}
              disabled={wordLoading||!text.trim()||pwaLoading||aiTextLoading||batchAdding}
              onPress={()=>{Keyboard.dismiss();void Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium).catch(()=>{});void checkWord();}}
              style={({pressed})=>({minHeight:48,minWidth:window.width<350?84:window.width<400?104:116,paddingHorizontal:16,borderRadius:16,backgroundColor:T.accent,justifyContent:"center",alignItems:"center",
                opacity:wordLoading||!text.trim()||pwaLoading||aiTextLoading||batchAdding?0.45:pressed?0.65:1,transform:[{scale:pressed?0.96:1}]})}>
              {wordLoading||pwaLoading||aiTextLoading?<ActivityIndicator color="#fff"/>:
                window.width<360||window.fontScale>1.2?<Ionicons name="checkmark" size={28} color="#fff"/>:<Text numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.8} style={{color:"#fff",fontSize:15,fontWeight:"800"}}>{tr("check")}</Text>}
            </Pressable>
            <Pressable accessibilityRole="button" accessibilityLabel={tr("clear")} disabled={!text||wordLoading||pwaLoading||aiTextLoading||batchAdding}
              onPress={clearText} style={({pressed})=>[s.toolbarIcon,{marginLeft:6,opacity:!text||wordLoading||pwaLoading||aiTextLoading||batchAdding?0.4:pressed?0.6:1,transform:[{scale:pressed?0.94:1}]}]}>
              <GlassOverlay dark={themeName==="dark"} material="button" shape="card" radius={22}/>
              <Ionicons name="trash-outline" size={21} color={T.textPrimary}/>
            </Pressable>
          </View>
        </View>
      <ScrollView style={{flex:1,backgroundColor:'transparent'}} contentContainerStyle={s.content}
        keyboardShouldPersistTaps="handled" keyboardDismissMode={Platform.OS==="ios"?"interactive":"on-drag"}>
        {/* Text analysis card */}
        <View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
          <View style={s.cardHeaderRow}>
            <Text style={{flex:1,color:T.textMuted,fontSize:12}}>{tr(analysisMode==="read"?"mode_read_hint":"mode_audit_hint")}</Text>
            {/* ДОБАВЛЕНО (05.08.2026): иконка прогресса фоновой обработки.
                ⏳ пока job-orchestrator/enrichment-цепочки работают,
                ✅ когда lexeme_processing_jobs.status='completed',
                ⚠️ если job попал в needs_manual_review. Тап — модалка с
                таблицей цепочек (пока processing) или итоговым сообщением. */}
            {jobId?(
              <Pressable style={[s.jobPill,{backgroundColor:T.cardAlt,borderColor:T.border}]} onPress={openJobModal}>
                <Text style={s.jobPillIcon}>
                  {jobPhase==="completed"||jobPhase==="completed_review"?"✅":jobPhase==="needs_review"?"⚠️":"⏳"}
                </Text>
                {jobPhase==="processing"?(
                  <Text style={[s.jobPillText,{color:T.textSecondary}]}>{jobQueue?`${QUEUE_UI.pill[lang]} · ${jobQueue.ahead}`:`${jobStage?.two_stage?`${STAGE_UI.short[lang]} ${jobStage.job_stage} · `:""}${jobPercent}%`}</Text>
                ):null}
              </Pressable>
            ):null}
          </View>
          <TextInput style={[s.textArea,{height:Math.max(120,Math.min(240,window.height*0.25)),backgroundColor:themeName === "dark" ? "rgba(15,23,42,0.34)" : "rgba(255,255,255,0.28)",borderColor:themeName === "dark" ? "rgba(255,255,255,0.16)" : "rgba(255,255,255,0.58)",color:T.textPrimary}]} value={text} onChangeText={(value)=>{setText(value);setWordMatches([]);setWordSearchMessage("");setPreviewWord(null);}} placeholder="Jeg har hatt det travelt i det siste..." placeholderTextColor={T.textMuted} multiline textAlignVertical="top"/>
          {wordSearchMessage?(<View style={[s.msgBox,{backgroundColor:T.accentBg}]}><Text style={[s.msgText,{color:T.textPrimary,fontSize:F.base}]}>{wordSearchMessage}</Text></View>):null}
          {wordMatches.length>0?(<View style={[s.msgBox,{backgroundColor:T.cardAlt}]}>
            <Text style={[s.formLabel,{color:T.textMuted,marginBottom:8}]}>{CHOOSE_POS_UI[lang]}</Text>
            {wordMatches.map((item:any,index:number)=>(
              <Pressable key={`${item.id||item.lemma}-${index}`} style={[s.clearBtn,{backgroundColor:(item.isPreviewVariant?previewWord?.variantIndex===item.variantIndex:selectedWord?.id===item.id)?T.accentBg:T.card,borderColor:T.border,borderWidth:1,marginTop:6},item.isHeadwordPreview?{opacity:0.6}:null]} onPress={()=>item.isPreviewVariant?setPreviewWord(item):setSelectedWord(item)}>
                <Text style={[s.clearBtnText,{color:T.textPrimary}]}>{matchRowText(item)} — {posUi(item.pos||item.category||item.type||"",lang)}{(pickTranslation(item,lang)||item.definitionShort)?` · ${pickTranslation(item,lang)||item.definitionShort}`:(!item.isPreviewVariant&&item.id?` · ${PROBLEM_UI.without_translation[lang]}`:"")}</Text>
              </Pressable>
            ))}
          </View>):null}
        </View>

        {loading||pwaLoading||aiTextLoading?<ActivityIndicator size="large" color={T.accent}/>:null}
        {error?<Text style={[s.error,{backgroundColor:T.dangerSoft,color:T.danger}]}>{error}</Text>:null}
        {analyzerMessage?<View style={[s.msgBox,{backgroundColor:T.accentBg,marginBottom:14}]}><Text style={[s.msgText,{color:T.textPrimary,fontSize:F.base}]}>{analyzerMessage}</Text></View>:null}

        {/* Stats */}
        {analysis.length>0?(<>
          <View style={s.statsGrid}>
            {[{l:tr("total"),v:stats.total},{l:tr("learned"),v:stats.learned},{l:tr("in_base"),v:stats.inBase},{l:tr("not_in_base"),v:stats.unknown},{l:"Coverage",v:`${stats.coverage}%`}].map(({l,v})=>(
              <View key={l} style={[s.statCard,{backgroundColor:T.card,borderColor:T.border}]}>
                <Text style={[s.statVal,{color:T.accent,fontSize:F.translation}]}>{v}</Text>
                <Text style={[s.statLabel,{color:T.textMuted,fontSize:F.meta}]}>{l}</Text>
              </View>
            ))}
          </View>
          <View style={[s.legendCard,{backgroundColor:T.card,borderColor:T.border}]}>
            <Text style={[s.legendText,{color:T.textSecondary,fontSize:F.base}]}>🟢 {tr("learned_legend")}</Text>
            <Text style={[s.legendText,{color:T.textSecondary,fontSize:F.base}]}>🟡 {tr("in_database")}</Text>
            <Text style={[s.legendText,{color:T.textSecondary,fontSize:F.base}]}>🔴 {tr("not_in_database_candidate")}</Text>
            <Text style={[s.legendText,{color:T.textSecondary,fontSize:F.base}]}>⚪ {tr("function_word_legend")}</Text>
            <Text style={[s.legendText,{color:T.textSecondary,fontSize:F.base}]}>🟣 {tr("homonym_legend")}</Text>
          </View>
        </>):null}

        {/* Candidates */}
        {analyzerCandidates.length>0?(<View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
          <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{activeSource==="ai"?tr("ai_candidates"):tr("pwa_candidates")}</Text>
          <Text style={[s.methodText,{color:T.textSecondary,fontSize:F.base}]}>{tr("candidates_summary",{inBase:inBaseCandidatesCount,unknown:unknownCandidatesCount,selected:selectedCandidates.length})}</Text>
          <View style={s.actionsRow}>
            <Pressable style={[s.smallCtrl,{backgroundColor:T.cardAlt}]} onPress={selectAllUnknownCandidates}><Text style={[s.smallCtrlText,{color:T.textPrimary}]}>{tr("select_new")}</Text></Pressable>
            <Pressable style={[s.smallCtrl,{backgroundColor:T.cardAlt}]} onPress={unselectAllCandidates}><Text style={[s.smallCtrlText,{color:T.textPrimary}]}>{tr("clear_all")}</Text></Pressable>
          </View>
          {analyzerCandidates.map(candidate=>{
            const vs=candidate.lexeme||candidate.raw;
            return(<View key={candidate.id} style={[s.candidateCard,candidate.status==="learned"&&s.cLearned,candidate.status==="in_base"&&s.cInBase,candidate.status==="unknown"&&s.cUnknown]}>
              <Pressable style={s.candidateHeader} onPress={()=>toggleCandidate(candidate.id)}>
                <Text style={s.checkbox}>{candidate.added?"✅":!isSelectable(candidate)?"🟡":candidate.selected?"☑️":"⬜️"}</Text>
                <View style={{flex:1}}>
                  <View style={s.candidateTitleRow}>
                    <Text style={[s.candidateTitle,{color:T.textPrimary,fontSize:F.base+2}]}>{displayCandidateText(candidate)}</Text>
                    <VerificationMiniDot item={vs}/>
                    {candidate.lexeme?.id?<LevelBadge entityId={candidate.lexeme.id} lang={lang} compact/>:null}
                  </View>
                  <Text style={[s.candidateMeta,{color:T.textMuted,fontSize:F.meta}]}>
                    {candidate.status==="learned"?tr("already_in_learning"):candidate.status==="in_base"?tr("in_database_short"):tr("not_in_database_short")}
                    {" · "}{candidate.kind==="expression"?tr("expression"):candidate.type||"word"}
                    {candidate.expression_subtype?` · ${candidate.expression_subtype}`:""}
                  </Text>
                </View>
              </Pressable>
              {hasVerificationData(vs)?(<View style={s.verRow}><VerificationBadge tier={vs.verification_tier||vs.tier} sourceVerified={vs.source_verified||vs.sourceVerified} evidence={vs.verification_evidence||vs.evidence} lemma={vs.lemma||vs.word||displayCandidateText(candidate)} size="sm" lang={lang} entityId={candidate.lexeme?.id??null}/></View>):null}
              {pickCandidateMeaning(candidate,lang)?<Text style={[s.candidateMeaning,{color:T.accent,fontSize:F.base}]}>{pickCandidateMeaning(candidate,lang)}</Text>:null}
              {candidate.example?<HighlightedExample textStyle={[s.candidateExample,{color:T.textSecondary,fontSize:F.base-1}]} text={candidate.example} phrase={candidate.lemma||""}/>:null}
              {candidate.error?<Text style={[s.candidateError,{color:T.danger}]}>❌ {candidate.error}</Text>:null}
              <Pressable style={[s.previewBtn,{backgroundColor:T.card}]} onPress={()=>inspectCandidate(candidate)}>
                <Text style={[s.previewBtnText,{color:T.accent}]}>{candidate.status==="unknown"?"🔎 Preview":tr("open_card")}</Text>
              </Pressable>
            </View>);
          })}
          <Pressable style={[s.addBtn,{backgroundColor:T.accentBg},(batchAdding||selectedCandidates.length===0)&&s.disabled]} disabled={batchAdding||selectedCandidates.length===0} onPress={addSelectedAnalyzerItems}>
            <Text style={[s.addBtnText,{color:T.accent,fontSize:F.base}]}>{resultModeRef.current==="read"
              ?(batchAdding?tr("saving_selected"):tr("save_selected_count",{count:selectedCandidates.length}))
              :(batchAdding?tr("adding_short"):tr("add_selected_count",{count:selectedCandidates.length}))}</Text>
          </Pressable>
        </View>):null}

        {/* Known */}
        {analyzerResult?(<View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
          <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{tr("already_in_base_by_analyzer")}</Text>
          {(analyzerResult.known||[]).length===0?<Text style={[s.emptyText,{color:T.textMuted}]}>{tr("nothing_found")}</Text>:
            (analyzerResult.known||[]).slice(0,80).map((item:any,i:number)=>(
              <View key={`k-${i}`} style={[s.knownItem,{borderBottomColor:T.border}]}>
                <Text style={[s.knownTitle,{color:T.accent,fontSize:F.base}]}>{formatVariantLemma(item.lemma||item.text||'')}</Text>
                {item.found?.ua||item.found?.en?<Text style={[s.knownTrans,{color:T.textSecondary,fontSize:F.base-1}]}>{pickTranslation(item.found,lang)}</Text>:null}
              </View>
            ))}
        </View>):null}

        {/* Methodology + sentences + word map */}
        {analysis.length>0?(<>
          <View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
            <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{tr("text_methodology")}</Text>
            <Text style={[s.methodText,{color:T.textSecondary,fontSize:F.base}]}>{tr("unique_words_not_in_base",{count:uniqueUnknownWords.length})}</Text>
            <Text style={[s.methodText,{color:T.textSecondary,fontSize:F.base}]}>{tr("words_in_base_not_learned",{count:uniqueInBaseWords.length})}</Text>
            <Text style={[s.methodText,{color:T.textSecondary,fontSize:F.base}]}>{tr("database_coverage",{coverage:stats.coverage})}</Text>
          </View>
          <View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
            <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{tr("sentences")}</Text>
            {sentences.map((sentence,i)=>(<Pressable key={`${sentence}-${i}`} style={[s.sentenceCard,{backgroundColor:T.cardAlt}]} onPress={()=>openSentence(sentence)}><Text style={[s.sentenceText,{color:T.textSecondary,fontSize:F.base}]}>{sentence}</Text></Pressable>))}
          </View>
          <View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
            <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{tr("word_map")}</Text>
            <View style={s.wordWrap}>
              {analysis.map((item,i)=>(<TouchableOpacity key={`${item.text}-${i}`} activeOpacity={0.7} onPress={()=>{if(item.lexeme){setSelectedWord(item.lexeme);return;}if(item.status==="function")return;inspectUnknownWord(item.normalized);}}
                style={[s.chip,item.status==="learned"&&s.chipLearned,item.status==="in_base"&&s.chipInBase,item.status==="unknown"&&s.chipUnknown,item.status==="function"&&s.chipFunction]}>
                <Text style={[s.chipText,item.status==="learned"&&s.txLearned,item.status==="in_base"&&s.txInBase,item.status==="unknown"&&s.txUnknown,item.status==="function"&&s.txFunction,{fontSize:F.base-1}]}>{item.text}</Text>
                {item.lexeme?<VerificationMiniDot item={item.lexeme}/>:null}
              </TouchableOpacity>))}
            </View>
          </View>
          {homonyms.length>0?(<View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
            <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{tr("homonyms_section")}</Text>
            <View style={s.wordWrap}>
              {homonyms.map((w:any)=>(<TouchableOpacity key={`hom-${w.id}`} activeOpacity={0.7} onPress={()=>setSelectedWord(w)} style={[s.chip,s.chipHomonym]}>
                <Text style={[s.chipText,s.txHomonym,{fontSize:F.base-1}]}>{formatVariantLemma(w.lemma||w.word||'')} — {posUi(w.pos||w.category||"",lang)}{pickTranslation(w,lang)?` · ${pickTranslation(w,lang)}`:""}</Text>
              </TouchableOpacity>))}
            </View>
          </View>):null}
          <View style={s.card}>
          <GlassOverlay dark={themeName === "dark"} material="card" shape="card" radius={22} />
            <Text style={[s.sectionTitle,{color:T.textPrimary,fontSize:F.base+4}]}>{tr("not_in_base_section")}</Text>
            {uniqueUnknownWords.length===0?<Text style={[s.emptyText,{color:T.textMuted}]}>{tr("no_new_words_found")}</Text>:
              uniqueUnknownWords.slice(0,80).map((item,i)=>(<Pressable key={`${item}-${i}`} onPress={()=>inspectUnknownWord(item)}><Text style={[s.unknownItem,{color:T.danger,borderBottomColor:T.border,fontSize:F.base}]}>{item}</Text></Pressable>))}
          </View>
        </>):null}
      </ScrollView>
      </KeyboardAvoidingView>

      {/* ── Modal helper */}
      {[
        {visible:!!cardWord,onClose:closeWordCard,compact:true,footer:(
          <ReadingWordActions
            dark={themeName==="dark"} color={T.textPrimary} accent={T.accent} lang={lang}
            learned={!previewWord && !!selectedWord?.learned}
            busy={previewWord ? addingGlobalWord : addingWord}
            addLabel={tr(previewWord ? "to_database_short" : "to_learning_short")}
            speakLabel={tr("pronounce")} stopLabel={tr("stop_audio")} closeLabel={tr("close")}
            onSpeak={()=>speakNorwegian(cardWord?.lemma || cardLemma)}
            onStop={stopSpeech} onAdd={previewWord ? addWordToGlobalBase : addCurrentWordToLearning}
            onClose={closeWordCard} />
        ),content:(
          <>
            <CompoundWordText value={formatDisplayLemma(cardLemma,cardWord)} word={cardWord} style={[s.modalWord,{fontSize:searchCardFonts.word,lineHeight:Math.ceil(searchCardFonts.word*1.15)}]} mainColor={cardWord?.isCompound||cardWord?.is_compound||isIrregularMorphology(cardWord)?T.danger:T.textPrimary} componentColor={T.textPrimary} separatorColor={T.danger} plainColor={T.textPrimary} />
            <Text style={[s.modalTrans,{color:T.accent,fontSize:searchCardFonts.translation,lineHeight:Math.ceil(searchCardFonts.translation*1.25)}]}>{bothTranslations(cardWord,lang)}</Text>
            {cardWord?.translation_unconfirmed===true?<Text style={[s.exText,{color:T.danger,fontSize:searchCardFonts.meta}]}>{unconfirmedNote(lang)}</Text>:null}
            <View style={s.modalMetaRow}>
              <View style={{flexDirection:"row",alignItems:"center",gap:6,flexShrink:1,flexWrap:"wrap",minWidth:0}}>
                <Text style={[s.modalCat,{color:T.textMuted,fontSize:searchCardFonts.meta}]}>{categoryLabel(cardWord?.category||cardWord?.type||"",cardWord,lang)}{previewWord?.gender ? ` · ${previewWord.gender}` : ""}</Text>
                {!previewWord && cardWord?.id?<LevelBadge entityId={cardWord.id} lang={lang}/>:null}
              </View>

              {!previewWord && selectedWord ? (
                <View style={s.modalToolsRow}>
                  <SynonymsBadge
                    synonyms={selectedWord?.synonyms}
                    lemma={selectedWord?.lemma||selectedWord?.word}
                    size="sm"
                    lang={lang}
                    lexemeId={selectedWord?.id}
                    onSelectSynonym={(id:string)=>{void openRelatedLexeme(id);}}
                  />

                  {selectedWord?.id &&
                    selectedWord.lexeme360_available === true &&
                    Number(selectedWord.lexeme360_display_relation_count ?? 0) > 0 ? (
                    <Lexeme360
                      lexemeId={selectedWord.id}
                      lemma={selectedWord.lemma||selectedWord.word}
                      pos={selectedWord.pos||selectedWord.category||selectedWord.type}
                      lang={lang}
                      onSelectWord={(id:string)=>{void openRelatedLexeme(id);}}
                    />
                  ) : null}

                  {selectedWord?.verification_tier||selectedWord?.verification_evidence ? (
                    <VerificationBadge
                      tier={selectedWord.verification_tier}
                      sourceVerified={selectedWord.source_verified}
                      evidence={selectedWord.verification_evidence}
                      lemma={selectedWord.lemma||selectedWord.word}
                      size="sm"
                      lang={lang}
                      entityId={selectedWord.id}
                    />
                  ) : null}
                </View>
              ) : null}
            </View>
            {previewWord?.previewSource ? (
              <Text style={[s.exText,{color:T.textMuted,fontSize:searchCardFonts.meta}]}>
                {previewSourceLabel(previewWord,lang)}
              </Text>
            ) : null}
            {cardWord?.example ? (
              <View style={s.searchDetailBox}>
                <GlassOverlay dark={themeName==="dark"} material="card" shape="card" radius={14} />
                <HighlightedExample textStyle={cardDetailText} text={cardWord.example}
                  evidence={cardWord.example_evidence} phrase={cardWord.lemma||cardWord.word||""} compact={false} />
                {cardWord.example_translation_uk ? (
                  <HighlightedExample textStyle={cardDetailText} text={cardWord.example_translation_uk}
                    evidence={cardWord.example_evidence} language="uk" phrase={cardWord.ua||cardWord.translation_ua||""} compact={false} />
                ) : null}
              </View>
            ) : null}
            {cardForms.length>0?(
              <TrainingFormsList
                forms={cardForms}
                word={cardWord}
                title={tr("forms")}
                alternativeLabel={lang==="ua"?"Альтернативні":lang==="no"?"Alternative former":"Alternatives"}
                isDark={themeName==="dark"}
                textColor={isIrregularMorphology(cardWord)&&!(cardWord?.isCompound||cardWord?.is_compound) ? T.danger : T.textPrimary}
                mutedColor={T.textMuted}
                fonts={searchCardFonts} density="dense"
              />
            ):null}

            {previewNotes ? (
              <View style={s.searchDetailBox}>
                <GlassOverlay dark={themeName==="dark"} material="card" shape="card" radius={14} />
                <Text style={cardDetailText}>
                  {previewNotes}
                </Text>
              </View>
            ) : null}
          </>
        )},
        {visible:!!selectedSentence,onClose:()=>{stopSpeech();setSelectedSentence(null);setSentenceAI(null);setSentenceUsage(null);setSentenceError("");},content:(
          <>
            <Text style={[s.modalLabel,{color:T.textMuted,fontSize:F.meta}]}>{tr("sentence")}</Text>
            <Text style={[s.sentenceModalText,{color:T.textPrimary,fontSize:F.prompt}]}>{selectedSentence}</Text>
            <Pressable style={[s.aiBtn,sentenceLoading&&s.disabled]} disabled={sentenceLoading} onPress={loadSentenceAI}><Text style={s.aiBtnText}>{sentenceLoading?tr("ai_analyzing"):tr("translate_explain")}</Text></Pressable>
            {sentenceError?<Text style={[s.error,{backgroundColor:T.dangerSoft,color:T.danger}]}>{sentenceError}</Text>:null}
            {sentenceAI?(<>
              {[{label:tr("translation"),text:sentenceAI.translation||"-"},{label:tr("literal_meaning"),text:sentenceAI.literalMeaning}].filter(x=>x.text).map(x=>(<View key={x.label} style={[s.placeholderBox,{backgroundColor:T.cardAlt}]}><Text style={[s.placeholderTitle,{color:T.textPrimary}]}>{x.label}</Text><Text style={[s.placeholderText,{color:T.textSecondary}]}>{x.text}</Text></View>))}
              {[{label:tr("grammar"),items:sentenceAI.grammarNotes||[]},{label:tr("expressions"),items:sentenceAI.expressions||[]}].map(({label,items})=>(<View key={label} style={[s.placeholderBox,{backgroundColor:T.cardAlt}]}><Text style={[s.placeholderTitle,{color:T.textPrimary}]}>{label}</Text>{items.length>0?items.map((item,i)=>(<Text key={i} style={[s.bulletText,{color:T.textSecondary}]}>• {item}</Text>)):<Text style={[s.placeholderText,{color:T.textMuted}]}>-</Text>}</View>))}
              {sentenceUsage?<Text style={[s.usageText,{color:T.textMuted}]}>AI: {sentenceUsage.used}/{sentenceUsage.limit}</Text>:null}
            </>):(<View style={[s.placeholderBox,{backgroundColor:T.cardAlt}]}><Text style={[s.placeholderTitle,{color:T.textPrimary}]}>{tr("ai_explanation")}</Text><Text style={[s.placeholderText,{color:T.textMuted}]}>{tr("ai_explanation_hint")}</Text></View>)}
            <Pressable style={[s.speakBtn,{backgroundColor:T.accentBg}]} onPress={()=>speakNorwegian(selectedSentence||"")}><Text style={[s.speakBtnText,{color:T.accent}]}>🔊 {tr("pronounce_sentence")}</Text></Pressable>
            <Pressable style={[s.stopBtn,{backgroundColor:T.cardAlt}]} onPress={stopSpeech}><Text style={[s.stopBtnText,{color:T.textSecondary}]}>⏹ {tr("stop_audio")}</Text></Pressable>
            <Pressable style={[s.closeBtn,{backgroundColor:T.accent}]} onPress={()=>{stopSpeech();setSelectedSentence(null);setSentenceAI(null);setSentenceUsage(null);setSentenceError("");}}><Text style={s.closeBtnText}>{tr("close")}</Text></Pressable>
          </>
        )},
        {visible:showProblems,onClose:()=>setShowProblems(false),content:(
          <>
            <Text style={[s.modalLabel,{color:T.textMuted,fontSize:F.meta}]}>⚠️ {PROBLEM_UI.title[lang]}</Text>
            <Text style={[s.modalCat,{color:T.textMuted,fontSize:F.meta}]}>{PROBLEM_UI.hidden_note[lang]}</Text>
            {problemFinalCount>0||showFinalProblems?(
              <Pressable accessibilityRole="checkbox" accessibilityState={{checked:showFinalProblems}} disabled={problemPageBusy}
                onPress={()=>{const next=!showFinalProblemsRef.current;showFinalProblemsRef.current=next;setShowFinalProblems(next);setProblemSelected(new Set());loadProblemCards(next);}}
                style={[s.clearBtn,{backgroundColor:T.cardAlt,borderColor:T.border,borderWidth:1,marginTop:6}]}>
                <Text style={[s.clearBtnText,{color:T.textPrimary}]}>{finalToggleLabel(problemFinalCount,showFinalProblems,lang as any)}</Text>
                <Text style={[s.exText,{color:T.textSecondary}]}>{FINAL_TOGGLE_HINT[lang as 'ua'|'en'|'no']}</Text>
              </Pressable>):null}
            {problemCards.length===0&&synProblems.length===0&&srcProblems.length===0?<Text style={[s.exText,{color:T.textSecondary}]}>{PROBLEM_UI.none[lang]}</Text>:null}
            {problemCards.filter((c:any)=>!c.legacy).map((c:any)=>{const id=String(c.lexeme_id);const on=problemSelected.has(id);return(
              <Pressable key={id} style={[s.clearBtn,{backgroundColor:on?T.accentBg:T.card,borderColor:T.border,borderWidth:1,marginTop:6}]}
                onPress={()=>setProblemSelected(prev=>{const n=new Set(prev);if(n.has(id))n.delete(id);else n.add(id);return n;})}>
                <Text style={[s.clearBtnText,{color:T.textPrimary}]}>{on?"☑ ":"☐ "}{c.lemma||c.display_form}{c.homograph_key?` ${c.homograph_key}`:""} ({posUi(c.pos||"",lang)}) — {[c.missing_translation?PROBLEM_UI.no_translation[lang]:"",c.missing_example?PROBLEM_UI.no_example[lang]:"",c.no_translated_example?PROBLEM_UI.no_translated_example[lang]:"",c.untranslated_sentences?PROBLEM_UI.untranslated_sentences[lang]:"",c.deferred_by_policy?PROBLEM_UI.deferred[lang]:"",c.synonym_status==="error"?PROBLEM_UI.synonym_error[lang]:c.synonym_status==="waiting"?PROBLEM_UI.synonym_waiting[lang]:c.synonym_status==="deferred"?PROBLEM_UI.synonym_deferred[lang]:""].filter(Boolean).join(", ")}</Text>
                {c.review_reason?<Text style={[s.exText,{color:T.textSecondary}]}>{reviewReasonText(c.review_reason,lang)}</Text>:null}
              </Pressable>);})}
            {problemCards.some((c:any)=>c.legacy)?(<View style={[s.msgBox,{backgroundColor:T.cardAlt,marginTop:10}]}>
              <Text style={[s.formLabel,{color:T.textMuted,marginBottom:4}]}>{PROBLEM_UI.legacy[lang]}</Text>
              <Text style={[s.exText,{color:T.textSecondary}]}>{problemCards.filter((c:any)=>c.legacy).map((c:any)=>c.lemma).join(", ")}</Text>
            </View>):null}
            {sentenceCards.length>0?(<View style={[s.msgBox,{backgroundColor:T.cardAlt,marginTop:10}]}>
              <Pressable accessibilityRole="button" onPress={()=>setShowSentenceCards(v=>!v)}>
                <Text style={[s.formLabel,{color:T.textMuted,marginBottom:4}]}>{showSentenceCards?"▾ ":"▸ "}{PROBLEM_UI.sentences_title[lang]} ({sentenceCount ?? sentenceCards.length})</Text>
              </Pressable>
              {showSentenceCards?(<>
                <Text style={[s.exText,{color:T.textSecondary,marginBottom:4}]}>{PROBLEM_UI.sentences_note[lang]}</Text>
                <Text style={[s.exText,{color:T.textSecondary}]}>{sentenceCards.map((c:any)=>`${c.lemma||c.display_form}${c.homograph_key?` ${c.homograph_key}`:""}`).join(", ")}{sentenceCount!==null&&sentenceCount>sentenceCards.length?" …":""}</Text>
              </>):null}
            </View>):null}
            {problemCount!==null&&problemOffset.current<problemCount?(
              <Pressable disabled={problemPageBusy} onPress={loadMoreProblemCards}
                style={[s.smallCtrl,{backgroundColor:T.cardAlt,marginTop:10}]}>
                <Text style={{color:T.textPrimary}}>{problemPageBusy?'…':lang==='ua'?'Показати ще':lang==='no'?'Vis flere':'Show more'} ({problemCards.length} / {problemCount})</Text>
              </Pressable>):null}
            {synProblems.length>0?(<View style={{marginTop:12}}>
              <Text style={[s.modalLabel,{color:T.textMuted,fontSize:F.meta}]}>🔁 {PROBLEM_UI.syn_title[lang]} ({synProblems.length})</Text>
              {synProblems.map((p)=>{const key=`${p.target_kind}:${p.target_text}`;const on=synSelected.has(key);const roots=(p.root_lemmas||[]).filter(Boolean);return(
                <Pressable key={key} style={[s.clearBtn,{backgroundColor:on?T.accentBg:T.card,borderColor:T.border,borderWidth:1,marginTop:6}]}
                  onPress={()=>setSynSelected(prev=>{const n=new Set(prev);if(n.has(key))n.delete(key);else n.add(key);return n;})}>
                  <Text style={[s.clearBtnText,{color:T.textPrimary}]}>{on?"☑ ":"☐ "}{p.target_text}{p.target_kind==="expression"?` (${posUi("expression",lang)})`:""} — {p.reason==="not_dispatchable"?PROBLEM_UI.syn_not_dispatchable[lang]:PROBLEM_UI.syn_no_card[lang]}{roots.length?` · ${PROBLEM_UI.syn_from[lang]} ${roots.join(", ")}`:""}</Text>
                </Pressable>);})}
              <View style={s.actionsRow}>
                <Pressable style={[s.smallCtrl,{backgroundColor:T.cardAlt,marginBottom:0}]} onPress={()=>setSynSelected(new Set(synProblems.map((p)=>`${p.target_kind}:${p.target_text}`)))}>
                  <Text style={{color:T.textPrimary}}>{PROBLEM_UI.select_all[lang]}</Text>
                </Pressable>
                <Pressable style={[s.btn,{backgroundColor:T.accent,flex:1},(problemBusy||synSelected.size===0)&&s.disabled]} disabled={problemBusy||synSelected.size===0} onPress={rerunSynonymProblems}>
                  <Text style={s.btnText}>{PROBLEM_UI.syn_rerun[lang]} ({synSelected.size})</Text>
                </Pressable>
              </View>
            </View>):null}
            {srcProblems.length>0?(<View style={{marginTop:12}}>
              <Text style={[s.modalLabel,{color:T.textMuted,fontSize:F.meta}]}>📡 {PROBLEM_UI.src_title[lang]} ({srcProblems.length})</Text>
              {srcProblems.map((p)=>{const key=`${p.unit_kind}:${p.unit_text}:${p.pos??""}`;const on=srcSelected.has(key);const src=(p.sources||[]).filter(Boolean);return(
                <Pressable key={key} style={[s.clearBtn,{backgroundColor:on?T.accentBg:T.card,borderColor:T.border,borderWidth:1,marginTop:6}]}
                  onPress={()=>setSrcSelected(prev=>{const n=new Set(prev);if(n.has(key))n.delete(key);else n.add(key);return n;})}>
                  <Text style={[s.clearBtnText,{color:T.textPrimary}]}>{on?"☑ ":"☐ "}{p.unit_text}{p.unit_kind==="expression"?` (${posUi("expression",lang)})`:p.pos?` (${posUi(p.pos,lang)})`:""}{src.length?` — ${src.join(", ")}`:""}{p.lexeme_id?` · ${PROBLEM_UI.src_card_kept[lang]}`:""}</Text>
                </Pressable>);})}
              <View style={s.actionsRow}>
                <Pressable style={[s.smallCtrl,{backgroundColor:T.cardAlt,marginBottom:0}]} onPress={()=>setSrcSelected(new Set(srcProblems.map((p)=>`${p.unit_kind}:${p.unit_text}:${p.pos??""}`)))}>
                  <Text style={{color:T.textPrimary}}>{PROBLEM_UI.select_all[lang]}</Text>
                </Pressable>
                <Pressable style={[s.btn,{backgroundColor:T.accent,flex:1},(problemBusy||srcSelected.size===0)&&s.disabled]} disabled={problemBusy||srcSelected.size===0} onPress={rerunSourceIncomplete}>
                  <Text style={s.btnText}>{PROBLEM_UI.src_rerun[lang]} ({srcSelected.size})</Text>
                </Pressable>
              </View>
            </View>):null}
            {problemMessage?<Text style={[s.modalCat,{color:T.textPrimary,fontSize:F.meta}]}>{problemMessage}</Text>:null}
            {problemCards.some((c:any)=>!c.legacy)?(<View style={s.actionsRow}>
              <Pressable style={[s.smallCtrl,{backgroundColor:T.cardAlt,marginBottom:0}]} onPress={()=>setProblemSelected(new Set(problemCards.filter((c:any)=>!c.legacy).map((c:any)=>String(c.lexeme_id))))}>
                <Text style={{color:T.textPrimary}}>{PROBLEM_UI.select_all[lang]}</Text>
              </Pressable>
              <Pressable style={[s.btn,{backgroundColor:T.accent,flex:1},(problemBusy||problemSelected.size===0)&&s.disabled]} disabled={problemBusy||problemSelected.size===0} onPress={rerunProblemCards}>
                <Text style={s.btnText}>{PROBLEM_UI.rerun[lang]} ({problemSelected.size})</Text>
              </Pressable>
            </View>):null}
            <Pressable style={[s.closeBtn,{backgroundColor:T.accent}]} onPress={()=>setShowProblems(false)}><Text style={s.closeBtnText}>{tr("close")}</Text></Pressable>
          </>
        )},
      ].map(({visible,onClose,content,compact,footer},i)=>(
        <Modal key={i} visible={visible} transparent animationType="fade" onRequestClose={onClose}>
          <View style={[s.modalOverlay,compact&&{paddingHorizontal:16,paddingTop:insets.top+8,paddingBottom:insets.bottom+8}]}>
            <View style={[s.modalCard,compact&&{height:Math.min(780,window.height-insets.top-insets.bottom-32),maxHeight:undefined}]}>
            <GlassOverlay dark={themeName === "dark"} material="overlay" shape="sheet" radius={28} />
              <ScrollView key={compact ? cardKey : undefined} style={[s.modalScroll,compact&&{flex:1,minHeight:0}]}
                onLayout={compact?event=>setSearchCardViewport(event.nativeEvent.layout.height):undefined}
                onContentSizeChange={compact?(_width,height)=>setSearchCardContent(height):undefined}
                contentContainerStyle={[s.modalScrollContent,compact&&{padding:16,paddingBottom:8}]}
                showsVerticalScrollIndicator={!!compact}>
                {content}
              </ScrollView>
              {footer}
            </View>
          </View>
        </Modal>
      ))}

      {/* ДОБАВЛЕНО (05.08.2026): модалка прогресса фоновой обработки —
          таблица цепочек пока processing, итоговое сообщение когда
          completed/needs_review (chain rows после завершения не
          показательны, см. комментарий у getJobChainProgress в api.ts). */}
      <Modal visible={showJobModal} transparent animationType="fade" onRequestClose={closeJobModal}>
        <View style={s.modalOverlay}>
          <View style={s.modalCard}>
            <GlassOverlay dark={themeName === "dark"} material="overlay" shape="sheet" radius={28} />
            <ScrollView style={s.modalScroll} contentContainerStyle={s.modalScrollContent} showsVerticalScrollIndicator={false}>
              <Text style={[s.modalLabel,{color:T.textMuted,fontSize:F.meta}]}>{tr("job_progress_title")}</Text>

              {jobPhase==="completed"?(
                <View style={[s.jobStatusBox,{backgroundColor:T.accentBg}]}>
                  <Text style={s.jobStatusIcon}>✅</Text>
                  <Text style={[s.jobStatusText,{color:T.textPrimary}]}>{tr("job_completed")}</Text>
                </View>
              ):jobPhase==="completed_review"?(
                <View style={[s.jobStatusBox,{backgroundColor:T.accentBg}]}>
                  <Text style={s.jobStatusIcon}>✅</Text>
                  <Text style={[s.jobStatusText,{color:T.textPrimary}]}>{visibleJobReviewItems.length>0
                    ?`${tr("job_completed")} ${REVIEW_TITLE_UI[lang](visibleJobReviewItems.length)}`
                    :jobFinalCount>0?tr("job_completed"):tr("job_completed_review")}</Text>
                </View>
              ):jobPhase==="needs_review"?(
                <View style={[s.jobStatusBox,{backgroundColor:T.dangerSoft}]}>
                  <Text style={s.jobStatusIcon}>⚠️</Text>
                  <Text style={[s.jobStatusText,{color:T.danger}]}>{tr("job_needs_review")}</Text>
                </View>
              ):(
                <>
                  <View style={[s.jobStatusBox,{backgroundColor:T.accentBg}]}>
                    <Text style={s.jobStatusIcon}>{jobQueue?"⏸":"⏳"}</Text>
                    <Text style={[s.jobStatusText,{color:T.textPrimary}]}>{jobQueue?QUEUE_UI.text[lang](jobQueue.ahead):`${tr("job_processing")} ${jobPercent}%`}</Text>
                  </View>
                  {jobStage?.two_stage?(
                    <View style={[s.msgBox,{backgroundColor:T.cardAlt}]}>
                      {[1,2].map(n=>{
                        const st=n===1?jobStage.stage1:jobStage.stage2;
                        const items=st?.items??{};
                        // C-1123-22 (agreed 24.11): title on one line (was the 90 px form-label width), the current step on
                        // its own line, synonyms as words / expressions when the server gives them
                        const cap=(x:string)=>x?x.charAt(0).toLocaleUpperCase()+x.slice(1):x;
                        const part=(k:string,label:string)=>Number(items?.[k]?.total??0)>0?`${label} ${items[k].checked}/${items[k].total}`:"";
                        const kinds=n===1?["words","expressions","proverbs","homonyms"]:["family","proverbs"];
                        const countLines:string[]=[kinds.map(k=>part(k,cap((STAGE_UI as any)[k][lang]))).filter(Boolean).join(" · ")];
                        if(n===2){
                          const split=[part("synonym_words",STAGE_UI.words[lang]),part("synonym_expressions",STAGE_UI.expressions[lang])].filter(Boolean);
                          countLines.push(split.length?`${cap(STAGE_UI.synonyms[lang])}: ${split.join(" · ")}`:part("synonyms",cap(STAGE_UI.synonyms[lang])));
                        }
                        const current=jobStage.job_stage===n&&st?.state==="running";
                        const stepName=(STAGE_UI as any)[`step_${jobStage.step}`]?.[lang]??jobStage.step;
                        const stepLine=current&&jobStage.step?`${cap(String(stepName??""))}${jobStage.step==="chains"?` ${Math.min(Number(jobStage.chain_index??0)+1,Number(jobStage.chain_total??12))}/${jobStage.chain_total??12}${jobStage.chain_label?` — ${jobStage.chain_label}`:""}`:""}`:"";
                        return (
                          <View key={`stage-${n}`} style={{marginBottom:8}}>
                            <Text style={[s.stageTitle,{color:T.textPrimary}]}>
                              {st?.state==="done"?"✓ ":current?"▶ ":"　"}{STAGE_UI.title[lang](n)} · {st?.state==="done"?STAGE_UI.done[lang]
                                :current?`${st?.percent??0}%`:STAGE_UI.waiting[lang]}
                            </Text>
                            {stepLine?<Text style={[s.stageLine,{color:T.textPrimary}]}>{stepLine}</Text>:null}
                            {countLines.filter(Boolean).map((line,i)=>(
                              <Text key={`stage-${n}-line-${i}`} style={[s.stageLine,{color:T.textSecondary}]}>{line}</Text>))}
                          </View>
                        );
                      })}
                    </View>
                  ):null}
                  {jobChainRows.map(row=>(
                    <View key={row.chain_key} style={[s.chainRow,{borderBottomColor:T.border},row.is_current&&{backgroundColor:T.cardAlt}]}>
                      <View style={{flex:1}}>
                        {/* C-1123-22: the server label may have several lines - the first is the title */}
                        <Text style={[s.chainLabel,{color:T.textPrimary}]}>
                          {row.is_current?"▶ ":row.is_complete?"✓ ":"　"}{String(row.display_label??"").split("\n")[0]}
                        </Text>
                        {String(row.display_label??"").split("\n").slice(1).map((line,i)=>(
                          <Text key={`${row.chain_key}-l${i}`} style={[s.stageLine,{color:T.textSecondary,paddingLeft:18}]}>{line}</Text>))}
                      </View>
                      <Text style={[s.chainCount,{color:row.is_complete?T.accent:T.textMuted}]}>
                        {row.done_count}/{row.total_count}
                      </Text>
                    </View>
                  ))}
                </>
              )}

              {(jobPhase==="completed"||jobPhase==="completed_review")&&jobFinalCount>0?(
                <Pressable accessibilityRole="checkbox" accessibilityState={{checked:showFinalJob}} onPress={()=>setShowFinalJob(v=>!v)}
                  style={[s.clearBtn,{backgroundColor:T.cardAlt,borderColor:T.border,borderWidth:1,marginTop:6}]}>
                  <Text style={[s.clearBtnText,{color:T.textPrimary}]}>{finalToggleLabel(jobFinalCount,showFinalJob,lang as any)}</Text>
                  <Text style={[s.exText,{color:T.textSecondary}]}>{FINAL_TOGGLE_HINT[lang as 'ua'|'en'|'no']}</Text>
                </Pressable>):null}
              {(jobPhase==="completed"||jobPhase==="completed_review")&&showFinalJob&&jobExampleReserves.length>0?(
                <View style={[s.msgBox,{backgroundColor:T.cardAlt}]}>
                  <Text style={[s.exText,{color:T.textMuted}]}>{reviewReasonText('example_reserve',lang)}</Text>
                  {jobExampleReserves.map((item:any,index:number)=><Text key={`reserve-${index}`} style={[s.exText,{color:T.textSecondary}]}>
                    {item.lemma}: {problemDetailText('example_reserve',item.detail,lang)}
                  </Text>)}
                </View>
              ):null}
              {(jobPhase==="completed"||jobPhase==="completed_review")&&visibleJobReviewItems.length>0?(
                <View style={[s.msgBox,{backgroundColor:T.cardAlt}]}>
                  <Text style={[s.formLabel,{color:T.textMuted,marginBottom:6}]}>⚠️ {REVIEW_TITLE_UI[lang](visibleJobReviewItems.length)}</Text>
                  {visibleJobReviewItems.map((item:any,index:number)=>(
                    <Text key={`review-${index}`} style={[s.exText,{color:T.textSecondary}]}>
                      {String(item?.word||"?")}{item?.pos?` (${posUi(item.pos,lang)})`:""} — {reviewReasonText(item?.code,lang)}{problemDetailText(item?.reason,item?.detail,lang)?` (${problemDetailText(item?.reason,item?.detail,lang)})`:""}
                    </Text>
                  ))}
                </View>
              ):null}

              <Pressable style={[s.closeBtn,{backgroundColor:T.accent}]} onPress={closeJobModal}>
                <Text style={s.closeBtnText}>{tr("job_close")}</Text>
              </Pressable>
            </ScrollView>
          </View>
        </View>
      </Modal>

      <Modal visible={show360} transparent animationType="slide" onRequestClose={()=>setShow360(false)} statusBarTranslucent>
        <Pressable style={s.overlay360} onPress={()=>setShow360(false)}>
          <Pressable onPress={e=>e.stopPropagation()} style={s.sheet360}>
            <GlassOverlay dark={themeName === "dark"} material="overlay" shape="sheet" radius={24} />
            {word360&&<Lexeme360Sheet lexemeId={word360.id} lemma={word360.lemma} pos={word360.pos} lang={lang} onClose={()=>setShow360(false)} onSelectWord={(id)=>{setShow360(false);void openRelatedLexeme(id);}}/>}
          </Pressable>
        </Pressable>
      </Modal>
    </>
  );
}

function Stat({label,value}:{label:string;value:string|number}){
  return(<View style={s.statCard}><Text style={s.statVal}>{value}</Text><Text style={s.statLabel}>{label}</Text></View>);
}

const s=StyleSheet.create({
  toolbarIcon:{width:44,height:44,borderRadius:22,overflow:"hidden",alignItems:"center",justifyContent:"center"},
  content:{paddingTop:2,paddingHorizontal:18,paddingBottom:120},
  title:{fontWeight:"900",marginBottom:10},subtitle:{lineHeight:24,marginBottom:20},
  card:{borderRadius:22,padding:18,marginBottom:18,overflow:"hidden",backgroundColor:"transparent"},
  cardHeaderRow:{flexDirection:"row",alignItems:"center",justifyContent:"space-between",marginBottom:14},
  sectionTitle:{fontWeight:"900",marginBottom:14},
  // ДОБАВЛЕНО (05.08.2026): пилюля-иконка прогресса job'а
  jobPill:{flexDirection:"row",alignItems:"center",gap:5,borderRadius:999,paddingVertical:6,paddingHorizontal:10,borderWidth:0.5},
  jobPillIcon:{fontSize:16},jobPillText:{fontSize:12,fontWeight:"800"},
  jobStatusBox:{flexDirection:"row",alignItems:"center",gap:10,borderRadius:16,padding:14,marginBottom:16},
  jobStatusIcon:{fontSize:22},jobStatusText:{fontWeight:"800",fontSize:15,flex:1},
  chainRow:{flexDirection:"row",alignItems:"center",justifyContent:"space-between",paddingVertical:10,borderBottomWidth:0.5,borderRadius:8,paddingHorizontal:6},
  chainLabel:{fontSize:14,fontWeight:"700"},chainCount:{fontSize:13,fontWeight:"900"},
  // C-1123-22: job progress report lines
  stageTitle:{fontSize:14,fontWeight:"800",marginBottom:2},stageLine:{fontSize:13,fontWeight:"600",lineHeight:20,paddingLeft:18},
  wordInput:{borderWidth:1,borderRadius:16,padding:14,fontWeight:"700",marginBottom:14},
  textArea:{minHeight:100,borderWidth:1,borderRadius:16,padding:14,fontWeight:"600",marginBottom:14},
  actionsRow:{flexDirection:"row",gap:10,marginTop:4},actionsCol:{gap:10},
  btn:{borderRadius:16,paddingVertical:16},btnText:{color:"#fff",textAlign:"center",fontSize:16,fontWeight:"900"},
  clearBtn:{borderRadius:16,paddingHorizontal:18,justifyContent:"center"},clearBtnText:{fontSize:15,fontWeight:"800",textAlign:"center"},
  clearWide:{borderRadius:16,paddingVertical:16},
  pwaBtn:{borderRadius:16,paddingVertical:16},pwaBtnText:{textAlign:"center",fontSize:16,fontWeight:"900"},
  aiBtn:{backgroundColor:"#F5E8FF",borderRadius:16,paddingVertical:16},aiBtnText:{color:"#7E22CE",textAlign:"center",fontSize:16,fontWeight:"900"},
  disabled:{opacity:0.55},
  searchDetailBox:{backgroundColor:"transparent",overflow:"hidden",marginTop:8,padding:10,borderRadius:14},
  msgBox:{marginTop:14,borderRadius:16,padding:14},msgText:{fontWeight:"800",lineHeight:22},
  addBtn:{marginTop:14,borderRadius:16,paddingVertical:16},addBtnText:{textAlign:"center",fontWeight:"900"},
  statsGrid:{flexDirection:"row",flexWrap:"wrap",gap:12,marginBottom:18},
  statCard:{width:"47%",borderRadius:18,padding:16,borderWidth:0.5},
  statVal:{fontWeight:"900",marginBottom:4},statLabel:{fontWeight:"700"},
  legendCard:{borderRadius:18,padding:14,marginBottom:18,gap:6,borderWidth:0.5},legendText:{fontWeight:"800"},
  methodText:{fontWeight:"800",lineHeight:25,marginBottom:4},
  smallCtrl:{flex:1,borderRadius:14,paddingVertical:12,marginBottom:12},smallCtrlText:{textAlign:"center",fontSize:15,fontWeight:"900"},
  candidateCard:{borderRadius:18,padding:14,marginTop:12,borderWidth:1,borderColor:"#E5E7EB"},
  cLearned:{backgroundColor:"#DCFCE7",borderColor:"#86EFAC"},cInBase:{backgroundColor:"#FEF3C7",borderColor:"#FCD34D"},cUnknown:{backgroundColor:"#FEE2E2",borderColor:"#FCA5A5"},
  candidateHeader:{flexDirection:"row",gap:10,alignItems:"flex-start"},checkbox:{fontSize:22,lineHeight:28},
  candidateTitleRow:{flexDirection:"row",alignItems:"center",gap:6},candidateTitle:{fontWeight:"900"},
  verRow:{marginTop:10,alignSelf:"flex-start"},
  candidateMeta:{marginTop:3,fontWeight:"700"},candidateMeaning:{marginTop:10,fontWeight:"800",lineHeight:23},
  candidateExample:{marginTop:10,fontWeight:"700",lineHeight:22},candidateError:{marginTop:10,fontWeight:"800"},
  previewBtn:{marginTop:12,borderRadius:14,paddingVertical:12,borderWidth:0.5,borderColor:"#E5E7EB"},previewBtnText:{textAlign:"center",fontSize:15,fontWeight:"900"},
  knownItem:{borderBottomWidth:0.5,paddingVertical:10},knownTitle:{fontWeight:"900"},knownTrans:{marginTop:4,fontWeight:"700"},
  sentenceCard:{borderRadius:16,padding:14,marginBottom:10},sentenceText:{lineHeight:24,fontWeight:"700"},
  wordWrap:{flexDirection:"row",flexWrap:"wrap",gap:8},
  chip:{borderRadius:999,paddingVertical:7,paddingHorizontal:10,flexDirection:"row",alignItems:"center",gap:5},
  chipLearned:{backgroundColor:"#DCFCE7"},chipInBase:{backgroundColor:"#FEF3C7"},chipUnknown:{backgroundColor:"#FEE2E2"},chipFunction:{backgroundColor:"#F1F5F9"},chipHomonym:{backgroundColor:"#EDE9FE"},
  chipText:{fontWeight:"800"},txLearned:{color:"#166534"},txInBase:{color:"#92400E"},txUnknown:{color:"#991B1B"},txFunction:{color:"#64748B"},txHomonym:{color:"#5B21B6"},
  unknownItem:{fontWeight:"800",paddingVertical:8,borderBottomWidth:0.5},
  emptyText:{lineHeight:24},error:{padding:14,borderRadius:12,marginBottom:20},
  miniDot:{width:8,height:8,borderRadius:99,borderWidth:0.5,borderColor:"rgba(0,0,0,0.15)"},
  modalOverlay:{flex:1,backgroundColor:"rgba(0,0,0,0.45)",justifyContent:"center",alignItems:"center",padding:24},
  modalCard:{width:"100%",maxHeight:"88%",borderRadius:28,overflow:"hidden",backgroundColor:"transparent"},
  modalScroll:{width:"100%"},modalScrollContent:{padding:24,paddingBottom:28},
  modalLabel:{fontWeight:"900",marginBottom:8},modalWord:{fontWeight:"900"},
  modalTrans:{marginTop:10,fontWeight:"800",lineHeight:28},
  modalMetaRow:{marginTop:8,flexDirection:"row",alignItems:"center",justifyContent:"space-between",flexWrap:"wrap",gap:8},
  modalToolsRow:{flexDirection:"row",alignItems:"center",gap:6},
  modalCat:{fontWeight:"700"},sentenceModalText:{lineHeight:31,fontWeight:"900"},
  placeholderBox:{marginTop:18,borderRadius:16,padding:14},placeholderTitle:{fontSize:15,fontWeight:"900",marginBottom:6},
  placeholderText:{fontSize:15,fontWeight:"700",lineHeight:22},bulletText:{fontSize:15,fontWeight:"700",lineHeight:22,marginBottom:4},
  usageText:{marginTop:12,fontSize:13,fontWeight:"800",textAlign:"center"},
  exBox:{marginTop:14,borderRadius:14,padding:14},exText:{fontWeight:"700",lineHeight:24},
  formLabel:{width:90,fontSize:12,fontWeight:"700"},
  speakBtn:{marginTop:18,borderRadius:16,paddingVertical:16},speakBtnText:{textAlign:"center",fontSize:16,fontWeight:"900"},
  stopBtn:{marginTop:14,borderRadius:16,paddingVertical:16},stopBtnText:{textAlign:"center",fontSize:16,fontWeight:"900"},
  closeBtn:{marginTop:14,borderRadius:16,paddingVertical:16},closeBtnText:{color:"#fff",textAlign:"center",fontSize:16,fontWeight:"900"},
  overlay360:{flex:1,backgroundColor:"rgba(0,0,0,0.5)",justifyContent:"flex-end"},
  sheet360:{height:"80%",borderTopLeftRadius:24,borderTopRightRadius:24,overflow:"hidden",backgroundColor:"transparent"},
  prompt:{fontWeight:"700"},
});
