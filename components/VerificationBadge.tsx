// components/VerificationBadge.tsx
// Norsk Trainer App — verification badge with localized evidence popup
// Uses services/verification.ts as the single source of truth.

import React, { useState } from 'react';
import {
  View,
  Text,
  TouchableOpacity,
  Modal,
  ScrollView,
  StyleSheet,
  Pressable,
} from 'react-native';

import type {
  EvidenceQuality,
  SourceEvidence,
  VerificationEvidence,
  VerificationTier,
} from '@/services/verification';

import {
  getQualityLabel,
  normalizeEvidence,
  resolveVerification,
} from '@/services/verification';

import type { AppLanguage } from '@/services/i18n';
import { hasServerRatingFailed, isServerRatingLoading, useServerRating, type ServerRatingDetail } from '@/services/serverStars';
// D10 27.10.2026 (agreed): the dictionary definition at the top of the popup
import { useDefinitionBlocks } from '@/services/definitionHint';
import { CardHelpContext } from '@/components/CardHelpContext';
import { formatVariantLemma, hasSpellingVariants } from '../supabase/functions/_shared/expression-variants';

type Props = {
  tier?: VerificationTier | string | null;
  sourceVerified?: string | string[] | null;
  evidence?: VerificationEvidence | null;
  lemma?: string;
  size?: 'sm' | 'md';
  lang?: AppLanguage | string | null;
  // D10 16.10.2026: id of the lexeme / expression; its stars come from the server.
  entityId?: string | null;
};

// ── D10 16.10.2026: server rating explained (grey card, POS per source) ─────
const RATING_UI = {
  ua: {
    grey_title: 'Сіра картка',
    grey_word: 'Слово є в базі й у навчанні, але словники ще не підтвердили його для цієї частини мови. Рівень підніметься, коли під час нової перевірки знайдеться стаття.',
    grey_expr: 'Вираз є в базі й у навчанні, але словники ще не підтвердили його як цілісний вираз. Рівень підніметься, коли під час нової перевірки знайдеться стаття.',
    unchecked_title: 'Ще не перевірено',
    unchecked_body: 'Цю картку ще не перевіряли за словниками. Зірки з’являться після перевірки.',
    no_ordbokene: 'Немає в навчальному словнику Ordbøkene — підтверджено іншими словниками.',
    by_source: 'ЩО ДАЛО КОЖНЕ ДЖЕРЕЛО',
    pos: 'Частина мови картки',
    article: 'стаття цієї частини мови',
    article_expr: 'стаття виразу',
    article_pos_unknown: 'стаття, частину мови не підтверджено',
    entry: 'запис цієї частини мови',
    entry_expr: 'запис виразу',
    other_pos: 'є лише як інша частина мови — не враховано',
    mention: 'лише згадка',
    record: 'зареєстрований запис (4★)',
    article_v2: 'власна стаття (5★)',
    learner_entry: 'запис навчального словника (3★)',
    mention_sprak: 'згадка (дає не більше 2★)',
    candidate: 'лише рядок пошуку — кандидат, не підтверджує',
    fresh_incomplete: 'Свіжа перевірка неповна',
    fresh_incomplete_note: 'Свіжа перевірка неповна ({sources}) — показано останнє підтвердження. Наступний аналіз перевірить знову.',
    none: 'немає',
  },
  en: {
    grey_title: 'Grey card',
    grey_word: 'The word is in the base and in training, but dictionaries have not yet confirmed it for this part of speech. The level rises when a new check finds an article.',
    grey_expr: 'The expression is in the base and in training, but dictionaries have not yet confirmed it as a whole expression. The level rises when a new check finds an article.',
    unchecked_title: 'Not checked yet',
    unchecked_body: 'This card has not been checked against dictionaries yet. Stars appear after the check.',
    no_ordbokene: 'Not in the Ordbøkene learner dictionary — confirmed by other dictionaries.',
    by_source: 'WHAT EACH SOURCE GAVE',
    pos: 'Card part of speech',
    article: 'article for this part of speech',
    article_expr: 'expression article',
    article_pos_unknown: 'article, part of speech not confirmed',
    entry: 'entry for this part of speech',
    entry_expr: 'expression entry',
    other_pos: 'only as another part of speech — not counted',
    mention: 'mention only',
    record: 'registered record (4★)',
    article_v2: 'own article (5★)',
    learner_entry: 'learner dictionary entry (3★)',
    mention_sprak: 'mention (gives at most 2★)',
    candidate: 'search line only — a candidate, does not confirm',
    fresh_incomplete: 'Fresh check incomplete',
    fresh_incomplete_note: 'Fresh check incomplete ({sources}) — the last confirmation is shown. The next analysis checks again.',
    none: 'none',
  },
  no: {
    grey_title: 'Grått kort',
    grey_word: 'Ordet finnes i basen og i treningen, men ordbøkene har ennå ikke bekreftet det for denne ordklassen. Nivået stiger når en ny sjekk finner en artikkel.',
    grey_expr: 'Uttrykket finnes i basen og i treningen, men ordbøkene har ennå ikke bekreftet det som et helt uttrykk. Nivået stiger når en ny sjekk finner en artikkel.',
    unchecked_title: 'Ikke sjekket ennå',
    unchecked_body: 'Dette kortet er ikke sjekket mot ordbøker ennå. Stjernene kommer etter sjekken.',
    no_ordbokene: 'Ikke i læringsordboka Ordbøkene — bekreftet av andre ordbøker.',
    by_source: 'HVA HVER KILDE GA',
    pos: 'Kortets ordklasse',
    article: 'artikkel for denne ordklassen',
    article_expr: 'artikkel for uttrykket',
    article_pos_unknown: 'artikkel, ordklasse ikke bekreftet',
    entry: 'oppslag for denne ordklassen',
    entry_expr: 'oppslag for uttrykket',
    other_pos: 'bare som en annen ordklasse — ikke talt med',
    mention: 'bare omtale',
    record: 'registrert oppføring (4★)',
    article_v2: 'egen artikkel (5★)',
    learner_entry: 'oppføring i læreordbok (3★)',
    mention_sprak: 'omtale (gir høyst 2★)',
    candidate: 'bare søketreff — kandidat, bekrefter ikke',
    fresh_incomplete: 'Fersk sjekk ufullstendig',
    fresh_incomplete_note: 'Fersk sjekk ufullstendig ({sources}) — siste bekreftelse vises. Neste analyse sjekker på nytt.',
    none: 'ingen',
  },
} as const;

