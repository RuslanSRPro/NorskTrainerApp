import { withoutDownloadTimes } from '../_shared/lexin-ai-translation-carry.ts';   // C-1217-06
import { addressCode, type DefinitionGroup } from '../_shared/ordbokene-expression-groups.ts';
import { expressionUsageEvidence } from '../_shared/expression-source-usage.ts';
import { QUALITY_VERSION } from './pos-sense-guard.ts';
import { lexinLemmaKey } from '../_shared/lexin-lemma.ts';
import { unitSpellings } from '../_shared/expression-variants.ts';
// C-1201-07: approximate path of an expression without whole-unit confirmation
import { UNCONFIRMED_EXPRESSION_RULE } from './main-sense-rules.ts';
// C-1211-01: the approved context compared by content (a verdict read back from jsonb has its keys in another order)
import { sameJson } from '../_shared/canonical-json.ts';
// C-1216-10: an explanation without the cross-references NAOB keeps in its text («…; jf. X»)
import { naobOwnText } from '../_shared/naob-own-text.ts';

const norm = (s: unknown) => String(s ?? '').normalize('NFC').trim().toLowerCase()
  .replace(/[\[\]]/g, '').replace(/\|/g, '/').replace(/\s*\/\s*/g, '/').replace(/\s+/g, ' ');
// Expand explicit slash alternatives within a token, never infer synonyms or other senses.
// C-1206-05 (D70 revised, X2): one reading of the notation for every identity comparison - unitSpellings (shared, the
// same rule as the database identity): optional parts in parentheses (also a separate word «gå (under) seil»),
// alternatives [a|b] and a/b. Unchanged: EVERY spelling of the card must be among the spellings of the source (directed:
// the card «holde til gode (med)» needs a source with both). A notation over the limit is no match, with its reason.
export function naobExpressionMatch(form: unknown, lemma: unknown): { match: boolean; reason?: string } {
  const source = unitSpellings(form);
  const target = unitSpellings(lemma);
  if (!target.spellings.length || !source.spellings.length) return { match: false, reason: 'empty' };
  if (!target.complete || !source.complete) return { match: false, reason: 'variant_limit' };
  const have = new Set(source.spellings);
  return target.spellings.every((t) => have.has(t)) ? { match: true } : { match: false };
}

export function sameNaobExpression(form: unknown, lemma: unknown): boolean {
  return naobExpressionMatch(form, lemma).match;
}
export const EXPRESSION_REVIEW_VERSION = 'd10_expression_review_v2';
export const EXPRESSION_SEMANTIC_REVIEW_VERSION = 'd10_expression_quality_v5';
export const NO_DEFINITION_STATUS = 'ai_reviewed_no_definition';
export const NO_DEFINITION_CONSTRAINT = 'No dictionary explanation exists for this expression (no_definition). ' +
  'Use only its well-known, standard meaning as a fixed Norwegian expression; if unsure, return empty fields.';

// C-1116-20 (G2, decided 16.11.2026): the expression's own senses from the Lexin / Wiktionary records of its
// verification (C-1116-19). A Lexin entry of the whole expression -> "lexin:<entry id>"; a Lexin idiom inside
// another entry has no id: its address is the parent entry + idiom text + gloss, and its reference in this context
// is "lexin-idiom:<parent>:<n>" (n = order of that parent's idioms here; diagnostics, never a permanent identity).
// C-1117-02: a short stable code of an idiom's composite address (idiom text + gloss) - the AI's reference no longer
// depends on the order of the idioms in the answer; the binding itself is the composite address (record)
export { addressCode };

// C-1117-02: records of a source are used only when that source's own check confirmed the unit (done, found);
// Wiktionary records only when the Norwegian domain gave the result (its page is the one the records come from)
export function sourceConfirmed(evidence: any, source: string): boolean {
  const e = evidence?.[source];
  if (e?.status !== 'done' || e?.found !== true) return false;
  if (source === 'Wiktionary') return /\(no\. domain\)/.test(String(e?.evidence?.evidence_label ?? ''));
  return true;
}

// C-1117-03: 12 (was 6) - a cut becomes rare; when it happens the card is listed in the problem report
export const EXPRESSION_SENSES_MAX = 12;

