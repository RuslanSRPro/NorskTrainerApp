// supabase/functions/analyze-text/grammar-parser.ts
// Norsk Trainer — Grammar Parser v1.4 (+ isolatedMode, 06.08.2026)
//
// Responsibility:
//   1. Detect already-known multi-word expressions before single-word tokens.
//   2. Normalize common Norwegian expression forms:
//      - presens -> infinitiv at expression start: tar med -> ta med
//      - auxiliary + perfektum: har hatt det travelt -> ha det travelt
//      - reflexive pronouns: gleder meg til -> glede seg til
//   3. Return planned items with covered token ranges.
//
// Important:
//   Parser does not discover new expressions.
//   It only recognizes expressions already present in expressionDict.
//
// v1.2 CHANGES:
//   - "å" (infinitive marker) is now skipped entirely instead of becoming
//     its own lexeme_processing_item. It carries no independent lexical
//     meaning for a learner ("å ta" = "to take" — "å" is a pure
//     grammatical marker, same role as English "to" before an infinitive).
//     Previously "å ta" produced TWO separate items ("å" and "ta"), even
//     though "ta" already resolves to the same lexeme regardless of form
//     (tar/tok/tatt/å ta all map to one lexeme_id via resolve_surface_form).
//   - resolveSurfaceForm now receives context (previous/next raw token,
//     and whether the current token was directly preceded by "å") so that
//     genuinely POS-ambiguous words (e.g. "få" = verb "to get" vs
//     adjective "few") can be disambiguated by resolve_surface_form
//     instead of always defaulting to whichever source table happens to
//     be checked first. See resolve_surface_form SQL migration
//     (05_resolve_surface_form_context_disambiguation.sql) for the actual
//     disambiguation rules. Passing context here is backward compatible:
//     resolve_surface_form's new parameters all have defaults, so this
//     also works fine against the old RPC signature (context args are
//     simply ignored server-side until the RPC is updated).
//
// v1.4 CHANGES (06.08.2026):
//   - Added `options?.isolatedMode` to planItems(). When true, prevToken/
//     nextToken are forced to null for EVERY token, regardless of what
//     actually sits next to it in the raw text. Reason: comma-separated
//     word-list testing ("stor, liten, god, ...") was giving each word a
//     "context" consisting of an unrelated adjacent list entry — this is
//     not real grammar, but resolve_surface_form_contextual couldn't tell
//     the difference, so it never hit its own "no context → return ALL
//     POS candidates" branch and instead fell through to a low-confidence
//     single-guess fallback. Found on live data: "varm" (adjective "warm")
//     silently resolved to the verb "varme" ("to heat") because its list
//     neighbor "treg" looked like context. isolatedMode restores the
//     already-existing "return all candidates" behavior for this testing
//     style, without any SQL changes. The "å X" infinitive-marker check
//     stays active even in isolatedMode — writing "å ta" is a deliberate
//     signal from whoever built the word list, not accidental adjacency.

import {
  normalize,
  normalizeExpression,
  tokenize,
} from '../_shared/nlp/normalize.ts';
import { normalizeCompoundTokens } from '../_shared/nlp/morphology.ts';

const MAX_PHRASE_TOKENS = 8;

export type ExpressionRow = {
  id: string;
  lemma: string;
  display_form: string;
  normalized_key: string;
  pos: string;
  expression_subtype: string | null;
  token_len: number;
  legacy_lexeme_id?: string;
};

export type VerbMaps = {
  presensToInfinitiv: Map<string, string>;
  perfektumToInfinitiv: Map<string, string>;
};

export type SurfaceResolution = {
  lexeme_id: string | null;
  lemma: string;
  pos: string;
  form_type: string;
  grammatical_features: Record<string, unknown>;
  confidence: string;
  source: string;
};