const POS_NAMES: Record<string, Record<'ua' | 'en' | 'no', string>> = {
  noun: { ua: 'іменник', en: 'noun', no: 'substantiv' },
  verb: { ua: 'дієслово', en: 'verb', no: 'verb' },
  adjective: { ua: 'прикметник', en: 'adjective', no: 'adjektiv' },
  adverb: { ua: 'прислівник', en: 'adverb', no: 'adverb' },
  preposition: { ua: 'прийменник', en: 'preposition', no: 'preposisjon' },
  pronoun: { ua: 'займенник', en: 'pronoun', no: 'pronomen' },
  conjunction: { ua: 'сполучник', en: 'conjunction', no: 'konjunksjon' },
  subjunction: { ua: 'підрядний сполучник', en: 'subjunction', no: 'subjunksjon' },
  interjection: { ua: 'вигук', en: 'interjection', no: 'interjeksjon' },
  determiner: { ua: 'детермінатив', en: 'determiner', no: 'determinativ' },
  numeral: { ua: 'числівник', en: 'numeral', no: 'tallord' },
  proper_noun: { ua: 'власна назва', en: 'proper noun', no: 'egennavn' },
};

const RATING_SOURCES: Array<[keyof ServerRatingDetail, string]> = [
  ['ordbokene', 'Ordbokene'],
  ['naob', 'NAOB'],
  ['lexin', 'Lexin'],
  ['wiktionary', 'Wiktionary'],
  ['sprakradet', 'Språkrådet'],
];

// D10 16.10.2026 (agreed): level names and descriptions by server stars.
const STAR_LEVELS: Record<'ua' | 'en' | 'no', Record<number, { title: string; desc: string }>> = {
  // C-1114-19: scale v2 - the level is the best KIND of evidence, not a mix of sources
  ua: {
    5: { title: 'Власна стаття', desc: 'Є власна стаття у словнику (Ordbøkene або NAOB) для цієї частини мови.' },
    4: { title: 'Зареєстрований запис', desc: 'Зареєстрований запис у статті словника (Ordbøkene або «uttrykk» NAOB).' },
    3: { title: 'Навчальний словник', desc: 'Запис у навчальному словнику (Lexin, Wiktionary) або стаття без підтвердженої частини мови.' },
    2: { title: 'Згадка', desc: 'Лише згадки в текстах джерел, окремого запису немає — сіра картка.' },
    1: { title: 'Не підтверджено', desc: 'Джерела нічого не дали або перевірки ще не було.' },
  },
  en: {
    5: { title: 'Own article', desc: 'A dictionary (Ordbøkene or NAOB) has its own article for this part of speech.' },
    4: { title: 'Registered record', desc: 'A registered record inside a dictionary article (Ordbøkene or a NAOB "uttrykk").' },
    3: { title: 'Learner dictionary', desc: 'An entry in a learner dictionary (Lexin, Wiktionary) or an article without a confirmed part of speech.' },
    2: { title: 'Mention', desc: 'Only mentions in the texts of the sources, no entry - a grey card.' },
    1: { title: 'Not confirmed', desc: 'The sources gave nothing or the card has not been checked yet.' },
  },
  no: {
    5: { title: 'Egen artikkel', desc: 'En ordbok (Ordbøkene eller NAOB) har en egen artikkel for denne ordklassen.' },
    4: { title: 'Registrert oppføring', desc: 'En registrert oppføring i en ordbokartikkel (Ordbøkene eller NAOB-«uttrykk»).' },
    3: { title: 'Læreordbok', desc: 'Et oppslag i en læreordbok (Lexin, Wiktionary) eller en artikkel uten bekreftet ordklasse.' },
    2: { title: 'Omtale', desc: 'Bare omtaler i kildenes tekster, ikke noe oppslag - grått kort.' },
    1: { title: 'Ikke bekreftet', desc: 'Kildene ga ingenting, eller kortet er ikke sjekket ennå.' },
  },
};

// D10 27.10.2026 (agreed): definition block of the popup
const DEFINITION_UI = {
  ua: { title: 'Тлумачення', norwegian: 'норвезькою', local: 'Українською', loading: 'Завантаження перевірки…', none: 'Перевірки ще немає' },
  en: { title: 'Definition', norwegian: 'in Norwegian', local: 'In English', loading: 'Loading verification…', none: 'Not checked yet' },
  no: { title: 'Forklaring', norwegian: '', local: '', loading: 'Laster verifisering…', none: 'Ikke sjekket ennå' },
} as const;

const DETAIL_UI = {
  ua: { article_no: 'стаття', only_as: 'лише як', details: 'Подробиці', hide: 'Сховати подробиці' },
  en: { article_no: 'article', only_as: 'only as', details: 'Details', hide: 'Hide details' },
  no: { article_no: 'artikkel', only_as: 'bare som', details: 'Detaljer', hide: 'Skjul detaljer' },
} as const;

function posNames(list: unknown, lang: 'ua' | 'en' | 'no'): string {
  return (Array.isArray(list) ? list : [])
    .map((p) => POS_NAMES[String(p).toLowerCase().split('_')[0]]?.[lang] ?? String(p))
    .filter(Boolean).join(', ');
}