type OwnSense = { ref: string; source: string; definition: string; examples: string[]; record: Record<string, unknown>; has_uk?: boolean };
export function expressionSourceSenses(evidence: any, lemma: string): Array<OwnSense> & { total?: number; hints?: OwnSense[] } {
  const key = lexinLemmaKey(lemma);
  const out: Array<OwnSense> & { total?: number } = [];
  for (const source of ['Lexin', 'Wiktionary']) {
    if (!sourceConfirmed(evidence, source)) continue;
    const senses = evidence?.[source]?.evidence?.senses;
    if (!Array.isArray(senses)) continue;
    for (const s of senses) {
      // R6 (27.11.2026): a Lexin entry of the whole unit whose own explanation is only Ukrainian (Ukr-def) is a record
      // with a definition too (as for words, sourceSensesText); before, it was dropped and the unit stayed "≈"
      const nbDefinition = String(s?.definition ?? '').trim();
      const ukDefinition = String(s?.definition_uk ?? '').trim();
      const definition = nbDefinition || (s?.kind === 'entry' && ukDefinition ? `uk: ${ukDefinition}` : '');
      if (!definition || !s?.entry_id) continue;
      if (s.kind === 'idiom' && s.address && lexinLemmaKey(s.address.idiom_text) === key) {
        const parent = String(s.address.parent_entry_id);
        out.push({ ref: `lexin-idiom:${parent}:${addressCode(`${s.address.idiom_text}|${s.address.gloss}`)}`, source, definition, examples: [],
          has_uk: Boolean(String(s?.translation_uk ?? '').trim()),
          record: { provider: source, kind: 'idiom', parent_entry_id: parent, idiom_text: s.address.idiom_text,
            gloss: s.address.gloss, position: s.address.position ?? null } });
      } else if (s.kind === 'entry' && lexinLemmaKey(s.lemma) === key) {
        const ref = source === 'Lexin' ? `lexin:${s.sense_id ?? s.entry_id}` : `wiktionary:${s.pos ?? 'x'}:${s.sense_no}`;
        out.push({ ref, source, definition, examples: Array.isArray(s.examples) ? s.examples.slice(0, 3) : [],
          has_uk: Boolean(String(s?.translation_uk ?? '').trim()),
          record: { provider: source, kind: 'entry', entry_id: String(s.entry_id), sense_id: s.sense_id ?? null,
            sense_no: s.sense_no ?? null } });
      }
    }
  }
  // C-1206-05 (X1, decided 06.12.2026): ONE basis - the records of the first tier that has any: Lexin with a Ukrainian
  // translation -> Wiktionary -> Lexin without one (the order of the word rule R7). The other records are hints (kept
  // with their source and address, returned in .hints): they add no sense and never a second translation.
  const lexinUk = out.filter((s) => s.source === 'Lexin' && s.has_uk);
  const wikt = out.filter((s) => s.source === 'Wiktionary');
  const lexinNoUk = out.filter((s) => s.source === 'Lexin' && !s.has_uk);
  const basis = lexinUk.length ? lexinUk : wikt.length ? wikt : lexinNoUk;
  const hints = out.filter((s) => !basis.includes(s));
  // C-1117-02: the list is limited for the request size; the rest is reported, never silently dropped
  const limited = basis.slice(0, EXPRESSION_SENSES_MAX) as typeof out & { hints?: typeof out };
  limited.total = basis.length;
  limited.hints = hints.slice(0, EXPRESSION_SENSES_MAX);
  return limited;
}

// C-1119-03: whether the worker should read NAOB explanations of this expression from other articles: the catalog
// record has no explanation of its own (no Ordbokene preview, no direct NAOB gloss of exactly this expression).
export function needsNaobReferenceGlosses(row: any): boolean {
  const raw = row?.raw_sources ?? {};
  if (typeof raw.definition_preview === 'string' && raw.definition_preview.trim()) return false;
  const glosses = Array.isArray(raw.glosses) ? raw.glosses : [];
  return !glosses.some((g: any) => g?.type === 'direct' && sameNaobExpression(g.naob_form, row?.lemma) &&
    typeof g.gloss === 'string' && naobOwnText(g.gloss) && !/^\s*se\s/i.test(g.gloss));
}

// C-1119-03: the usable explanations among row.naob_reference_glosses (rows of naob_expression_glosses:
// naob_slug, anchor_id, expression_lemma, gloss_text, gloss_type, context_label): direct, exactly this expression,
// not itself a «se …» reference, duplicates once; unlabelled first; at most 4.
export function naobExpressionReferences(row: any): Array<{ source_form: string; target_form: string }> {
  const raw = Array.isArray(row?.raw_sources?.glosses) ? row.raw_sources.glosses : [];
  const cached = Array.isArray(row?.naob_reference_glosses) ? row.naob_reference_glosses : [];
  const out: Array<{ source_form: string; target_form: string }> = [];
  for (const g of [...raw, ...cached]) {
    const source = g.naob_form ?? g.expression_lemma;
    const text = String(g.gloss ?? g.gloss_text ?? '').trim();
    const target = text.match(/^se\s+(.+?)\s*$/iu)?.[1];
    if (!target || !sameNaobExpression(source, row?.lemma) || !/[\s/]/u.test(target)) continue;
    if (!out.some(r => norm(r.target_form) === norm(target))) out.push({ source_form: source, target_form: target });
  }
  return out.slice(0, 4);
}

// C-1216-11: an article that only compares («styre kurs»: «jf. kurs») names the word whose article explains this expression
// («styre/ligge kurs» in kurs_2). The text has no homograph number, so the numbered addresses are read too. Only single
// words; naobReferenceDefinitions still takes nothing but exactly this expression.
export function comparedArticleSlugs(row: any): string[] {
  const list = [...(Array.isArray(row?.raw_sources?.glosses) ? row.raw_sources.glosses : []),
    ...(Array.isArray(row?.naob_reference_glosses) ? row.naob_reference_glosses : [])];
  const words = new Set<string>();
  for (const g of list) {
    const text = String(g?.gloss ?? g?.gloss_text ?? '').trim();
    if (!text || naobOwnText(text) || !sameNaobExpression(g.naob_form ?? g.expression_lemma, row?.lemma)) continue;
    for (const part of text.replace(/^(?:jf\.?|jamfør|se)\s+(?:også\s+)?/iu, '').split(/[,;]/)) {
      const word = part.trim().toLowerCase();
      if (/^[\p{L}-]+$/u.test(word)) words.add(word);
    }
  }
  return [...words].slice(0, 3).flatMap((w) => [w, `${w}_1`, `${w}_2`, `${w}_3`, `${w}_4`]);
}