export type PlannedItem = {
  raw_input: string;
  normalized_input: string;
  normalized_lemma: string;
  surface_form: string;
  pos: string | null;
  match_type: 'expression' | 'token';
  expression_id: string | null;
  token_start: number;
  token_end: number;
  expression_subtype?: string | null;
  resolved?: SurfaceResolution | null;
  match_strategy?:
    | 'exact_expression'
    | 'compound_normalized'
    | 'token'
    | 'candidate_generator'
    | 'lexeme360_network_candidate'
    // D10 27.10.2026: added by analyze-text after planning (word_list +
    // audit), see _shared/d10-surface-probe.ts
    | 'surface_as_lemma_probe';
  compound_normalized?: string | null;
  network_root_lemma?: string | null;
};

// Контекст, передаваемый в resolveSurfaceForm вместе с самим словом —
// нужен только для дизамбигуации POS-омонимов (см. шапку файла). Все поля
// опциональны: вызывающий код (analyze-text/index.ts) сам решает, что
// делать с ними при вызове RPC.
export type SurfaceFormContext = {
  prevToken?: string | null;
  nextToken?: string | null;
  precededByInfinitiveMarker?: boolean;
};

export type ResolveSurfaceFormFn = (
  surfaceForm: string,
  context?: SurfaceFormContext,
) => Promise<SurfaceResolution[]>;

// ДОБАВЛЕНО (06.08.2026): опции planItems(). Сейчас единственная опция —
// isolatedMode (см. шапку файла).
export type PlanItemsOptions = {
  isolatedMode?: boolean;
};

// C-1123-49 (26.11.2026): sentence boundaries survive tokenizing. tokenize() drops punctuation, so an expression was
// matched across a full stop ("Det kan du ta. Med tiden blir det bedre." -> "ta med") and the neighbours used for the
// part of speech came from the next sentence. Returns the indexes (in tokenize(text)) of the last token of each
// sentence ending in . ! ? - the token list itself is exactly tokenize(text).
const ONE_LETTER_WORDS = new Set(['i', 'ø', 'å']);

export function sentenceEndTokens(text: string): Set<number> {
  const MARK = '\u0001';
  const parts = tokenize(String(text || '').replace(/[.!?]+/g, ` ${MARK} `));
  const ends = new Set<number>();
  let n = 0;
  for (const part of parts) {
    if (part === MARK) { if (n > 0) ends.add(n - 1); } else n++;
  }
  return ends;
}

function markCovered(covered: Set<number>, start: number, end: number) {
  for (let i = start; i <= end; i++) {
    covered.add(i);
  }
}