// Extra detail of one source row, from the stored evidence: Ordbøkene article
// numbers, the parts of speech a source shows when it is not the card's.
function ratingDetail(source: string, value: string | undefined, evidence: any, lang: 'ua' | 'en' | 'no'): string {
  const item = evidence && typeof evidence === 'object' && !Array.isArray(evidence) ? evidence[source] : null;
  const ev = item?.evidence ?? {};
  const d = DETAIL_UI[lang];
  if (source === 'Ordbokene' && (value === 'article' || value === 'article_pos_unknown')) {
    // C-1114-19: an expression sub-article keeps its number in article_id
    const own = item?.article_id ?? ev?.article_id;
    const ids = Array.isArray(ev?.raw_preview?.article_ids) && ev.raw_preview.article_ids.length
      ? ev.raw_preview.article_ids.map(String) : own != null && String(own) !== '' ? [String(own)] : [];
    return ids.length ? `${d.article_no} ${ids.join(', ')}` : '';
  }
  if (value === 'other_pos') {
    const names = posNames(ev?.found_pos ?? (ev?.raw_preview?.pos ? [ev.raw_preview.pos] : []), lang);
    return names ? `${d.only_as}: ${names}` : '';
  }
  return '';
}

function ratingStateLabel(key: string, value: string | undefined, isExpression: boolean, lang: 'ua' | 'en' | 'no'): string {
  const t = RATING_UI[lang];
  const v = value || 'none';
  if (key === 'sprakradet') return v === 'mention' ? t.mention_sprak : t.none;
  // C-1114-16: kinds of the v2 scale (rating.sources)
  if (v === 'record') return (t as any).record;
  if (v === 'learner_entry') return (t as any).learner_entry;
  if (v === 'article_v2') return (t as any).article_v2;
  if (v === 'article') return isExpression ? t.article_expr : t.article;
  if (v === 'entry') return isExpression ? t.entry_expr : t.entry;
  if (v === 'article_pos_unknown') return t.article_pos_unknown;
  if (v === 'other_pos') return t.other_pos;
  if (v === 'mention') return t.mention;
  if (v === 'candidate') return (t as any).candidate;   // C-1115-08
  return t.none;
}

// C-1114-19: one line under the stars - what gave the level (the strongest kind of evidence and its source)
const KIND_ORDER = ['article', 'record', 'learner_entry', 'article_pos_unknown', 'mention'];
function ratingBasisLine(rating: ServerRatingDetail, evidence: unknown, lang: 'ua' | 'en' | 'no'): string | null {
  const sources = (rating as any).sources as Record<string, string> | undefined;
  if (!sources) return null;
  for (const kind of KIND_ORDER) {
    const hit = RATING_SOURCES.find(([key]) => sources[String(key)] === kind);
    if (!hit) continue;
    const [key, source] = hit;
    const label = ratingStateLabel(String(key), kind === 'article' ? 'article_v2' : kind, rating.kind === 'expression', lang);
    const detail = ratingDetail(source, kind === 'record' ? 'article' : kind, evidence, lang);
    return `${getSourceLabel(source, lang)}: ${label}${detail ? ` · ${detail}` : ''}`;
  }
  return null;
}

function ServerRatingBlock({ stars, rating, lang, evidence }: { stars: number; rating: ServerRatingDetail; lang: 'ua' | 'en' | 'no'; evidence?: unknown }) {
  const t = RATING_UI[lang];
  const isExpression = rating.kind === 'expression';
  const unchecked = rating.basis === 'no_evidence';
  const posName = rating.card_pos ? (POS_NAMES[rating.card_pos]?.[lang] ?? rating.card_pos) : null;
  const freshIncomplete = Array.isArray(rating.fresh_incomplete) ? rating.fresh_incomplete.map(String) : [];
  return (
    <View style={styles.ratingBlock}>
      {unchecked ? (
        <View style={styles.greyBox}>
          <Text style={styles.greyTitle}>{t.unchecked_title}</Text>
          <Text style={styles.greyText}>{t.unchecked_body}</Text>
        </View>
      ) : stars <= 2 ? (
        <View style={styles.greyBox}>
          <Text style={styles.greyTitle}>{t.grey_title}</Text>
          <Text style={styles.greyText}>{isExpression ? t.grey_expr : t.grey_word}</Text>
        </View>
      ) : null}

      {rating.note === 'no_ordbokene_article' ? (
        <Text style={styles.ratingNote}>{t.no_ordbokene}</Text>
      ) : null}

      {/* C-1115-08: the level is the last confirmed one, the fresh check of these sources was incomplete */}
      {freshIncomplete.length ? (
        <Text style={styles.ratingNote}>
          {(t as any).fresh_incomplete_note.replace('{sources}', freshIncomplete.map((s) => getSourceLabel(s, lang)).join(', '))}
        </Text>
      ) : null}

      {!unchecked ? (
        <>
          <Text style={styles.sectionTitle}>{t.by_source}</Text>
          {posName && !isExpression ? (
            <Text style={styles.ratingPos}>{`${t.pos}: ${posName}`}</Text>
          ) : null}
          {RATING_SOURCES.map(([key, source]) => {
            // C-1114-16: the v2 scale says what each source really gave (rating.sources); old ratings keep the old fields
            const v2 = (rating as any).sources?.[key] as string | undefined;
            const value = v2 ?? (rating[key] as string | undefined);
            const counted = value === 'article' || value === 'entry' || value === 'record' || value === 'learner_entry';
            const detail = ratingDetail(source, value === 'record' ? 'article' : value, evidence, lang);
            return (
              <View key={source} style={styles.ratingRow}>
                <Text style={styles.ratingSource}>{getSourceLabel(source, lang)}</Text>
                <View style={styles.ratingStateBox}>
                  <Text style={[styles.ratingState, counted && styles.ratingStateCounted]}>
                    {ratingStateLabel(String(key), v2 === 'article' ? 'article_v2' : value, isExpression, lang)}
                  </Text>
                  {detail ? <Text style={styles.ratingDetail}>{detail}</Text> : null}
                  {freshIncomplete.includes(source) ? (
                    <Text style={styles.ratingDetail}>{(t as any).fresh_incomplete}</Text>
                  ) : null}
                </View>
              </View>
            );
          })}
        </>
      ) : null}
    </View>
  );
}