export function naobReferenceDefinitions(row: any): Array<{ slug: string; anchor_id: string | null; gloss: string; context: string | null; source_text?: string }> {
  const list = Array.isArray(row?.naob_reference_glosses) ? row.naob_reference_glosses : [];
  const seen = new Set<string>();
  const out: Array<{ slug: string; anchor_id: string | null; gloss: string; context: string | null; source_text?: string }> = [];
  for (const g of list) {
    const source_text = typeof g?.gloss_text === 'string' ? g.gloss_text.trim() : '';
    const gloss = naobOwnText(source_text);
    const exact = sameNaobExpression(g.expression_lemma, row?.lemma);
    const viaReference = naobExpressionReferences(row).some(ref =>
      g.resolved_reference?.target_form === ref.target_form &&
      g.resolved_reference?.source_form === ref.source_form &&
      sameNaobExpression(g.expression_lemma, ref.target_form));
    if (g?.gloss_type !== 'direct' || !gloss || /^se\s/i.test(gloss) || (!exact && !viaReference) ||
        typeof g.naob_slug !== 'string' || !g.naob_slug.trim() || seen.has(norm(gloss))) continue;
    seen.add(norm(gloss));
    out.push({ slug: g.naob_slug, anchor_id: g.anchor_id ?? null, gloss, ...(gloss !== source_text ? { source_text } : {}),
      context: typeof g.context_label === 'string' && g.context_label.trim() ? g.context_label.trim() : null });
  }
  return out.sort((a, b) => Number(!!a.context) - Number(!!b.context)).slice(0, 4);
}

// R4: the sense records of the explanations, the same text once (first place kept). The reference is stable while the
// text is: provider + its own key (Ordbokene article, NAOB slug) + a code of the explanation text; the address says
// where it is (article position / candidate record / NAOB anchor). An edited explanation is a new sense.
export function definitionSenses(records: Array<{ definition: string; provider: string; address: Record<string, unknown>; usage: string | null; source_text?: string }>) {
  const seen = new Set<string>();
  const out: Array<{ ref: string; source: string; definition: string; examples: string[]; address: Record<string, unknown>; usage?: string }> = [];
  for (const r of records) {
    const key = norm(r.definition);
    if (!key || seen.has(key)) continue;
    seen.add(key);
    const owner = r.provider === 'NAOB' ? String(r.address.slug ?? 'x') : String(r.address.article_id ?? 'x');
    out.push({ ref: `${r.provider === 'NAOB' ? 'naob' : 'ordbokene'}:${owner}:${addressCode(r.source_text ? norm(r.source_text) : key)}`, source: r.provider,   // C-1216-10: the address stays that of the stored text
      definition: r.definition, examples: [], address: r.address, ...(r.usage ? { usage: r.usage } : {}) });
  }
  return out.slice(0, EXPRESSION_SENSES_MAX);
}