export function findKnownExpression(
  tokensRaw: string[],
  tokensNorm: string[],
  start: number,
  expressionDict: Map<string, ExpressionRow>,
  verbMaps: VerbMaps,
): {
  expr: ExpressionRow;
  rawSurface: string;
  normalizedKey: string;
  end: number;
  matchStrategy: 'exact_expression' | 'compound_normalized';
  compoundNormalized: string | null;
} | null {
  const maxLen = Math.min(
    MAX_PHRASE_TOKENS,
    tokensRaw.length - start,
  );

  for (let len = maxLen; len >= 2; len--) {
    const rawSlice = tokensRaw.slice(start, start + len);
    const normSlice = tokensNorm.slice(start, start + len);

    const rawSurface = rawSlice.join(' ');
    const normKey = normalizeExpression(rawSurface);

    const exact = expressionDict.get(normKey) ?? expressionDict.get(normKey.replace(/\|/g, '/')) ??
      expressionDict.get(normKey.replace(/\//g, '|'));

    if (exact?.pos === 'expression') {
      console.log('[PARSER EXPRESSION EXACT]', {
        rawSurface,
        normKey,
        lemma: exact.lemma,
        id: exact.id,
      });

      return {
        expr: exact,
        rawSurface,
        normalizedKey: exact.normalized_key || normKey,
        end: start + len - 1,
        matchStrategy: 'exact_expression',
        compoundNormalized: null,
      };
    }

    const normalizedTokens = normalizeCompoundTokens(
      normSlice,
      verbMaps.presensToInfinitiv,
      verbMaps.perfektumToInfinitiv,
    );

    const compoundKey = normalizeExpression(normalizedTokens.join(' '));
    const compound = expressionDict.get(compoundKey);

    if (compound?.pos === 'expression') {
      console.log('[PARSER EXPRESSION COMPOUND]', {
        rawSurface,
        normKey,
        compoundKey,
        lemma: compound.lemma,
        id: compound.id,
      });

      return {
        expr: compound,
        rawSurface,
        normalizedKey: compound.normalized_key || compoundKey,
        end: start + len - 1,
        matchStrategy: 'compound_normalized',
        compoundNormalized: compoundKey,
      };
    }
  }

  return null;
}


// ============================================================================
// FINAL CONTEXTUAL DISAMBIGUATION (v1.4)
//
// RPC остаётся главным resolver'ом. Этот слой только выбирает среди уже
// найденных реальных лексем и исправляет три подтверждённых класса ошибок:
//
//   nå   : adverb "сейчас" vs verb "достигать"
//   sitt : possessive pronoun (lemma sin) vs imperative verb sitte
//   han/hun/... : старые lexemes с pos='unknown' нормализуются в pronoun
//
// Если нужного варианта нет в массиве, функция не создаёт его сама.
// ============================================================================

const PERSONAL_PRONOUN_SURFACES = new Set([
  'jeg', 'du', 'han', 'hun', 'hen', 'vi', 'dere', 'de',
  'meg', 'deg', 'ham', 'henne', 'oss', 'dem',
  'den', 'det', 'seg',
]);

const MODAL_OR_AUXILIARY_TOKENS = new Set([
  'vil', 'ville', 'skal', 'skulle', 'kan', 'kunne',
  'må', 'måtte', 'bør', 'burde',
]);

const SITT_VERB_FOLLOWERS = new Set([
  'ned', 'stille', 'rolig', 'fast',
]);

function normalizedToken(value: string | null | undefined): string {
  return normalizeExpression(value ?? '');
}

function normalizeKnownPronounResolution(
  surface: string,
  resolution: SurfaceResolution,
): SurfaceResolution {
  if (
    PERSONAL_PRONOUN_SURFACES.has(surface) &&
    String(resolution.pos ?? '').toLowerCase() === 'unknown'
  ) {
    return {
      ...resolution,
      pos: 'pronoun',
      grammatical_features: {
        ...(resolution.grammatical_features ?? {}),
        pos_override: 'known_pronoun_surface',
      },
      confidence:
        resolution.confidence === 'low' ? 'high' : resolution.confidence,
    };
  }

  return resolution;
}

function selectContextualResolutions(
  rawSurface: string,
  resolutions: SurfaceResolution[],
  context: SurfaceFormContext,
): SurfaceResolution[] {
  const surface = normalizedToken(rawSurface);
  const prev = normalizedToken(context.prevToken);
  const next = normalizedToken(context.nextToken);

  const normalizedResolutions = resolutions.map((resolution) =>
    normalizeKnownPronounResolution(surface, resolution)
  );

  // C-1123-49: a single word / word list (no neighbours, no "å" before it) keeps every part of speech - the nå / sitt
  // rules below are sentence rules (was: alone "nå" -> only the adverb, "sitt" -> only the pronoun)
  if (!context.prevToken && !context.nextToken && context.precededByInfinitiveMarker !== true) {
    return normalizedResolutions;
  }

  if (surface === 'nå') {
    const verbCandidates = normalizedResolutions.filter(
      (row) => String(row.pos ?? '').toLowerCase() === 'verb',
    );
    const adverbCandidates = normalizedResolutions.filter(
      (row) => String(row.pos ?? '').toLowerCase() === 'adverb',
    );

    const explicitInfinitive =
      context.precededByInfinitiveMarker === true;

    // Типичный глагольный контекст: "å nå målet", "kan nå målet".
    // Для modal + nå требуем следующий токен: без объекта/продолжения
    // не делаем жёсткий выбор в пользу глагола.
    const likelyVerb =
      explicitInfinitive ||
      (MODAL_OR_AUXILIARY_TOKENS.has(prev) && Boolean(next));

    if (likelyVerb && verbCandidates.length > 0) {
      return verbCandidates;
    }

    // Во всех остальных контекстах, включая конец предложения
    // "... virker bra nå", предпочитаем наречие.
    if (adverbCandidates.length > 0) {
      return adverbCandidates;
    }

    return verbCandidates.length > 0
      ? verbCandidates
      : normalizedResolutions;
  }

  if (['sin', 'sitt', 'sine'].includes(surface)) {
    const pronounCandidates = normalizedResolutions.filter(
      (row) =>
        String(row.pos ?? '').toLowerCase() === 'pronoun' ||
        normalizeExpression(row.lemma) === 'sin',
    );

    const verbCandidates = normalizedResolutions.filter(
      (row) =>
        String(row.pos ?? '').toLowerCase() === 'verb' &&
        normalizeExpression(row.lemma) === 'sitte',
    );

    // "sitt ned", "sitt stille" — imperative sitte.
    const likelyImperativeVerb =
      surface === 'sitt' &&
      (
        SITT_VERB_FOLLOWERS.has(next) ||
        (!prev && Boolean(next))
      );

    if (likelyImperativeVerb && verbCandidates.length > 0) {
      return verbCandidates;
    }

    // В остальных случаях sin/sitt/sine — притяжательное местоимение.
    // Это покрывает "målet sitt", "boken sin", "barna sine".
    if (pronounCandidates.length > 0) {
      return pronounCandidates;
    }

    // Если pronoun-лексемы в БД пока нет, лучше не записывать заведомо
    // неверную sitte-лексему в притяжательном контексте.
    if (verbCandidates.length > 0 && !likelyImperativeVerb) {
      return [];
    }
  }

  return normalizedResolutions;
}

// M305. Only after the original dictionary lookup misses. Use the contextual
// V2 result already obtained for this token. Never rewrite the other words.
const OBJECT_PRONOUNS = new Set(['meg','deg','ham','henne','den','det','oss','dere','dem']);

function matchResolvedHead(
  tokens: string[], start: number, stop: number,
  dict: Map<string, ExpressionRow>, rows: SurfaceResolution[],
): ReturnType<typeof findKnownExpression> {
  if (rows.length !== 1 || start >= stop) return null;
  const row = rows[0];
  const features = row.grammatical_features;
  if (!row.lexeme_id || row.pos !== 'verb' || features?.resolver !== 'resolve_surface_form_v2' ||
      Number(features.v2_candidate_count) !== 1 ||
      !Array.isArray(features.v2_form_types) || !features.v2_form_types.some(t => t && t !== 'base')) return null;
  const lemma = normalizeExpression(row.lemma);
  if (!lemma || lemma.includes(' ') || lemma === normalizeExpression(tokens[start])) return null;

  const limit = Math.min(stop, start + MAX_PHRASE_TOKENS - 1);
  for (let end = limit; end > start; end--) {
    const tail = tokens.slice(start + 1, end + 1);
    const key = normalizeExpression([lemma, ...tail].join(' '));
    const expr = dict.get(key);
    if (expr?.pos !== 'expression') continue;

    // A registered short idiom can overlap a separated particle verb.
    // Preserve the tokens for later analysis instead of guessing either sense.
    if (end === start + 1 && end < stop && OBJECT_PRONOUNS.has(normalizeExpression(tail[0])) &&
        dict.has(normalizeExpression(lemma + ' ' + tokens[end + 1]))) return null;

    return {
      expr, rawSurface: tokens.slice(start, end + 1).join(' '),
      normalizedKey: expr.normalized_key || key, end,
      matchStrategy: 'compound_normalized', compoundNormalized: key,
    };
  }
  return null;
}

export async function planItems(
  text: string,
  expressionDict: Map<string, ExpressionRow>,
  verbMaps: VerbMaps,
  resolveSurfaceForm: ResolveSurfaceFormFn,
  options?: PlanItemsOptions,
): Promise<PlannedItem[]> {
  const isolatedMode = options?.isolatedMode === true;

  const tokensRaw = tokenize(text);
  const tokensNorm = tokensRaw.map((t) => normalizeExpression(t));
  const sentenceEnds = sentenceEndTokens(text);

  const covered = new Set<number>();
  const items: PlannedItem[] = [];

  function recordExpression(index: number, expressionMatch: NonNullable<ReturnType<typeof findKnownExpression>>) {
    const expr = expressionMatch.expr;

    items.push({
      raw_input: expressionMatch.rawSurface,
      normalized_input: expressionMatch.normalizedKey,
      normalized_lemma: expressionMatch.normalizedKey,
      surface_form: expressionMatch.rawSurface,
      pos: 'expression',
      match_type: 'expression',
      // Legacy-only lexemes have no expression_catalog identity. Preserve
      // recognition without passing a lexeme UUID as an expression UUID.
      expression_id: expr.legacy_lexeme_id ? null : expr.id,
      token_start: index,
      token_end: expressionMatch.end,
      expression_subtype: expr.expression_subtype,
      resolved: expr.legacy_lexeme_id ? {
        lexeme_id: expr.legacy_lexeme_id,
        lemma: expr.lemma,
        pos: 'expression',
        form_type: 'expression',
        grammatical_features: {resolver:'legacy_expression_lexeme'},
        confidence: 'high',
        source: 'legacy_expression_lexeme',
      } : null,
      match_strategy: expressionMatch.matchStrategy,
      compound_normalized: expressionMatch.compoundNormalized,
      network_root_lemma: null,
    });

    markCovered(covered, index, expressionMatch.end);
  }

  for (let index = 0; index < tokensRaw.length; index++) {
    if (covered.has(index)) continue;

    // C-1123-49: an expression ends at the end of its sentence
    let sentenceStop = tokensRaw.length - 1;
    for (let k = index; k < tokensRaw.length; k++) if (sentenceEnds.has(k)) { sentenceStop = k; break; }
    const expressionMatch = findKnownExpression(
      tokensRaw.slice(0, sentenceStop + 1),
      tokensNorm.slice(0, sentenceStop + 1),
      index,
      expressionDict,
      verbMaps,
    );

    if (expressionMatch) {
      recordExpression(index, expressionMatch);
      continue;
    }

    const rawSurface = tokensRaw[index];
    const normalized = normalize(rawSurface);

    // C-1123-49: one-letter words are words too ("i" preposition, "ø" island; "å" is handled below). Was: every token
    // shorter than 2 letters dropped, so "Jeg er i Oslo." lost "i" (no card, no candidate "være i").
    if (!normalized || (normalized.length < 2 && !ONE_LETTER_WORDS.has(normalized))) {
      covered.add(index);
      continue;
    }

    // ФИКС (v1.2): "å" — инфинитивная частица (аналог англ. "to" перед
    // глаголом: "to take" = "å ta"). У неё нет самостоятельного словарного
    // значения для изучающего язык — это чисто грамматический маркер.
    // Раньше "å" проходила через resolveSurfaceForm и создавала
    // собственный lexeme_processing_item наравне с полноценными словами —
    // например, "å ta" разбивался на ДВЕ отдельные карточки ("å" и "ta"),
    // хотя "ta" и так уже полноценная лексема сама по себе (формы
    // tar/tok/tatt резолвятся в ту же lexeme_id через resolve_surface_form
    // / lexeme_form_variants).
    //
    // Намеренно НЕ пытаемся здесь склеивать "å" + следующий глагол в один
    // item — это не нужно: инфинитивная форма и так резолвится в общую
    // lexeme_id вместе с другими формами того же глагола. Пропуск "å"
    // сам по себе достаточен.
    if (normalizeExpression(rawSurface) === 'å') {
      covered.add(index);
      continue;
    }

    // ФИКС (v1.3): передаём контекст (соседние сырые токены + признак
    // "перед этим словом стояла å") в resolveSurfaceForm. RPC использует
    // контекст ТОЛЬКО когда для слова находится больше одного варианта
    // части речи одновременно. Если контекста нет вообще (единственное
    // слово — token_start/token_end единственное во всём тексте, соседей
    // не существует) — RPC вернёт ВСЕ найденные варианты сразу, не
    // угадывая между ними; если контекст есть — вернёт один вариант,
    // выбранный по правилам (см. resolve_surface_form SQL).
    //
    // ФИКС (v1.4, isolatedMode): в режиме "список слов" соседи по списку —
    // не настоящий грамматический контекст, обнуляем оба явно. "å X"
    // остаётся живым сигналом даже здесь — это не соседство, а то, что
    // сам список явно написал перед словом инфинитивную частицу.
    // C-1123-49: a neighbour of another sentence is no context
    const prevTokenRaw = isolatedMode || sentenceEnds.has(index - 1)
      ? null
      : (index > 0 ? tokensRaw[index - 1] : null);
    const nextTokenRaw = isolatedMode || sentenceEnds.has(index)
      ? null
      : (index < tokensRaw.length - 1 ? tokensRaw[index + 1] : null);
    const precededByInfinitiveMarker =
      index > 0 && normalizeExpression(tokensRaw[index - 1]) === 'å';

    const resolutionContext: SurfaceFormContext = {
      prevToken: prevTokenRaw,
      nextToken: nextTokenRaw,
      precededByInfinitiveMarker,
    };

    const rawResolutions = await resolveSurfaceForm(
      rawSurface,
      resolutionContext,
    );

    const resolutions = selectContextualResolutions(
      rawSurface,
      rawResolutions,
      resolutionContext,
    );

    const byHead = matchResolvedHead(tokensRaw, index, sentenceStop, expressionDict, resolutions);
    if (byHead) {
      recordExpression(index, byHead);
      continue;
    }

    // ФИКС (v1.3): resolveSurfaceForm теперь возвращает МАССИВ вариантов,
    // а не один. Для слова внутри текста (есть соседние токены) RPC уже
    // дизамбигуирует через контекстные правила и обычно вернёт ровно один
    // вариант. Но если контекста нет вообще (анализ отдельного слова, а не
    // предложения — прежде всего актуально для функции "разбор одного
    // слова", если она вызывает planItems на тексте из одного токена, или
    // теперь — для isolatedMode) — RPC намеренно возвращает ВСЕ найденные
    // варианты части речи разом (например, для "få" — и глагол, и
    // прилагательное), не угадывая между ними. В этом случае создаём
    // отдельный lexeme_processing_item на каждый вариант, а не один
    // произвольно выбранный.
    if (resolutions.length === 0) {
      // GRAMMAR GRAPH HOOK (future): the word has no candidate in the
      // database (resolve_surface_form_v2 found neither a V2 form nor a
      // lexeme). When the grammar graph is enabled, run its morphology rules
      // here to propose lemma + POS for the unknown word before the token
      // item is created. Known words never reach this branch: their forms
      // keep coming from resolve_surface_form_v2.
      items.push({
        raw_input: rawSurface,
        normalized_input: normalized,
        normalized_lemma: normalized,
        surface_form: rawSurface,
        pos: null,
        match_type: 'token',
        expression_id: null,
        token_start: index,
        token_end: index,
        resolved: null,
        match_strategy: 'token',
        compound_normalized: null,
        network_root_lemma: null,
      });
    } else {
      for (const resolved of resolutions) {
        items.push({
          raw_input: rawSurface,
          normalized_input: normalized,
          normalized_lemma: resolved.lemma,
          surface_form: rawSurface,
          pos: resolved.pos,
          match_type: 'token',
          expression_id: null,
          token_start: index,
          token_end: index,
          resolved,
          match_strategy: 'token',
          compound_normalized: null,
          network_root_lemma: null,
        });
      }
    }

    covered.add(index);
  }

  return items.sort((a, b) => a.token_start - b.token_start);
}