// ── Local UI strings not owned by verification resolver ───────────────────────
const UI = {
  ua: {
    accessibilityPrefix: 'Верифікація',
    accessibilitySuffix: 'Натисни, щоб переглянути деталі.',
    confirmed_by: 'ДЖЕРЕЛА ТА РІВЕНЬ ПІДТВЕРДЖЕННЯ',
    registered_in: 'Джерела підтвердження',
    registered: 'зареєстровано',
    close: 'Закрити',
    no_evidence: 'Авторитетні джерела поки не підтвердили цей вираз.',
    ai_analysis: 'AI-аналіз',
  },
  en: {
    accessibilityPrefix: 'Verification',
    accessibilitySuffix: 'Tap for details.',
    confirmed_by: 'SOURCES AND VERIFICATION LEVEL',
    registered_in: 'Sources with evidence',
    registered: 'registered',
    close: 'Close',
    no_evidence: 'No authoritative sources confirmed this expression yet.',
    ai_analysis: 'AI analysis',
  },
  no: {
    accessibilityPrefix: 'Verifisering',
    accessibilitySuffix: 'Trykk for detaljer.',
    confirmed_by: 'KILDER OG BEKREFTELSESNIVÅ',
    registered_in: 'Kilder med belegg',
    registered: 'registrert',
    close: 'Lukk',
    no_evidence: 'Ingen autoritative kilder har bekreftet dette uttrykket ennå.',
    ai_analysis: 'AI-analyse',
  },
} as const;

type SafeLanguage = keyof typeof UI;
type UiKey = keyof typeof UI.en;

function normalizeLang(lang?: AppLanguage | string | null): SafeLanguage {
  return lang === 'ua' || lang === 'no' || lang === 'en' ? lang : 'ua';
}

function tr(key: UiKey, lang?: AppLanguage | string | null): string {
  const safeLang = normalizeLang(lang);
  return UI[safeLang][key] || UI.en[key] || key;
}

const QUALITY_ICONS: Record<string, { icon: string; strong: boolean }> = {
  registered_entry: { icon: '📖', strong: true },
  structured_entry_match: { icon: '📖', strong: true },
  learner_dictionary: { icon: '📚', strong: true },
  normative_reference: { icon: '🏛', strong: true },
  exact_expression_match: { icon: '✓', strong: false },
  search_page_match: { icon: '🔍', strong: false },
  usage_example_match: { icon: '💬', strong: false },
  component_match: { icon: '🧩', strong: false },
  ai_suggestion: { icon: '🤖', strong: false },
};

const SOURCE_LABELS: Record<SafeLanguage, Record<string, string>> = {
  ua: {
    NAOB: 'NAOB — Det Norske Akademis ordbok',
    Ordbokene: 'Ordbøkene (UiB + Språkrådet)',
    Lexin: 'Lexin — OsloMet',
    Språkrådet: 'Språkrådet',
    Wiktionary: 'Wiktionary',
    Gemini: UI.ua.ai_analysis,
    Manual: 'Manual',
  },
  en: {
    NAOB: 'NAOB — Det Norske Akademis ordbok',
    Ordbokene: 'Ordbøkene (UiB + Språkrådet)',
    Lexin: 'Lexin — OsloMet',
    Språkrådet: 'Språkrådet',
    Wiktionary: 'Wiktionary',
    Gemini: UI.en.ai_analysis,
    Manual: 'Manual',
  },
  no: {
    NAOB: 'NAOB — Det Norske Akademis ordbok',
    Ordbokene: 'Ordbøkene (UiB + Språkrådet)',
    Lexin: 'Lexin — OsloMet',
    Språkrådet: 'Språkrådet',
    Wiktionary: 'Wiktionary',
    Gemini: UI.no.ai_analysis,
    Manual: 'Manual',
  },
};

function getSourceLabel(source: string, lang: SafeLanguage) {
  return SOURCE_LABELS[lang][source] || source;
}

function sanitizeEvidenceLabel(label?: string | null): string {
  if (!label) return '';

  const value = String(label).trim();

  if (!value) return '';

  const debugMarkers = [
    'HTTP',
    'crosscheck',
    'HTML primary',
    'api/',
    'Errors:',
    'search:',
    'lemma:',
    'limit=',
    'v2.',
  ];

  if (debugMarkers.some((marker) => value.includes(marker))) {
    return '';
  }

  if (value.length > 120) {
    return '';
  }

  return value;
}