// Only definitions belonging to this catalog entry; never the parent word's preview.
export function expressionContext(input: any): string {
  // C-1216-10: the synonym hints are NAOB texts as well
  const row = Array.isArray(input?.naob_synonym_roots) ? { ...input, naob_synonym_roots: input.naob_synonym_roots.map((r: any) =>
    typeof r?.gloss === 'string' ? { ...r, gloss: naobOwnText(r.gloss) || null } : r) } : input;
  const raw = row.ordbokene_snapshot && !(row.ordbokene_snapshot.groups?.length && row.raw_sources?.source === 'NAOB')
    ? {} : row.raw_sources ?? {};
  const evidence = row.verification_evidence ?? {};
  const definitions: string[] = [];
  const sources: Record<string, unknown>[] = [];
  const examples: string[] = [];
  // R4 (27.11.2026): every Ordbokene / NAOB explanation is also a sense record with its address, in the order of the
  // sources (Ordbokene article order first, then NAOB in its page order). Two or more distinct explanations -> the
  // expression has senses: the main sense is the first ordinary one (a restrictive NAOB label is skipped), each
  // translation names the sense it renders, and G7 checks an old translation against it. One explanation: unchanged.
  const records: Array<{ definition: string; provider: string; address: Record<string, unknown>; usage: string | null; source_text?: string }> = [];
  const define = (definition: string, provider: string, address: Record<string, unknown>, usage: string | null = null, source_text = definition) => {
    definitions.push(definition); records.push({ definition, provider, address, usage, ...(source_text !== definition ? { source_text } : {}) });
  };
  let groups: DefinitionGroup[] = [];
  const ob = evidence.Ordbokene;
  const article = String(ob?.article_id ?? ob?.evidence?.article_id ?? ob?.evidence?.raw_preview?.article_id ?? '');
  if (row.ordbokene_snapshot && ob?.status === 'done' && ob?.whole_unit_match === true &&
      String(row.ordbokene_snapshot.article_id) === article) {
    groups = row.ordbokene_snapshot.groups ?? [];
    if (groups.length) {
      for (const g of groups) define(g.glosses.join('; '), 'Ordbokene',
        { provider: 'Ordbokene', dictionary: 'bm', article_id: article, path: g.path });
      // Do not offer other sections' examples as undifferentiated evidence.
      if (groups.length === 1) examples.push(...groups[0].examples);
    } else {
      (row.ordbokene_snapshot.definitions as string[]).forEach((d, i) => define(d, 'Ordbokene',
        { provider: 'Ordbokene', dictionary: 'bm', article_id: article, position: i + 1 }));
      examples.push(...row.ordbokene_snapshot.examples);
    }
    sources.push({ provider: 'Ordbokene', dictionary: 'bm', article_id: article,
      snapshot: row.ordbokene_snapshot.snapshot });
  }

  if (raw.source === 'Ordbokene' && raw.source_type === 'sub_article' &&
      ob?.status === 'done' && ob?.whole_unit_match === true && /^\d+$/.test(article) &&
      article === String(raw.article_id) && String(raw.dictionary_code).toLowerCase() === 'bm' &&
      typeof raw.definition_preview === 'string' && raw.definition_preview.trim()) {
    define(raw.definition_preview.trim(), 'Ordbokene', { provider: 'Ordbokene', dictionary: 'bm', article_id: article, kind: 'sub_article' });
    sources.push({ provider: 'Ordbokene', dictionary: 'bm', article_id: article });
    examples.push(...(Array.isArray(raw.examples) ? raw.examples : []).filter((x: unknown) => typeof x === 'string' && x.trim()));
  }
  // Bound candidate content is independent of the catalog's original raw_sources owner.
  if (ob?.status === 'done' && ob?.whole_unit_match === true && /^\d+$/.test(article)) {
    for (const record of Array.isArray(row.ordbokene_own_records) ? row.ordbokene_own_records : []) {
      if (String(record.candidate_article_id) !== article ||
          String(record.candidate_dictionary_code).toLowerCase() !== 'bm' ||
          !sameNaobExpression(record.lemma, row.lemma) ||
          typeof record.definition_preview !== 'string' || !record.definition_preview.trim()) continue;
      define(record.definition_preview.trim(), 'Ordbokene', { provider: 'Ordbokene', dictionary: 'bm', article_id: article,
        parent_article_id: String(record.parent_article_id), candidate_id: record.id });
      sources.push({ provider: 'Ordbokene', dictionary: 'bm', article_id: article,
        parent_article_id: String(record.parent_article_id), candidate_id: record.id,
        extracted_at: record.updated_at });
      examples.push(...(Array.isArray(record.examples) ? record.examples : [])
        .filter((x: unknown) => typeof x === 'string' && x.trim()));
    }
  }
  const naob = evidence.NAOB;
  // C-1119-03 (agreed 19.11.2026): the unit is confirmed by NAOB itself or by Ordbokene as a whole unit. NAOB's own
  // explanation of exactly this expression (naob_form = lemma) is then usable even when NAOB's verification only
  // found a candidate («vare og rekke»: Ordbokene confirms it, NAOB explains it «vare lenge», AI got no basis).
  const unitConfirmed = (naob?.status === 'done' && naob?.whole_unit_match === true) ||
    (ob?.status === 'done' && ob?.whole_unit_match === true);
  if (raw.source === 'NAOB' && raw.source_type === 'uttrykk' && unitConfirmed && Array.isArray(raw.glosses)) {
    for (const g of raw.glosses) {
      if (g?.type !== 'direct' || !sameNaobExpression(g.naob_form, row.lemma) ||
          typeof g.gloss !== 'string' || !g.gloss.trim() || typeof g.slug !== 'string' || !g.slug.trim() ||
          /^\s*se\s/i.test(g.gloss)) continue;   // C-1119-03: «se …» is a reference, not an explanation
      const label = g.context ? `[${g.context}] ` : '', own = naobOwnText(g.gloss);
      if (!own) continue;   // C-1216-10: «jf. X» alone is a reference too
      define(label + own, 'NAOB',
        { provider: 'NAOB', slug: g.slug, anchor_id: g.anchor_id ?? null, context: g.context ?? null }, g.context ?? null, label + g.gloss.trim());
      sources.push({ provider: 'NAOB', slug: g.slug, anchor_id: g.anchor_id ?? null, context: g.context ?? null });
    }
  }
  if (naob?.status==='done' && naob?.whole_unit_match===true && naob?.registered_entry===true) {
    for(const record of naob?.evidence?.raw_preview?.records??[]) {
      if(record?.registration_kind!=='meaning_headword'||!sameNaobExpression(record.expression_lemma,row.lemma)||
        !record.anchor_id||!record.source_html_sha256||!record.source_fetched_at||!naobOwnText(record.definition)) continue;
      define(naobOwnText(record.definition), 'NAOB', { provider: 'NAOB', slug: record.slug, anchor_id: record.anchor_id, kind: 'meaning_headword' },
        null, record.definition.trim());
      sources.push({provider:'NAOB',slug:record.slug,anchor_id:record.anchor_id,
        source_fetched_at:record.source_fetched_at,source_html_sha256:record.source_html_sha256});
    }
  }
  // C-1119-03: the record only points elsewhere («se glid», «se mote»): NAOB's explanation of the SAME expression on
  // the article it points to (naob_expression_glosses, loaded by the worker as naob_reference_glosses) is its basis.
  // Only with a confirmed unit, only the exact expression, never another reference; unlabelled senses first.
  if (!definitions.length && unitConfirmed) {
    for (const g of naobReferenceDefinitions(row)) {
      define((g.context ? `[${g.context}] ` : '') + g.gloss, 'NAOB',
        { provider: 'NAOB', slug: g.slug, anchor_id: g.anchor_id, context: g.context, via: 'reference' }, g.context,
        (g.context ? `[${g.context}] ` : '') + (g.source_text ?? g.gloss));
      sources.push({ provider: 'NAOB', slug: g.slug, anchor_id: g.anchor_id, context: g.context, via: 'reference' });
    }
  }
  // C-1206-05 (X1, decided 06.12.2026): ONE basis among the explanations - the first dictionary in the order Ordbøkene ->
  // NAOB that explains exactly this unit (the records above are already bound: whole unit, own article / form, no «se …»).
  // The explanations of the other dictionary stay in the context as hints with their source and address: they add no
  // sense, never allow a second translation and, on a contradiction, do not override the basis.
  const basisProvider = records[0]?.provider ?? null;
  const hintRecords = records.filter((r) => r.provider !== basisProvider);
  if (hintRecords.length) {
    const basisRecords = records.filter((r) => r.provider === basisProvider);
    records.splice(0, records.length, ...basisRecords);
    definitions.splice(0, definitions.length, ...basisRecords.map((r) => r.definition));
    const keep = sources.filter((x) => x.provider === basisProvider);
    sources.splice(0, sources.length, ...keep);
  }
  const hintFields = hintRecords.length ? {
    hint_definitions: hintRecords.slice(0, EXPRESSION_SENSES_MAX).map((r) => ({ provider: r.provider, definition: r.definition,
      address: r.address })),
  } : {};
  const HINT_RULE = 'context.hint_definitions are explanations of OTHER dictionaries: use them only to understand the basis; ' +
    'they are not senses of their own, give no second translation, and where they contradict the basis, follow the basis.';
  // C-1116-20 (G2): no Ordbokene / NAOB explanation, but Lexin / Wiktionary give the expression its own senses:
  // those are its definitions (an ordinary translation, not "≈"). Several senses: the AI names the one(s) it used
  // (sense_refs); two translations only when both senses fit and nothing distinguishes them.
  const own = definitions.length ? [] : expressionSourceSenses(evidence, row.lemma);
  if (own.length) {
    return JSON.stringify({ basis: 'expression', expression_id: row.id, lemma: row.lemma,
      pos: row.pos ?? 'expression', definitions: own.map((s) => s.definition),
      examples: [...new Set(own.flatMap((s) => s.examples))].slice(0, 4),
      sources: own.map((s) => s.record),
      senses: own.map((s) => ({ ref: s.ref, source: s.source, definition: s.definition, examples: s.examples, address: s.record })),
      ...(own.hints?.length ? { hint_definitions: own.hints.map((s) => ({ provider: s.source, definition: s.definition, address: s.record })) } : {}),
      ...(own.length > 1 ? { sense_choice_required: true } : {}),
      ...((own.total ?? own.length) > own.length ? { senses_truncated: { offered: own.length, total: own.total } } : {}),
      translation_constraints: ['Translate the whole expression in its attested sense, not its individual words.',
        'Each translation renders ONE of context.senses; name it in sense_refs, in the same order as the translations.',
        ...(own.length > 1 ? ['The expression has several attested senses: give ONE translation per language for the sense that ' +
          'fits; give TWO (one per sense, the same order in Ukrainian and English) only when both senses are standard uses ' +
          'and nothing distinguishes them.'] : []),
        ...(own.hints?.length ? [HINT_RULE] : []),
        'The example and its Ukrainian translation must illustrate the same sense as the first equivalent.'] });
  }
  const usage=definitions.length?[]:expressionUsageEvidence(evidence,row.lemma);
  // R6: the NAOB synonym link is the meaning hint of a usage-only unit too (the same rule as registration only)
  const usageRoots = usage.length ? (Array.isArray(row.naob_synonym_roots) ? row.naob_synonym_roots : [])
    .filter((r: any) => typeof r?.lemma === 'string' && r.lemma.trim()) : [];
  if(usage.length) return JSON.stringify({basis:'expression',expression_id:row.id,lemma:row.lemma,pos:'expression',
    definitions:[],examples:usage.map(r=>r.text),sources:usage,no_definition:true,usage_context_only:true,
    ...(usageRoots.length ? { synonym_hints: usageRoots.map((r: any) => ({ provider: 'NAOB', relation: 'synonym', root_lemma: r.lemma,
      root_pos: r.pos ?? null, root_gloss: typeof r.gloss === 'string' && r.gloss.trim() ? r.gloss.trim().slice(0, 300) : null })) } : {}),
    translation_constraints:[...(usageRoots.length ? ['NAOB lists this expression as a synonym of ' + usageRoots.map((r: any) =>
      `«${r.lemma}»${r.pos ? ` (${r.pos})` : ''}` + (typeof r.gloss === 'string' && r.gloss.trim() ? ` [NAOB: ${r.gloss.trim().slice(0, 200)}]` : '')).join(', ') +
      ': this is its meaning; the source usage must agree with it.'] : []),
      'This unit is attested only by the exact source usage (2 stars), not by an own definition.',
      'Translate only the meaning established by these source examples/citations; do not substitute a guessed common meaning.',
      'If these contexts do not establish one reliable equivalent, return empty fields. Independently review both equivalents and example pair.']});
  if (!definitions.length && naobExpressionReferences(row).length) {
    throw new Error('AI_EXPRESSION_NAOB_REFERENCE_READ_FAILED: unresolved expression reference');
  }
  if (!definitions.length) {
    // D10 09.11.2026 (agreed, NAOB 2): a dictionary confirmed this expression
    // as a whole unit, but neither Ordbøkene nor NAOB (also after following
    // "se ...") gives it its own explanation. AI translates the whole
    // expression from general knowledge; the result is marked "≈".
    const confirmed: Record<string, unknown>[] = [];
    if (ob?.status === 'done' && ob?.whole_unit_match === true) {
      confirmed.push({ provider: 'Ordbokene', dictionary: 'bm', article_id: /^\d+$/.test(article) ? article : null });
    }
    // C-1122-10: fingerprinted examples/citations are handled above (2 stars, approximate translation).
    // An unstructured mention/search signal without that exact usage proof still stays on review.
    if (naob?.status === 'done' && naob?.whole_unit_match === true && naob?.registered_entry === true) {
      confirmed.push({ provider: 'NAOB' });
    }
    // C-1116-03: a learner dictionary entry of the whole expression (3 stars) - Lexin (entry / usage of the whole
    // unit) or Wiktionary (own entry) - is a basis for "≈"; Lexin also gives its own translation in its chain
    const lexin = evidence.Lexin;
    if (lexin?.status === 'done' && lexin?.found === true && (lexin?.registered_entry === true || lexin?.usage_match === true)) {
      confirmed.push({ provider: 'Lexin' });
    }
    const wikt = evidence.Wiktionary;
    const wiktQuality = wikt?.evidence?.original_quality ?? wikt?.quality;
    if (wikt?.status === 'done' && wikt?.found === true &&
        (wikt?.registered_entry === true || wiktQuality === 'registered_entry' || wiktQuality === 'exact_expression_match')) {
      confirmed.push({ provider: 'Wiktionary' });
    }
    // D10 11.11.2026 (agreed): NAOB names this expression as a SYNONYM of a word (gi beskjed <- meddele).
    // That link is the support for "≈": the meaning is the root word's meaning. Verification is unchanged.
    const roots = (Array.isArray(row.naob_synonym_roots) ? row.naob_synonym_roots : [])
      .filter((r: any) => typeof r?.lemma === 'string' && r.lemma.trim());
    const rootConstraints: string[] = [];
    // R6 (27.11.2026, agreed): the NAOB synonym link gives the MEANING; it was used only when no dictionary confirmed
    // the unit - a registered unit without explanation (≈) lost it and the AI translated from the registration alone.
    // Now: no other confirmation -> the link is the support (as before); a confirmed unit -> the same link is the hint.
    const rootRecords = roots.map((r: any) => ({ provider: 'NAOB', relation: 'synonym', root_lemma: r.lemma, root_pos: r.pos ?? null,
      root_gloss: typeof r.gloss === 'string' && r.gloss.trim() ? r.gloss.trim().slice(0, 300) : null }));
    const rootsAsHint = confirmed.length > 0 && roots.length > 0;
    if (roots.length) {
      if (!confirmed.length) confirmed.push(...rootRecords);
      rootConstraints.push('NAOB lists this expression as a synonym of ' +
        roots.map((r: any) => `«${r.lemma}»${r.pos ? ` (${r.pos})` : ''}` +
          (typeof r.gloss === 'string' && r.gloss.trim() ? ` [NAOB: ${r.gloss.trim().slice(0, 200)}]` : '')).join(', ') +
        ': translate it in that meaning only.');
    }
    // C-1201-07 (decided 01.12.2026): was `throw AI_EXPRESSION_OWN_DEFINITION_REQUIRED` (rule of 09.11: no AI at all).
    // Now the approximate path: no sources, unconfirmed_unit - the AI gives the standard meaning of a fixed expression
    // ("≈", low reliability) or refuses (NOT_A_FIXED_EXPRESSION / MEANING_UNKNOWN); the reviewer checks it the same way.
    if (!confirmed.length) {
      return JSON.stringify({ basis: 'expression', expression_id: row.id, lemma: row.lemma,
        pos: row.pos ?? 'expression', definitions: [], examples: [], sources: [], no_definition: true, unconfirmed_unit: true,
        translation_constraints: [UNCONFIRMED_EXPRESSION_RULE,
          'Translate the whole expression, not its individual words.',
          'The example and its Ukrainian translation must illustrate the same sense as the equivalent.'] });
    }
    return JSON.stringify({ basis: 'expression', expression_id: row.id, lemma: row.lemma,
      pos: row.pos ?? 'expression', definitions: [], examples: [], sources: confirmed, no_definition: true,
      ...(rootsAsHint ? { synonym_hints: rootRecords } : {}),
      usage_hints: (Array.isArray(raw.glosses) ? raw.glosses : [])
        .filter((g: any) => sameNaobExpression(g.naob_form, row.lemma) && typeof g.context === 'string' && g.context.trim())
        .map((g: any) => ({ provider: 'NAOB', slug: g.slug, anchor_id: g.anchor_id ?? null,
          text: g.context.trim(), kind: 'usage_context' })),
      translation_constraints: [NO_DEFINITION_CONSTRAINT, ...rootConstraints,
        'Translate the whole expression, not its individual words.',
        'The example and its Ukrainian translation must illustrate the same sense as the equivalent.'] });
  }
  const senses = groups.length ? groups.slice(0, EXPRESSION_SENSES_MAX).map((g, i) => ({
    ref: g.ref, source: 'Ordbokene', definition: records[i].definition, address: records[i].address,
    examples: g.examples, ...(g.aliases.length ? { legacy_refs: g.aliases } : {}),
  })) : definitionSenses(records);
  if (senses.length >= 2) {
    return JSON.stringify({ basis: 'expression', expression_id: row.id, lemma: row.lemma,
      pos: row.pos ?? 'expression', definitions: [...new Set(definitions)], examples, sources, senses, ...hintFields,
      sense_choice_required: true,
      translation_constraints: [...(groups.length ? [
        'Each sense is one dictionary section. Its glosses are alternatives, not separate senses. Use only ref, never legacy_refs. Examples belong to their own section; use only the first selected sense for the example and its translation.'
      ] : []), 'Translate the whole expression in its attested sense, not its individual words.',
        'Each translation renders ONE of context.senses; name it in sense_refs, in the same order as the translations.',
        'The expression has several explanations: the main sense is the first one; give TWO translations (one per sense, the ' +
          'same order in Ukrainian and English) only when the second is another standard use clearly different from the first.',
        ...(hintRecords.length ? [HINT_RULE] : []),
        'The example and its Ukrainian translation must illustrate the same sense as the first equivalent.'] });
  }
  return JSON.stringify({ basis: 'expression', expression_id: row.id, lemma: row.lemma,
    pos: row.pos ?? 'expression', definitions: [...new Set(definitions)], examples,
    sources, ...hintFields, translation_constraints: ['Translate the whole expression in its attested sense, not its individual words.',
      ...(hintRecords.length ? [HINT_RULE] : []),
      'The example and its Ukrainian translation must illustrate the same sense as the equivalent.'] });
}