function getQualityExplanation(
  item: SourceEvidence,
  quality: EvidenceQuality,
  lang: SafeLanguage
) {
  const isRegistered = item.registered_entry === true;
  const isWhole = item.whole_unit_match === true;
  const isComponent = item.component_match === true;
  const isUsage = item.usage_match === true;

  if (lang === 'ua') {
    if (isRegistered || quality === 'registered_entry') return 'Окрема словникова стаття';
    if (quality === 'structured_entry_match') return 'Підтверджена підстаття виразу';
    if (quality === 'learner_dictionary') return 'Запис у навчальному словнику';
    if (quality === 'normative_reference') return 'Нормативне підтвердження';
    if (isWhole || quality === 'exact_expression_match') return 'Знайдено як цілісну одиницю';
    if (isUsage || quality === 'usage_example_match') return 'Знайдено у прикладах уживання';
    if (isComponent || quality === 'component_match') return 'Компоненти підтверджені';
    if (quality === 'search_page_match') return 'Пошукова підказка, статтю не підтверджено';
    if (quality === 'not_found') return 'Джерело перевірено, збігу не знайдено';
    if (quality === 'error') return 'Джерело не відповіло або сталася помилка';
    if (quality === 'not_checked') return 'Джерело ще не перевірено';
    if (quality === 'ai_suggestion') return 'AI-підказка, не авторитетне джерело';
    return 'Дані джерела отримані';
  }

  if (lang === 'no') {
    if (isRegistered || quality === 'registered_entry') return 'Egen ordbokartikkel';
    if (quality === 'structured_entry_match') return 'Bekreftet underartikkel for uttrykket';
    if (quality === 'learner_dictionary') return 'Oppslag i læringsordbok';
    if (quality === 'normative_reference') return 'Normativ bekreftelse';
    if (isWhole || quality === 'exact_expression_match') return 'Funnet som hel enhet';
    if (isUsage || quality === 'usage_example_match') return 'Funnet i brukseksempler';
    if (isComponent || quality === 'component_match') return 'Komponenter bekreftet';
    if (quality === 'search_page_match') return 'Søkeforslag; artikkel ikke bekreftet';
    if (quality === 'not_found') return 'Kilden er sjekket, men ingen treff ble funnet';
    if (quality === 'error') return 'Kilden svarte ikke eller ga feil';
    if (quality === 'not_checked') return 'Kilden er ikke sjekket ennå';
    if (quality === 'ai_suggestion') return 'AI-forslag, ikke autoritativ kilde';
    return 'Kildedata funnet';
  }

  if (isRegistered || quality === 'registered_entry') return 'Separate dictionary entry';
  if (quality === 'structured_entry_match') return 'Verified expression subarticle';
  if (quality === 'learner_dictionary') return 'Learner dictionary entry';
  if (quality === 'normative_reference') return 'Normative confirmation';
  if (isWhole || quality === 'exact_expression_match') return 'Found as a whole unit';
  if (isUsage || quality === 'usage_example_match') return 'Found in usage examples';
  if (isComponent || quality === 'component_match') return 'Components verified';
  if (quality === 'search_page_match') return 'Search suggestion; article unconfirmed';
  if (quality === 'not_found') return 'Source checked, no match found';
  if (quality === 'error') return 'Source unavailable or returned an error';
  if (quality === 'not_checked') return 'Source not checked yet';
  if (quality === 'ai_suggestion') return 'AI suggestion, not authoritative';
  return 'Source data found';
}

function getQualityStatusStyle(quality: EvidenceQuality, item: SourceEvidence) {
  if (
    item.registered_entry ||
    quality === 'registered_entry' ||
    quality === 'structured_entry_match' ||
    quality === 'learner_dictionary' ||
    quality === 'normative_reference'
  ) {
    return 'strong';
  }

  if (
    item.whole_unit_match ||
    item.usage_match ||
    quality === 'exact_expression_match' ||
    quality === 'usage_example_match'
  ) {
    return 'medium';
  }

  if (item.component_match || quality === 'component_match') {
    return 'component';
  }

  if (quality === 'error' || quality === 'not_found') {
    return 'weak';
  }

  return 'neutral';
}

function Stars({ count, color }: { count: number; color: string }) {
  return (
    <View style={styles.stars}>
      {[1, 2, 3, 4, 5].map((i) => (
        <Text
          key={i}
          style={[styles.star, { color: i <= count ? color : '#D3D1C7' }]}
        >
          ★
        </Text>
      ))}
    </View>
  );
}


function getShortQualityBadgeLabel(quality: EvidenceQuality, lang: SafeLanguage) {
  if (lang === 'ua') {
    switch (quality) {
      case 'registered_entry':
      case 'structured_entry_match':
        return 'запис';
      case 'learner_dictionary':
        return 'навч. словник';
      case 'normative_reference':
        return 'норма';
      case 'exact_expression_match':
        return 'ціла одиниця';
      case 'search_page_match':
        return 'пошук';
      case 'usage_example_match':
        return 'приклад';
      case 'component_match':
        return 'компоненти';
      case 'ai_suggestion':
        return 'AI';
      case 'not_found':
        return 'не знайдено';
      case 'not_checked':
        return 'не перевірено';
      case 'error':
        return 'помилка';
      default:
        return 'джерело';
    }
  }

  if (lang === 'no') {
    switch (quality) {
      case 'registered_entry':
      case 'structured_entry_match':
        return 'oppslag';
      case 'learner_dictionary':
        return 'læringsordbok';
      case 'normative_reference':
        return 'norm';
      case 'exact_expression_match':
        return 'hel enhet';
      case 'search_page_match':
        return 'søk';
      case 'usage_example_match':
        return 'eksempel';
      case 'component_match':
        return 'komponenter';
      case 'ai_suggestion':
        return 'AI';
      case 'not_found':
        return 'ikke funnet';
      case 'not_checked':
        return 'ikke sjekket';
      case 'error':
        return 'feil';
      default:
        return 'kilde';
    }
  }

  switch (quality) {
    case 'registered_entry':
    case 'structured_entry_match':
      return 'entry';
    case 'learner_dictionary':
      return 'learner dict';
    case 'normative_reference':
      return 'normative';
    case 'exact_expression_match':
      return 'whole unit';
    case 'search_page_match':
      return 'search';
    case 'usage_example_match':
      return 'example';
    case 'component_match':
      return 'components';
    case 'ai_suggestion':
      return 'AI';
    case 'not_found':
      return 'not found';
    case 'not_checked':
      return 'not checked';
    case 'error':
      return 'error';
    default:
      return 'source';
  }
}

function shouldShowEvidenceLabel(label?: string | null) {
  if (!label) return false;

  const value = String(label).trim();
  if (!value) return false;

  const technicalMarkers = [
    'registered entry found',
    'component evidence',
    'components:',
    'exact normative reference found',
    'search endpoint',
    'direct lemma endpoint',
    'registered entry:',
    'HTML:',
    'API:',
    'v2.',
    'HTTP',
    'crosscheck',
    'limit=',
    'errors:',
    'error:',
  ];

  return !technicalMarkers.some((marker) =>
    value.toLowerCase().includes(marker.toLowerCase())
  );
}

function EvidenceRow({
  source,
  item,
  lang,
}: {
  source: string;
  item: SourceEvidence;
  lang: SafeLanguage;
}) {
  const quality = (item.quality || 'not_checked') as EvidenceQuality;
  const qi = QUALITY_ICONS[String(quality)] ?? { icon: '○', strong: false };
  const sourceLabel = getSourceLabel(source, lang);
  const safeEvidenceLabel = shouldShowEvidenceLabel(item.evidence_label)
    ? sanitizeEvidenceLabel(item.evidence_label)
    : '';
  const explanation = getQualityExplanation(item, quality, lang);
  const articleId = quality === 'structured_entry_match' || item.registered_entry === true
    ? item.article_id ?? item.evidence?.article_id
    : null;
  const statusStyle = getQualityStatusStyle(quality, item);

  return (
    <View style={styles.evidenceRow}>
      <View style={styles.evidenceLeft}>
        <Text style={styles.evidenceIcon}>{qi.icon}</Text>

        <View style={styles.evidenceText}>
          <View style={styles.evidenceTopLine}>
            <Text style={styles.evidenceSource}>{sourceLabel}</Text>

            <View
              style={[
                styles.qualityBadge,
                statusStyle === 'strong' && styles.qualityBadgeStrong,
                statusStyle === 'medium' && styles.qualityBadgeMedium,
                statusStyle === 'component' && styles.qualityBadgeComponent,
                statusStyle === 'weak' && styles.qualityBadgeWeak,
              ]}
            >
              <Text
                style={[
                  styles.qualityBadgeText,
                  statusStyle === 'strong' && styles.qualityBadgeTextStrong,
                  statusStyle === 'medium' && styles.qualityBadgeTextMedium,
                  statusStyle === 'component' && styles.qualityBadgeTextComponent,
                  statusStyle === 'weak' && styles.qualityBadgeTextWeak,
                ]}
              >
                {getShortQualityBadgeLabel(quality, lang)}
              </Text>
            </View>
          </View>

          <Text
            style={[
              styles.evidenceQuality,
              qi.strong && styles.evidenceQualityStrong,
            ]}
          >
            {getQualityLabel(quality, lang)}
          </Text>

          <Text style={styles.evidenceExplanation}>{explanation}</Text>

          {articleId != null ? (
            <Text style={styles.evidenceExplanation}>{`Ordbøkene BM #${String(articleId)}`}</Text>
          ) : null}

          {safeEvidenceLabel ? (
            <Text style={styles.evidenceLabel}>{safeEvidenceLabel}</Text>
          ) : null}

          {item.error ? (
            <Text style={styles.evidenceError} numberOfLines={2}>
              {String(item.error)}
            </Text>
          ) : null}
        </View>
      </View>
    </View>
  );
}