// Bind approval to the exact owner, context, and text before any existing row is replaced.
export function expressionEvidence(context: string, review: any, id: string,
  content: { language_code: 'uk' | 'en'; translation: string } |
    { example_text: string; translation_uk: string | null }): Record<string, unknown> {
  const source = JSON.parse(context);
  const proposal = review?.approved_proposal;
  if (source.basis !== 'expression' || source.expression_id !== id ||
      review?.status !== 'accepted' || review?.version !== QUALITY_VERSION ||
      !sameJson(proposal?.context, source)) throw new Error('AI_EXPRESSION_REVIEW_REQUIRED');
  if ('translation' in content) {
    const field = content.language_code === 'uk' ? 'translation_ua' : 'translation_en';
    if (!proposal.missing?.includes(field) || !Array.isArray(proposal.answer?.[field]) ||
        !proposal.answer[field].some((value: unknown) => typeof value === 'string' && value.trim() === content.translation.trim())) {
      throw new Error('AI_EXPRESSION_TRANSLATION_NOT_REVIEWED');
    }
  } else if (!proposal.missing?.includes('example') ||
      proposal.answer?.example_nb?.trim() !== content.example_text.trim() ||
      !content.translation_uk?.trim() ||
      proposal.answer?.example_translation_ua?.trim() !== content.translation_uk.trim()) {
    throw new Error('AI_EXPRESSION_EXAMPLE_NOT_REVIEWED');
  }
  return { version: QUALITY_VERSION, expression_review_version: EXPRESSION_REVIEW_VERSION,
    status: source.no_definition === true ? NO_DEFINITION_STATUS : 'ai_reviewed', source_verified: false,
    ...(source.no_definition === true ? { reliability: 'low', review_suggested: true } : {}), source, review,
    expression_binding: { expression_id: id, ...content } };
}