export function VerificationBadge({
  tier,
  sourceVerified,
  evidence,
  lemma,
  size = 'md',
  lang = 'ua',
  entityId = null,
}: Props) {
  const [modalVisible, setModalVisible] = useState(false);
  const [showDetails, setShowDetails] = useState(false);
  const safeLang = normalizeLang(lang);
  const server = useServerRating(entityId);
  // The card batch prepares server help; opening never invalidates it.
  const serverLoading = modalVisible && isServerRatingLoading(entityId);
  // C-1117-09 (agreed 17.11.2026): only the server rating is shown. The old in-app calculation from the stored
  // evidence (an outdated report) is never shown: the badge is grey while the rating loads or when the server has
  // none, and the popup says "loading" / "not checked yet".
  const ratingLoading = isServerRatingLoading(entityId);
  const NEUTRAL = { dot: '#B4B2A9', color: '#5F5E5A', bg: '#F1EFE8' };
  const readFailedLabel = safeLang === 'ua' ? 'Не вдалося завантажити перевірку' : safeLang === 'no' ? 'Kunne ikke laste kontrollen' : 'Could not load verification';
  const neutralLabel = ratingLoading ? DEFINITION_UI[safeLang].loading : hasServerRatingFailed(entityId) ? readFailedLabel : DEFINITION_UI[safeLang].none;
  // Definition rows are prepared with the card; opening only selects the language.
  // C-1116-16 (variant b): Norwegian definition of the source first, the app-language one under it
  const definition = useDefinitionBlocks(entityId, safeLang, modalVisible);
  const starLevel = server ? STAR_LEVELS[safeLang][server.stars] : undefined;
  const basisLine = server ? ratingBasisLine(server.rating, evidence, safeLang) : null;

  const verification = resolveVerification(
    {
      tier,
      sourceVerified,
      evidence,
      verification_tier: tier,
      source_verified: sourceVerified,
      verification_evidence: evidence,
      server_stars: server?.stars ?? null,
    },
    safeLang
  );

  // ФИКС: раньше badge был просто цветной точкой 10px (size='sm') почти
  // без отступов (paddingHorizontal: 0 для badgeSm) — реальная область
  // нажатия была едва больше самой точки, из-за чего требовалось попадать
  // несколько раз подряд. Теперь вместо голой точки — иконка (тот же
  // emoji-стиль, что уже используется в QUALITY_ICONS этого файла и в
  // триггере Lexeme360, не новая библиотека), в цветном полупрозрачном
  // круге — цвет сохраняет мгновенное считывание уровня verification,
  // иконка даёт форму, которую легче видеть и легче попасть пальцем.
  // hitSlop расширяет тач-таргет до Apple HIG-минимума (44×44), не меняя
  // визуальный размер самого бейджа.
  const iconSize = size === 'sm' ? 26 : 32;
  const shown = server ? { dot: verification.dot, color: verification.color, label: verification.label }
    : { dot: NEUTRAL.dot, color: NEUTRAL.color, label: neutralLabel };

  return (
    <>
      <TouchableOpacity
        onPress={() => setModalVisible(true)}
        style={styles.badge}
        hitSlop={{ top: 10, bottom: 10, left: 10, right: 10 }}
        accessibilityLabel={`${tr('accessibilityPrefix', safeLang)}: ${shown.label}. ${tr('accessibilitySuffix', safeLang)}`}
        activeOpacity={0.7}
      >
        <View
          style={[
            styles.iconCircle,
            {
              width: iconSize,
              height: iconSize,
              borderRadius: iconSize / 2,
              backgroundColor: `${shown.dot}26`,
              borderColor: `${shown.dot}55`,
            },
          ]}
        >
          <Text style={{ fontSize: iconSize * 0.5, color: shown.dot }}>
            💡
          </Text>
        </View>

        {size === 'md' ? (
          <Text style={[styles.badgeLabel, { color: shown.color }]}>
            {shown.label}
          </Text>
        ) : null}
      </TouchableOpacity>

      <Modal
        visible={modalVisible}
        transparent
        animationType="fade"
        onRequestClose={() => setModalVisible(false)}
      >
        {/* D10 16.10.2026: scrolling fix - the popup is a View, not a Pressable; a tap outside closes */}
        <View style={styles.overlay}>
          <Pressable style={StyleSheet.absoluteFill} onPress={() => setModalVisible(false)} />
          <View style={styles.popup}>
            <View style={[styles.popupHeader, { backgroundColor: serverLoading || !server ? NEUTRAL.bg : verification.bg }]}>
              {serverLoading || !server ? (
                <Text style={[styles.popupTier, { color: NEUTRAL.color }]}>
                  {serverLoading ? DEFINITION_UI[safeLang].loading : neutralLabel}
                </Text>
              ) : (
                <>
                  <Stars count={verification.stars} color={verification.color} />
                  <Text style={[styles.popupTier, { color: verification.color }]}>
                    {starLevel?.title ?? verification.label}
                  </Text>
                </>
              )}

              {lemma ? <Text style={styles.popupLemma}>«{formatVariantLemma(lemma)}»</Text> : null}
              {/* C-1114-19: what gave the level, right under the stars */}
              {basisLine && !serverLoading ? <Text style={styles.popupLemma}>{basisLine}</Text> : null}
              {/* C-1123-31 (agreed 25.11.2026): one dictionary entry written in several ways, under the stars */}
              {lemma && hasSpellingVariants(lemma) ? <Text style={styles.popupLemma}>
                {safeLang === 'ua' ? 'Один запис словника з кількома варіантами написання' : safeLang === 'no'
                  ? 'Ett ordbokoppslag med flere skrivemåter' : 'One dictionary entry with several spellings'}
              </Text> : null}
            </View>

            <ScrollView
              style={styles.popupBody}
              contentContainerStyle={styles.popupBodyContent}
              showsVerticalScrollIndicator
              nestedScrollEnabled
              keyboardShouldPersistTaps="handled"
            >
              {definition ? (
                <View style={styles.definitionBox}>
                  <Text style={styles.sectionTitle}>
                    {DEFINITION_UI[safeLang].title}
                    {definition.norwegian && DEFINITION_UI[safeLang].norwegian ? ` · ${DEFINITION_UI[safeLang].norwegian}` : ''}
                  </Text>
                  {(definition.norwegian ?? definition.local?.items ?? []).map((item, index, all) => (
                    <Text key={`nb-${index}-${item}`} style={styles.definitionItem}>
                      {all.length > 1 ? `• ${item}` : item}
                    </Text>
                  ))}
                  {definition.norwegian && definition.local ? (
                    <>
                      <Text style={[styles.sectionTitle, { marginTop: 8 }]}>{DEFINITION_UI[safeLang].local}</Text>
                      {definition.local.items.map((item, index, all) => (
                        <Text key={`local-${index}-${item}`} style={styles.definitionItem}>
                          {all.length > 1 ? `• ${item}` : item}
                        </Text>
                      ))}
                    </>
                  ) : null}
                </View>
              ) : null}

              <CardHelpContext entityId={entityId} lang={safeLang} enabled={modalVisible} styles={styles} part="main" />
              {/* C-1114-19: with the basis line under the stars the level text is not repeated here */}
              {!basisLine && !serverLoading && starLevel ? (
                <Text style={styles.popupDescription}>
                  {starLevel.desc}
                </Text>
              ) : null}

              {server ? (
                <ServerRatingBlock stars={server.stars} rating={server.rating} lang={safeLang} evidence={evidence} />
              ) : null}

              {/* C-1123-31 (agreed 25.11.2026): frequency at the very bottom, under the verification */}
              <CardHelpContext entityId={entityId} lang={safeLang} enabled={modalVisible} styles={styles} part="frequency" />

              {/* C-1117-09 (agreed 17.11.2026): the old evidence list (in-app calculation, shown without a server
                  rating) is removed: only the server rating is shown, "loading" / "not checked yet" otherwise. */}
            </ScrollView>

            <TouchableOpacity
              style={styles.closeBtn}
              onPress={() => setModalVisible(false)}
            >
              <Text style={styles.closeBtnText}>{tr('close', safeLang)}</Text>
            </TouchableOpacity>
          </View>
        </View>
      </Modal>
    </>
  );
}

const styles = StyleSheet.create({
  badge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingVertical: 4,
    paddingHorizontal: 2,
  },
  iconCircle: {
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
  },
  badgeLabel: {
    fontSize: 12,
    fontWeight: '600',
    letterSpacing: 0.1,
  },
  stars: {
    flexDirection: 'row',
    gap: 2,
    marginBottom: 6,
  },
  star: {
    fontSize: 14,
  },
  overlay: {
    flex: 1,
    backgroundColor: 'rgba(0,0,0,0.45)',
    justifyContent: 'flex-end',
    alignItems: 'center',
    paddingHorizontal: 16,
    paddingBottom: 32,
  },
  popup: {
    width: '100%',
    maxWidth: 430,
    backgroundColor: '#FFFFFF',
    borderRadius: 16,
    overflow: 'hidden',
    maxHeight: '86%',
    flexShrink: 1,
  },
  popupHeader: {
    padding: 20,
    paddingBottom: 16,
  },
  popupTier: {
    fontSize: 17,
    fontWeight: '600',
    marginBottom: 2,
  },
  popupLemma: {
    fontSize: 13,
    color: '#888780',
    fontStyle: 'italic',
    marginTop: 2,
  },
  popupBody: {
    flexGrow: 0,
    flexShrink: 1,
  },
  popupBodyContent: {
    padding: 16,
    paddingBottom: 24,
  },
  definitionBox: {
    marginBottom: 16,
    paddingBottom: 12,
    borderBottomWidth: 0.5,
    borderBottomColor: '#D3D1C7',
  },
  definitionItem: {
    fontSize: 15,
    color: '#2C2C2A',
    lineHeight: 21,
    marginBottom: 4,
  },
  popupDescription: {
    fontSize: 14,
    color: '#444441',
    lineHeight: 20,
    marginBottom: 16,
  },
  sectionTitle: {
    fontSize: 11,
    fontWeight: '600',
    color: '#888780',
    letterSpacing: 0.5,
    textTransform: 'uppercase',
    marginBottom: 10,
  },
  evidenceRow: {
    paddingVertical: 10,
    borderBottomWidth: 0.5,
    borderBottomColor: '#D3D1C7',
  },
  evidenceLeft: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: 10,
  },
  evidenceIcon: {
    fontSize: 17,
    width: 22,
    textAlign: 'center',
    marginTop: 1,
  },
  evidenceText: {
    flex: 1,
    minWidth: 0,
  },
  evidenceTopLine: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    justifyContent: 'space-between',
    gap: 8,
  },
  evidenceSource: {
    flex: 1,
    minWidth: 0,
    fontSize: 13,
    lineHeight: 18,
    fontWeight: '700',
    color: '#2C2C2A',
  },
  qualityBadge: {
    maxWidth: 118,
    backgroundColor: '#F3F4F6',
    borderRadius: 999,
    paddingHorizontal: 7,
    paddingVertical: 3,
  },
  qualityBadgeStrong: {
    backgroundColor: '#E1F5EE',
  },
  qualityBadgeMedium: {
    backgroundColor: '#E0F2FE',
  },
  qualityBadgeComponent: {
    backgroundColor: '#F1EFE8',
  },
  qualityBadgeWeak: {
    backgroundColor: '#FEE2E2',
  },
  qualityBadgeText: {
    fontSize: 9,
    lineHeight: 12,
    fontWeight: '800',
    color: '#6B7280',
    textAlign: 'center',
  },
  qualityBadgeTextStrong: {
    color: '#0F6E56',
  },
  qualityBadgeTextMedium: {
    color: '#185FA5',
  },
  qualityBadgeTextComponent: {
    color: '#888780',
  },
  qualityBadgeTextWeak: {
    color: '#991B1B',
  },
  evidenceQuality: {
    fontSize: 12,
    lineHeight: 17,
    color: '#888780',
    marginTop: 2,
  },
  evidenceQualityStrong: {
    color: '#0F6E56',
    fontWeight: '700',
  },
  evidenceExplanation: {
    fontSize: 11,
    lineHeight: 16,
    color: '#6B7280',
    marginTop: 2,
  },
  evidenceLabel: {
    fontSize: 11,
    color: '#9CA3AF',
    marginTop: 2,
    lineHeight: 15,
  },
  evidenceError: {
    fontSize: 10,
    color: '#991B1B',
    marginTop: 3,
    lineHeight: 14,
  },
  noEvidence: {
    fontSize: 13,
    color: '#888780',
    fontStyle: 'italic',
    textAlign: 'center',
    paddingVertical: 16,
  },
  verifiedSummary: {
    marginTop: 12,
    paddingTop: 12,
    borderTopWidth: 0.5,
    borderTopColor: '#D3D1C7',
  },
  verifiedLabel: {
    fontSize: 12,
    color: '#888780',
  },
  verifiedValue: {
    fontSize: 12,
    lineHeight: 17,
    fontWeight: '600',
    color: '#185FA5',
    flexShrink: 1,
    flexWrap: 'wrap',
    marginTop: 4,
  },
  ratingBlock: {
    marginBottom: 14,
  },
  greyBox: {
    backgroundColor: '#F1EFE8',
    borderRadius: 10,
    padding: 12,
    marginBottom: 12,
  },
  greyTitle: {
    fontSize: 13,
    fontWeight: '700',
    color: '#5F5E5A',
    marginBottom: 4,
  },
  greyText: {
    fontSize: 12,
    lineHeight: 17,
    color: '#5F5E5A',
  },
  ratingNote: {
    fontSize: 12,
    lineHeight: 17,
    color: '#185FA5',
    marginBottom: 12,
  },
  ratingPos: {
    fontSize: 12,
    color: '#444441',
    marginBottom: 6,
  },
  ratingRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    gap: 8,
    paddingVertical: 4,
  },
  ratingSource: {
    flexShrink: 1,
    fontSize: 12,
    fontWeight: '600',
    color: '#2C2C2A',
  },
  ratingStateBox: {
    flexShrink: 1,
    alignItems: 'flex-end',
  },
  ratingState: {
    flexShrink: 1,
    fontSize: 12,
    color: '#888780',
    textAlign: 'right',
  },
  ratingDetail: {
    fontSize: 11,
    color: '#6B7280',
    textAlign: 'right',
    marginTop: 1,
  },
  detailsToggle: {
    paddingVertical: 8,
    marginBottom: 6,
  },
  detailsToggleText: {
    fontSize: 13,
    fontWeight: '600',
    color: '#185FA5',
  },
  ratingStateCounted: {
    color: '#0F6E56',
    fontWeight: '600',
  },
  closeBtn: {
    margin: 12,
    marginTop: 4,
    padding: 14,
    backgroundColor: '#F1EFE8',
    borderRadius: 10,
    alignItems: 'center',
  },
  closeBtnText: {
    fontSize: 15,
    fontWeight: '600',
    color: '#444441',
  },
});