// C-1117-02: the translation rows of an expression answer (one or two per language), each bound to its review and to
// the composite address of the sense it renders (from the context, not the temporary reference)
export function expressionTranslationsPayload(context: string, review: any, id: string,
  ai: { translation_ua?: unknown; translation_en?: unknown; sense_refs?: unknown; sense_ref?: unknown }) {
  const source = JSON.parse(context);
  const uk = Array.isArray(ai.translation_ua) ? ai.translation_ua as string[] : [];
  const en = Array.isArray(ai.translation_en) ? ai.translation_en as string[] : [];
  const refs = (Array.isArray(ai.sense_refs) ? ai.sense_refs : typeof ai.sense_ref === 'string' ? [ai.sense_ref] : [])
    .map((x: unknown) => String(x ?? '').trim()).filter(Boolean);
  const senses = Array.isArray(source.senses) ? source.senses : [];
  const pairs = Math.min(uk.length, en.length);
  return Array.from({ length: pairs }, (_, i) => (['uk', 'en'] as const).map((language_code) => {
    const translation = String((language_code === 'uk' ? uk : en)[i]).trim();
    const sense = refs[i] ? senses.find((s: any) => s?.ref === refs[i]) : null;
    return { language_code, translation, translation_rank: i + 1, enrichment_evidence: {
      ...expressionEvidence(context, review, id, { language_code, translation }),
      ...(refs[i] ? { sense_ref: refs[i] } : {}),
      ...(sense?.address ? { sense_address: sense.address } : {}) } };
  })).flat();
}

// C-1118-03 (18.11.2026): the rows of ONE language, when the other language of the expression is covered by a
// Lexin / manual row (translation-paths E5). Same evidence and sense address as expressionTranslationsPayload;
// published by d10_publish_expression_enrichment_v5, which replaces only this language's AI rows.
export function expressionOneLanguagePayload(context: string, review: any, id: string, language_code: 'uk' | 'en',
  ai: { translation_ua?: unknown; translation_en?: unknown; sense_refs?: unknown; sense_ref?: unknown }) {
  const source = JSON.parse(context);
  const raw = language_code === 'uk' ? ai.translation_ua : ai.translation_en;
  const list = (Array.isArray(raw) ? raw as unknown[] : []).map((x) => String(x ?? '').trim()).filter(Boolean);
  const refs = (Array.isArray(ai.sense_refs) ? ai.sense_refs : typeof ai.sense_ref === 'string' ? [ai.sense_ref] : [])
    .map((x: unknown) => String(x ?? '').trim()).filter(Boolean);
  const senses = Array.isArray(source.senses) ? source.senses : [];
  return list.map((translation, i) => {
    const sense = refs[i] ? senses.find((s: any) => s?.ref === refs[i]) : null;
    return { language_code, translation, translation_rank: i + 1, enrichment_evidence: {
      ...expressionEvidence(context, review, id, { language_code, translation }),
      ...(refs[i] ? { sense_ref: refs[i] } : {}),
      ...(sense?.address ? { sense_address: sense.address } : {}) } };
  });
}

export function currentExpressionEvidence(row: any, id: string, currentContext?: string | null): boolean {
  const e = row?.enrichment_evidence;
  if (e?.expression_review_version !== EXPRESSION_REVIEW_VERSION || e?.expression_binding?.expression_id !== id) return false;
  if (e.review?.policy_version !== EXPRESSION_SEMANTIC_REVIEW_VERSION) return false;
  if (currentContext === null) return false;
  if (currentContext !== undefined) {
    try {
      // Compare dictionary evidence, omitting prompt constraints and job-specific review metadata.
      const basis = (s: any) => ({
        expression_id: s.expression_id, lemma: s.lemma, pos: s.pos,
        no_definition: s.no_definition === true, unconfirmed_unit: s.unconfirmed_unit === true,
        definitions: s.definitions, sources: s.sources, usage: s.usage,
        senses: s.senses?.map((v: any) => ({ ref: v.ref, definition: v.definition, address: v.address })),
      });
      // C-1217-06: the same article downloaded again is the same basis (its content is compared by sha256 and by the text)
      if (!sameJson(withoutDownloadTimes(basis(e.source)), withoutDownloadTimes(basis(JSON.parse(currentContext))))) return false;
    } catch { return false; }
  }
  try {
    const content = typeof row.translation === 'string'
      ? { language_code: row.language_code, translation: row.translation }
      : { example_text: row.example_text, translation_uk: row.translation_uk };
    if ('translation' in content && !['uk', 'en'].includes(content.language_code)) return false;
    expressionEvidence(JSON.stringify(e.source), e.review, id, content);
    return true;
  } catch { return false; }
}

// A retry can reuse only the displayed row published by guarded G7 in this job.
export function currentJobG7Translation(row: any, id: string, jobId: string, context: string,
  displayed: readonly any[]): boolean {
  const evidence = row.enrichment_evidence;
  if (row.source !== 'ai_fallback' || row.translation_rank !== 1 ||
      evidence?.g7_publication?.job_id !== jobId || !evidence.g7_publication.continuation_id ||
      !currentExpressionEvidence(row, id, context)) return false;
  const own = displayed.find(t => t.language_code === row.language_code);
  const partner = displayed.find(t => t.language_code === (row.language_code === 'uk' ? 'en' : 'uk'));
  const retained = evidence.source?.retained_language_basis;
  const kept = evidence.source?.[row.language_code === 'uk' ? 'kept_english_translation' : 'kept_ukrainian_translation'];
  return !!own && !!row.id && own.translation_id === row.id && own.value?.trim() === row.translation.trim() &&
    !!partner && !!retained && partner.value?.trim() === kept &&
    sameJson(retained, { language: partner.language_code, source: partner.source,
      entry_id: partner.entry_id, sense_ref: partner.sense_ref });
}
