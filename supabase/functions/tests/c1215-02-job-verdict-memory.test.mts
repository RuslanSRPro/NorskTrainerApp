// C-1215-02 (package A): the whole AI step of one job (processCandidatesBatch) called several times like the batch worker
// does, against a database that really keeps what is published. Acceptance:
//  - an accepted verdict: a failed publication is repeated from the kept verdict - no model call, the owner checked;
//    a translation published in this job is not reviewed again;
//  - a refused verdict: the same proposal on the same basis is refused again without a model call; another proposal is reviewed;
//  - a technical failure (503, timeout) is no verdict: the item waits, nothing is generated because of it, neighbours go on.
// Every rule is checked for a class: word / expression, one language / the pair, old (G7) / new translation, example.
// Run: node --experimental-transform-types --import ./supabase/functions/tests/helpers/deno-stubs-register.mjs --test supabase/functions/tests/c1215-02-job-verdict-memory.test.mts
import { test } from 'node:test';
import { aiLeases } from './helpers/ai-leases.mts';   // C-1217-14
import assert from 'node:assert/strict';

type Call = { kind: 'review' | 'generation' | 'other'; high: boolean; refs: any[]; stage: string };
let model: ((c: Call, body: any) => Response | Promise<Response>) | null = null;
let modelCalls: Call[] = [];
const items = (text: string): any[] => {   // the JSON list of the inputs at the end of every prompt
  for (let at = text.indexOf('[{"ref"'); at >= 0; at = text.indexOf('[{"ref"', at + 1)) {
    const end = text.lastIndexOf(']');
    for (const stop of [end, text.indexOf('}]', at) + 1]) try { const v = JSON.parse(text.slice(at, stop + 1)); if (Array.isArray(v)) return v; } catch { /* next */ }
  }
  const m = text.match(/\[\s*\{\s*"ref"[\s\S]*\}\s*\]/);
  if (m) for (let end = m[0].length; end > 0; end = m[0].lastIndexOf(']', end - 2) + 1) try { return JSON.parse(m[0].slice(0, end)); } catch { /* shorter */ }
  return [];
};
(globalThis as any).fetch = async (url: any, init: any) => {
  const u = String(url), body = init?.body ? JSON.parse(String(init.body)) : {};
  if (!model) throw new Error('network call is forbidden: ' + u);
  const openai = u.includes('openai.com');
  const prompt = openai ? String(body.input) : String(body.contents?.[0]?.parts?.[0]?.text ?? '');
  const stage = openai ? String(body.text?.format?.name) : /^Independently review/.test(prompt) ? 'word_review' : 'generation_batch';
  const call: Call = { kind: /review|quality/.test(stage) ? 'review' : /generation|translation/.test(stage) ? 'generation' : 'other',
    high: body.reasoning?.effort === 'high', refs: items(prompt), stage };
  modelCalls.push(call);
  const out = await model(call, body);
  return out;
};
(globalThis as any).Deno.env.get = (k: string) => ({ OPENAI_API_KEY: 'k', GEMINI_API_KEY: 'k' } as Record<string, string>)[k];
const W = await import('../ai-enrichment-worker/index.ts');
const { isResidueRetryable, continuationWaitOf } = await import('../_shared/d10-enrichment-residue-policy.ts');

const openAi = (list: unknown[]) => new Response(JSON.stringify({ status: 'completed', usage: {}, output: [{ content: [{ type: 'output_text', text: JSON.stringify({ items: list }) }] }] }));
const gemini = (list: unknown[]) => new Response(JSON.stringify({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: JSON.stringify(list) }] } }] }));
// C-1216-05: which Lexin entries are of the selected sense; by default every entry is (the earlier tests are about other things)
let entryMatch: (entry: any, item: any) => string = () => 'same'; let matchCalls = 0; let matchInput = '';
const matched = (body: any) => { matchCalls++; matchInput = String(body.input); const list = JSON.parse(matchInput.slice(matchInput.lastIndexOf('\n[{') + 1));
  return openAi(list.map((x: any) => ({ ref: x.ref, entries: x.entries.map((e: any) => ({ entry_id: e.entry_id, verdict: entryMatch(e, x), reason: 'r' })) }))); };
const reply = (c: Call, list: unknown[]) => /generation_batch/.test(c.stage) ? gemini(list) : openAi(list);   // C-1218-08: every review is OpenAI
let lastOpenAi = false;
type Opinion = { uk?: boolean; en?: boolean; example?: boolean };
// the reviewer: what it thinks about the translations and the example of each input
function verdicts(c: Call, opinion: (x: any) => Opinion) {
  return c.refs.map((x) => {
    const o = { uk: true, en: true, example: true, ...opinion(x) };
    const n = Math.max(x.answer?.translation_ua?.length ?? 0, x.answer?.translation_en?.length ?? 0, 1);
    const pairs = Array.from({ length: n }, (_, index) => ({ index, sense_ref: x.answer?.sense_refs?.[index] ?? '', uk_supported: o.uk, uk_well_formed: true,
      en_supported: o.en, same_sense: true, reason: o.uk && o.en ? '' : 'another meaning' }));
    const t = o.uk && o.en;
    return { ref: x.ref, lemma: x.lemma, pos: x.pos, translation_supported: t, example_supported: o.example, supported: t && o.example,
      language_pair_supported: true, target_realized: true, form_supported: true, highlights_supported: true, highlights: true, highlights_nb: true, highlights_uk: true,
      meaning_uk: o.uk, meaning_en: o.en, natural_uk: true, example_sense: o.example, example_translation: o.example,
      reason: t && o.example ? '' : 'refused', translation_reason: t ? '' : 'another meaning', example_reason: o.example ? '' : 'another sense',
      uk_scope_supported: o.uk, en_scope_supported: o.en, uk_well_formed: true, same_selected_sense: true, quality_reason: t ? '' : 'another meaning', translation_pairs: pairs };
  });
}
const NB = { lexeme: 'De ville utforske øya.', expression: 'Han måtte kaste inn håndkleet.' } as Record<string, string>;
const HL = { lexeme: 'utforske', expression: 'kaste inn håndkleet' } as Record<string, string>;
const ua = (x: any) => (x.authoritative_dictionary_context?.pos ?? x.context?.pos ?? x.pos) === 'expression';
let generated: (x: any) => Record<string, unknown> = () => ({});
const proposals = (c: Call) => c.refs.map((x) => { const k = x.lemma === 'utforske' || x.lemma === 'undersøke' ? 'lexeme' : 'expression'; const nb = k === 'lexeme' ? NB[k].replace('utforske', x.lemma) : NB[k];
  return { ref: x.ref, lemma: x.lemma, translation_ua: ['робити новий переклад'], translation_en: ['new translation'], example_nb: nb,
    example_translation_ua: 'Вони хотіли робити новий переклад.', example_highlights_nb: [k === 'lexeme' ? x.lemma : HL[k]], example_highlights_uk: ['робити новий переклад'], notes_ua: '',
    sense_refs: [], sense_ref: '', main_sense_evidence: '', refusal_code: '', refusal_reason: '', ...generated(x) }; });

// ---------------------------------------------------------------- the database: what the functions keep, like PostgreSQL
const jsonb = (v: any): any => Array.isArray(v) ? v.map(jsonb) : v && typeof v === 'object'
  ? Object.fromEntries(Object.keys(v).filter((k) => v[k] !== undefined).sort((a, b) => a.length - b.length || (a < b ? -1 : 1)).map((k) => [k, jsonb(v[k])])) : v;
const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const CARD = { lexeme: uuid(1), expression: uuid(2) } as Record<string, string>;
const JOB = uuid(900);
const article = (id: string, lemma: string) => ({ article_id: Number(id), lemmas: [{ lemma, paradigm_info: [{ to: null, tags: ['VERB'] }] }], word_class: 'VERB',
  body: { definitions: [{ type_: 'definition', id: 1, elements: [{ type_: 'explanation', content: 'granske et ukjent område', items: [] }] }] } });
let lexinGloss: Record<string, string> = { 5: 'samme bruk som i artikkelen' };
const evidence = (id: string) => ({ Lexin: { status: 'done', found: false, evidence: { senses: Object.entries(lexinGloss).map(([entry_id, definition]) => ({ kind: 'entry', lemma: 'x', entry_id, definition, examples: [] })) } }, Ordbokene: { status: 'done', evidence: { raw_preview: { dictionary_code: 'bm', pos: 'verb', article_ids: [id] } } } });
let ownExplanation = false;   // C-1216-02: true = the expression has an explanation of its own (the fixture's Wiktionary record counts)
let refreshExpressionCard = true;   // false = the function before C-1215-04
function database() {
  const tr: any[] = [], ex: any[] = [], verdictRows: any[] = []; let seq = 100;
  const bindings: Record<string, any> = {};   // C-1216-05: private.d10_lexin_english_binding_v1
  const log: string[] = []; let failPublish: string | null = null; let basis = 'v1';
  const now = () => Date.now();
  const live = (r: any) => r.status === 'open' || r.status === 'reviewed';
  const free = (r: any, t: string) => !r.claimed_until || r.claimed_until <= now() || r.claim_token === t;
  const view = (r: any, claimed: boolean) => ({ ...r, claimed, claimed_until: r.claimed_until ? new Date(r.claimed_until).toISOString() : null });
  const of = (rows: any[], a: any) => rows.filter((r) => a.expression_id ? r.expression_id === a.expression_id : r.lexeme_id === a.lexeme_id && !r.expression_id);
  const read = (kind: string, a: any): { rows: any[]; meta?: any } => {
    switch (kind) {
      case 'word_row': return { rows: [{ id: a.id, lemma: words[a.id] ?? 'utforske', pos: 'verb', homograph_key: '', notes: null, verification_evidence: evidence('77') }] };
      case 'ordbokene_article': return { rows: [{ article_id: 77, sha: basis }], meta: { payload: { ...article('77', 'utforske'), lemmas: Object.values({ a: 'utforske', ...words }).map((l) => article('77', l as string).lemmas[0]), basis }, fetched_at: '2030-01-01T00:00:00Z' } };
      case 'expression_row': return { rows: [{ id: a.id, lemma: 'kaste inn håndkleet', raw_sources: {}, verification_evidence: { Wiktionary: { status: 'done', found: true, whole_unit_match: true,
        registered_entry: true, evidence: { ...(ownExplanation ? { evidence_label: 'Wiktionary (no. domain)' } : {}), senses: [{ kind: 'entry', lemma: 'kaste inn håndkleet', entry_id: 'w1', sense_no: 1, pos: 'verb', definition: 'gi opp ' + basis }] } } } }] };
      case 'card_content': return { rows: [{ translations: of(tr, a).map((r) => r.translation), examples: of(ex, a).map((r) => r.example_text) }] };
      case 'word_card': return { rows: [{ translations: [], examples: [] }] };
      case 'card_ai_content': { const t = of(tr, a).filter((r) => r.source === 'ai_fallback'), x = of(ex, a).filter((r) => r.source === 'ai_fallback');
        return { rows: [{ translations: t.map((r) => ({ ...r })), examples: x.map((r) => ({ ...r, example_highlights: r.enrichment_evidence?.example_highlights ?? null })) }],
          meta: { translations: Object.fromEntries(t.map((r) => [r.id, r.updated_at])), examples: Object.fromEntries(x.map((r) => [r.id, { updated_at: r.updated_at, enrichment_evidence: r.enrichment_evidence }])) } }; }
      case 'card_translation_basis': { const card = a.lexeme_id; const all = tr.filter((r) => r.lexeme_id === card || r.card === card);
        const uk = all.filter((r) => r.language_code === 'uk'), b = bindings[card === uuid(22) ? CARD.expression : card];
        const rows = all.filter((r) => !(r.language_code === 'en' && r.source === 'lexin' && !uk.some((x) => x.source === 'lexin') &&
          ((b && !b.accepted.includes(String(r.source_entry_id ?? 5))) || uk.some((x) => x.enrichment_evidence?.review?.retained_language_conflict?.entry_id === String(r.source_entry_id ?? 5)))));
        return { rows: ['uk', 'en'].flatMap((lang) => { const r = rows.filter((x) => x.language_code === lang).sort((p, q) => Number(p.source !== 'lexin') - Number(q.source !== 'lexin') || p.translation_rank - q.translation_rank)[0];
          return r ? [{ language_code: lang, translation_id: r.id, value: r.translation, source: r.source, entry_id: r.source === 'lexin' ? String(r.source_entry_id ?? 5) : null, sense_ref: r.enrichment_evidence?.sense_ref ?? null }] : []; }) }; }
      default: return { rows: [] };
    }
  };
  const words: Record<string, string> = { [CARD.lexeme]: 'utforske' };
  const replace = (key: 'lexeme_id' | 'expression_id', id: string, translations: any[] | null, example: any) => {
    const card = key === 'expression_id' ? uuid(22) : id;
    if (translations?.length) { const langs = new Set(translations.map((t) => t.language_code));
      for (let i = tr.length - 1; i >= 0; i--) if (tr[i][key] === id && tr[i].source === 'ai_fallback' && langs.has(tr[i].language_code)) tr.splice(i, 1);
      for (const t of translations) tr.push(jsonb({ translation_type: key === 'expression_id' ? 'expression_primary' : 'primary', ...t, id: uuid(seq++), source: 'ai_fallback', [key]: id, card, updated_at: new Date().toISOString() })); }
    if (example) { for (let i = ex.length - 1; i >= 0; i--) if (ex[i][key] === id && ex[i].source === 'ai_fallback') ex.splice(i, 1);
      ex.push(jsonb({ language_code: 'nb', ...example, id: uuid(seq++), source: 'ai_fallback', [key]: id, updated_at: new Date().toISOString() })); }
  };
  const owner = (c: any, id: string): string | null => { const r = verdictRows.find((x) => x.id === c?.id);
    return !r || r.status !== 'reviewed' || r.claim_token !== c.token || r.claimed_until <= now() || r.context_sha !== c.context_sha || r.entity_id !== id ? 'AI_CONTINUATION_NOT_OWNER: test' : null; };
  // d10_basis_refreshed_v1 (C-1215-04): the reads of THIS card after the own write, the shown translation of an expression too
  const refreshed = (a: any, id: string) => a.p_manifest.filter((m: any) => ['card_ai_content', 'card_content', 'word_card', 'card_translation_basis'].includes(m.kind) &&
    [id, (id === CARD.expression && refreshExpressionCard) ? uuid(22) : id].includes(m.args.expression_id ?? m.args.lexeme_id)).map((m: any) => ({ ...m, fp: 'fp' + JSON.stringify(read(m.kind, m.args).rows) }));
  const leases = aiLeases();
  const rpc = async (name: string, a: any): Promise<{ data: any; error: any }> => {
    const leaseAnswer = leases.rpc(name, a); if (leaseAnswer) return leaseAnswer;
    const ok = (data: any) => ({ data, error: null }); const bad = (message: string) => ({ data: null, error: { message } });
    const r = verdictRows.find((x) => x.id === a?.p_id);
    switch (name) {
      case 'd10_basis_read_v1': { const x = read(a.p_kind, a.p_args); return ok({ rows: jsonb(x.rows), meta: x.meta ?? null, fp: 'fp' + JSON.stringify(x.rows) }); }
      // C-1218-55: what the card shows - these scenarios have no hidden rows (no Lexin English of another sense), so the card
      // shows every stored translation of its own (an expression's rows belong to its card uuid(22))
      case 'd10_card_shown_rows_v1': return ok(tr.filter((t) => a.p_lexeme_ids.includes(t.lexeme_id ?? (t.expression_id ? uuid(22) : null)))
        .map((t, _i, all) => ({ lexeme_id: t.lexeme_id ?? uuid(22), language_code: t.language_code, translation_id: t.id, source: t.source, entry_id: t.source_entry_id ?? null,
          display_rank: all.filter((o) => o.language_code === t.language_code).indexOf(t) + 1 })));   // positions per language, as the SQL
      case 'd10_card_example_state_v1': return ok(ex.filter((e) => a.p_lexeme_ids.includes(e.lexeme_id ?? uuid(22))).map((e) => ({ id: e.id, sense_class: e.sense_class ?? 'own', translated: !!e.translation_uk })));
      case 'd10_publish_word_guarded_v1': case 'd10_publish_word_owned_v1': case 'd10_publish_expression_guarded_v1': {
        log.push(name);
        if (failPublish) { const m = failPublish; return bad(m); }
        const word = name !== 'd10_publish_expression_guarded_v1', id = word ? a.p_lexeme_id : a.p_expression_id;
        if (name === 'd10_publish_word_owned_v1' || a.p_continuation) { const e = owner(a.p_continuation, id); if (e) return bad(e); }
        for (const m of a.p_manifest) if ('fp' + JSON.stringify(read(m.kind, m.args).rows) !== m.fp) return bad('AI_BASIS_CHANGED: ' + m.kind);
        if (word) replace('lexeme_id', id, a.p_actions.translations?.rows ?? null, a.p_actions.example?.row ?? null);
        else replace('expression_id', id, a.p_translations, a.p_example);
        if (a.p_continuation) { const c = verdictRows.find((x) => x.id === a.p_continuation.id); c.status = 'closed'; c.claim_token = null; c.claimed_until = null; }
        return ok(word ? { ok: true, translations_written: a.p_actions.translations?.rows?.length ?? 0, example_written: !!a.p_actions.example?.row, refreshed: refreshed(a, id) } : { ok: true, refreshed: refreshed(a, id) });
      }
      case 'd10_ai_review_continuation_find_v1': { const f = verdictRows.filter((x) => x.prefix_key === a.p_prefix_key && live(x)).at(-1); return ok(f ? view(f, !!f.claimed_until && f.claimed_until > now()) : null); }
      case 'd10_ai_review_continuation_claim_v1': if (!r || !live(r) || !free(r, a.p_token)) return ok(false); r.claim_token = a.p_token; r.claimed_until = now() + a.p_ttl_s * 1000; return ok(true);
      case 'd10_ai_review_continuation_open_v1': { const p = a.p_row;
        for (const o of verdictRows) if (o.job_id === p.job_id && o.entity_id === p.entity_id && o.path === p.path && o.prefix_key !== p.prefix_key && live(o) && free(o, a.p_token)) { o.status = 'superseded'; o.claim_token = null; o.claimed_until = null; }
        let x = verdictRows.find((y) => y.continuation_key === p.continuation_key);
        if (!x) { x = { id: uuid(seq++), status: 'open', timeout_count: 0, review_evidence: null, ...jsonb(p) }; verdictRows.push(x); }
        if (!live(x) && !x.refusal_code) Object.assign(x, { status: 'open', review_evidence: null, claim_token: null, claimed_until: null });   // C-1215-03
        const got = live(x) && free(x, a.p_token); if (got) { x.claim_token = a.p_token; x.claimed_until = now() + a.p_ttl_s * 1000; } return ok(view(x, got)); }
      case 'd10_ai_review_continuation_reuse_v1': { const x = verdictRows.filter((y) => y.prefix_key === a.p_prefix_key && y.proposal_sha === a.p_proposal_sha && !live(y) && !y.refusal_code && y.review_evidence && Object.keys(y.review_evidence).length).at(-1);
        if (!x) return ok(null); Object.assign(x, { status: 'reviewed', claim_token: a.p_token, claimed_until: now() + a.p_ttl_s * 1000 }); return ok(view(x, true)); }
      case 'd10_ai_review_continuation_reviewed_v1': if (!r || !live(r) || r.claim_token !== a.p_token) return ok(false); r.status = 'reviewed'; r.review_evidence = jsonb(a.p_evidence); return ok(true);
      case 'd10_ai_review_continuation_interim_v1': if (!r || r.status !== 'open' || r.claim_token !== a.p_token) return ok(false); r.review_evidence = jsonb(a.p_evidence); return ok(true);   // C-1217-14
      case 'd10_ai_review_continuation_release_v1': if (!r || !live(r) || r.claim_token !== a.p_token) return ok(-1); r.claim_token = null; r.claimed_until = null; if (a.p_timed_out) r.timeout_count++; return ok(r.timeout_count);
      case 'd10_ai_review_continuation_refused_v1': if (!r || !live(r) || r.claim_token !== a.p_token) return ok(false); Object.assign(r, { status: 'closed', refusal_code: a.p_code, review_evidence: jsonb(a.p_evidence), claim_token: null, claimed_until: null }); return ok(true);
      case 'd10_ai_review_continuation_close_v1': if (!r || !live(r)) return ok(false); Object.assign(r, { status: a.p_status, claim_token: null, claimed_until: null }); return ok(true);
      case 'd10_ai_review_continuation_confirm_v1': return ok(!!r && r.status === 'reviewed' && r.claim_token === a.p_token && r.context_sha === a.p_context_sha);
      case 'd10_ai_review_continuation_refusal_v1': { const f = verdictRows.filter((x) => x.prefix_key === a.p_prefix_key && x.proposal_sha === a.p_proposal_sha && x.refusal_code).at(-1); return ok(f ? { ...f } : null); }
      case 'd10_ai_review_continuation_supersede_stale_v1': return ok(0);
      case 'd10_ai_review_refused_translations_v1': return ok(verdictRows.filter((x) => x.entity_id === a.p_entity_id && x.context_sha === a.p_context_sha && x.refusal_code === 'AI_POS_SENSE_REVIEW_REJECTED')
        .map((x) => ({ id: x.id, path: x.path, refusal_code: x.refusal_code, translation_ua: x.proposal.translation_ua, translation_en: x.proposal.translation_en, sense_refs: x.proposal.sense_refs ?? [], review_evidence: x.review_evidence })));
      case 'd10_naob_basis_identity_v1': return ok({});
      case 'd10_lexin_english_binding_get_v1': return ok(bindings[a.p_entity_id] ?? null);
      case 'd10_lexin_english_binding_put_v1': log.push('BIND'); bindings[a.p_entity_id] = jsonb(a.p_binding); return ok(null);
      case 'd10_mark_old_translation_unconfirmed_guarded_v1': { log.push('MARK');   // C-1216-13: as the SQL does - the evidence only
        for (const t of tr) if (a.p_ids.includes(t.id)) t.enrichment_evidence = { ...t.enrichment_evidence, g7_unconfirmed: { reason: a.p_reason, at: new Date().toISOString(), job_id: a.p_job_id } };
        return ok({ ok: true, marked: a.p_ids.length, refreshed: [] }); }
      case 'd10_retire_refused_ai_content_guarded_v1': log.push('RETIRE'); return ok({ ok: true });
      default: return ok(null);
    }
  };
  const from = (table: string) => { const eq: Record<string, any> = {}; let or = ''; let patch: any = null;
    const rows = () => { const src = table === 'entity_translations' ? tr : table === 'entity_examples' ? ex : []; const id = or.match(/(expression_id|lexeme_id)\.eq\.([0-9a-f-]+)/);
      return src.filter((x) => (!id || or.includes(String(x.expression_id ?? x.lexeme_id))) && Object.entries(eq).every(([k, v]) => x[k] === undefined || x[k] === v)); };
    const b: any = { select: () => b, in: () => b, is: () => b, not: () => b, order: () => b, limit: () => b, range: () => b, or: (s: string) => { or = s; return b; },
      eq: (k: string, v: any) => { eq[k] = v; return b; }, update: (p: any) => { patch = p; return b; }, delete: () => { throw new Error('direct delete'); }, insert: () => { throw new Error('direct insert'); },
      single: async () => ({ data: table === 'lexemes' ? { id: eq.id, lemma: words[eq.id], pos: 'verb', verification_evidence: evidence('77') } : null, error: null }),
      maybeSingle: async () => ({ data: table === 'lexeme_processing_jobs' ? { created_at: '2026-01-01T00:00:00Z' } : table === 'expression_catalog' ? { lexeme_id: uuid(22) } : null, error: null }),
      then: (res: any) => { const found = rows(); if (patch) for (const x of found) Object.assign(x, jsonb(patch)); res({ data: found.map((x) => ({ ...x })), error: null }); } };
    return b; };
  return { tr, ex, verdictRows, bindings, log, words, client: { from, rpc } as any, uuid, replace,
    set failPublish(m: string | null) { failPublish = m; }, set basis(v: string) { basis = v; } };
}
type DB = ReturnType<typeof database>;
const other = uuid(3);
const candidate = (kind: string, id = CARD[kind], lemma = kind === 'lexeme' ? 'utforske' : 'kaste inn håndkleet'): any => ({ kind, id, lexemeId: kind === 'lexeme' ? id : uuid(22), lemma,
  pos: kind === 'lexeme' ? 'verb' : 'expression', verificationStatus: 'authoritative', verificationEvidence: evidence('77'), revalidateAi: true, diagnoseOnly: false, displayForm: lemma, usageContext: null });
async function step(db: DB, kind: string, react: (c: Call) => Response | Promise<Response>, cards: any[] = [candidate(kind)]) {
  modelCalls = []; db.log.length = 0;
  model = async (c, body) => { lastOpenAi = !!body.input; if (c.stage === 'lexin_entry_match') { modelCalls.pop(); return matched(body); } return react(c); };
  try {
    const r = await W.processCandidatesBatch(db.client, cards, false, JOB, Date.now());
    const review = modelCalls.filter((c) => c.kind === 'review'), generation = modelCalls.filter((c) => c.kind === 'generation');
    return { ...r, review: review.length, translationReviews: review.filter((c) => c.refs.some((x) => x.missing?.some((f: string) => f.startsWith('translation')))).length, high: review.filter((c) => c.high).length, generation: generation.length, calls: modelCalls.map((c) => c.stage), writes: db.log.filter((x) => x.startsWith('d10_publish')).length, log: [...db.log] };
  } finally { model = null; }
}
const brain = (opinion: (x: any) => Opinion) => (c: Call) => reply(c, c.kind === 'review' ? verdicts(c, opinion) : c.kind === 'generation' ? proposals(c) : []);
const say = (x: unknown) => JSON.stringify(x).slice(0, 900);
const shown = (db: DB, lang: string) => db.tr.filter((t) => t.language_code === lang).map((t) => `${t.source}:${t.translation}`);
// an old AI pair (and example) of an earlier analysis: a job of its own accepts it, then its mark is another job's
async function oldContent(kind: string, langs: ('uk' | 'en')[], withExample: boolean): Promise<DB> {
  const db = database();
  if (langs.length === 1) { const lang = langs[0] === 'uk' ? 'en' : 'uk';
    db.tr.push({ id: uuid(50), [kind === 'lexeme' ? 'lexeme_id' : 'expression_id']: CARD[kind], card: kind === 'lexeme' ? CARD[kind] : uuid(22), language_code: lang, translation: lang === 'en' ? 'lexin en' : 'lexin uk',
      translation_type: kind === 'lexeme' ? 'primary' : 'expression_primary', translation_rank: 1, source: 'lexin', enrichment_evidence: null }); }
  generated = () => ({ translation_ua: ['робити старий переклад'], translation_en: ['old translation'], example_translation_ua: 'Вони хотіли робити старий переклад.', example_highlights_uk: ['робити старий переклад'] });
  const r = await step(db, kind, brain(() => ({})));
  generated = () => ({});
  assert.ok(db.tr.some((t) => t.source === 'ai_fallback'), 'fixture: ' + say(r.errors) + say(r.processed));
  for (const t of [...db.tr, ...db.ex]) { if (t.enrichment_evidence?.job_publication) t.enrichment_evidence.job_publication.job_id = uuid(901); if (t.enrichment_evidence?.g7_publication) t.enrichment_evidence.g7_publication.job_id = uuid(901); }
  db.verdictRows.length = 0;
  if (!withExample) db.ex.length = 0;
  return db;
}
const CLASSES = (['lexeme', 'expression'] as const).flatMap((kind) => ([['uk'], ['en'], ['uk', 'en']] as ('uk' | 'en')[][]).map((langs) => ({ kind, langs, name: `${kind === 'lexeme' ? 'word' : 'expression'} ${langs.join('+')}` })));
const aiErrors = (r: any) => r.errors.map((e: any) => String(e.error));

for (const { kind, langs, name } of CLASSES) {
  test(`${name}: accepted old translation, the publication fails -> the next call publishes the same verdict, no model call`, async () => {
    const db = await oldContent(kind, langs, true);
    db.failPublish = 'connection reset by peer';
    const a = await step(db, kind, brain(() => ({})));
    assert.equal(a.review, 1, say(a)); assert.equal(a.generation, 0, say(a.calls)); assert.equal(a.writes, 1);
    assert.ok(aiErrors(a).every((e: string) => e.startsWith('AI_REVIEW_DEFERRED: error')), say(a.errors));
    assert.equal(isResidueRetryable(200, aiErrors(a)), true); assert.equal(continuationWaitOf(aiErrors(a)), null, 'counted as an attempt, not as a wait');
    const before = say(db.tr);
    db.failPublish = null;
    const b = await step(db, kind, brain(() => ({ uk: false, en: false, example: false })));
    assert.equal(b.review + b.generation, 0, say(b.calls)); assert.equal(b.writes, 1, say(b)); assert.equal(b.errors.length, 0, say(b.errors));
    assert.ok(b.log.every((x) => x !== 'd10_publish_word_guarded_v1'), 'published from its continuation: ' + b.log);
    assert.notEqual(say(db.tr), before, 'the row is really rewritten with the verdict of today');
    for (const l of langs) assert.ok(shown(db, l).some((t) => /старий|old/.test(t)), say(shown(db, l)));
  });

  test(`${name}: another call took the verdict -> the publication refuses, nothing is written`, async () => {
    const db = await oldContent(kind, langs, false);
    const rpc = db.client.rpc; const before = JSON.stringify(db.tr);
    db.client.rpc = async (n: string, a: any) => { if (/^d10_publish/.test(n)) for (const v of db.verdictRows) if (v.status === 'reviewed') v.claim_token = 'another call'; return rpc(n, a); };
    const a = await step(db, kind, brain(() => ({})));
    assert.equal(JSON.stringify(db.tr), before, 'nothing written'); assert.match(aiErrors(a).join(), /AI_REVIEW_DEFERRED: claimed/); assert.equal(a.generation, 0);
  });

  test(`${name}: accepted and published, the example failed technically -> the next call asks for the example only`, async () => {
    const db = await oldContent(kind, langs, false);
    const a = await step(db, kind, (c) => c.kind === 'generation' ? new Response('busy', { status: 503 }) : brain(() => ({}))(c));
    assert.equal(a.review, 1, say(a)); assert.ok(aiErrors(a).some((e: string) => /AI_REVIEW_DEFERRED: error/.test(e)), say(a.errors));
    const seen: any[] = [];
    const b = await step(db, kind, (c) => { if (c.kind === 'review') seen.push(...c.refs); return brain((x) => ({ uk: !x.missing.some((f: string) => f.startsWith('translation')), en: true }))(c); });
    assert.ok(seen.every((x) => x.missing.join() === 'example'), 'the published translation is not reviewed again: ' + say(seen.map((x) => x.missing)));
    assert.equal(b.generation, 1, say(b.calls)); assert.equal(db.ex.length, 1, say(b.errors)); assert.equal(b.errors.length, 0, say(b.errors));
    for (const l of langs) assert.ok(shown(db, l).some((t) => /старий|old/.test(t)), say(shown(db, l)));
  });

  test(`${name}: a changed basis -> the publication of this job is not trusted, the translation is reviewed again`, async () => {
    const db = await oldContent(kind, langs, false);
    await step(db, kind, (c) => c.kind === 'generation' ? new Response('busy', { status: 503 }) : brain(() => ({}))(c));
    db.basis = 'v2';
    if (kind === 'lexeme') { const rpc = db.client.rpc; db.client.rpc = async (n: string, a: any) => { const r = await rpc(n, a);
      if (n === 'd10_basis_read_v1' && a.p_kind === 'ordbokene_article') { r.data.meta = jsonb(r.data.meta); r.data.meta.payload.body.definitions[0].elements[0].content = 'granske noe nytt'; } return r; }; }
    const b = await step(db, kind, brain(() => ({})));
    assert.ok(b.calls.length > 0, 'a new decision on the new basis');
  });

  test(`${name}: refused old translation -> the next call neither reviews nor publishes it, it goes to the generation with the reason`, async () => {
    const db = await oldContent(kind, langs, false);
    const a = await step(db, kind, (c) => c.kind === 'generation' ? new Response('busy', { status: 503 }) : brain(() => ({ uk: false, en: false }))(c));
    assert.equal(a.review, 1, say(a.calls)); assert.equal(a.writes, 0, 'nothing published');
    let sent: any[] = []; const reviewed: any[] = [];
    const b = await step(db, kind, (c) => { if (c.kind === 'generation') sent = c.refs; else reviewed.push(...c.refs); return brain(() => ({}))(c); });
    assert.ok(reviewed.every((x) => !/старий|old/.test(JSON.stringify([x.answer.translation_ua, x.answer.translation_en].flat().filter((t) => !String(t).startsWith('lexin'))))), say(reviewed.map((x) => x.answer)));
    assert.match(JSON.stringify(sent), /refused by today's review/); assert.equal(b.errors.length, 0, say(b.errors));
    for (const l of langs) assert.deepEqual(shown(db, l), [`ai_fallback:${l === 'uk' ? 'робити новий переклад' : 'new translation'}`], 'the corrected proposal passes');
  });

  test(`${name}: the reviewer answers 503 to the old translation -> it waits, nothing is generated or written`, async () => {
    const db = await oldContent(kind, langs, true); const before = JSON.stringify([db.tr, db.ex]);
    const a = await step(db, kind, () => new Response('busy', { status: 503 }));
    assert.equal(a.generation, 0, say(a.calls)); assert.equal(a.writes, 0); assert.equal(JSON.stringify([db.tr, db.ex]), before);
    assert.ok(aiErrors(a).length === 1 && isResidueRetryable(200, aiErrors(a)), say(a.errors));
  });
}

for (const kind of ['lexeme', 'expression'] as const) {
  const word = kind === 'lexeme' ? 'word' : 'expression';
  test(`${word}: a new translation was accepted, the write failed -> published by the next call without a model call`, async () => {
    const db = database();
    db.failPublish = 'TypeError: fetch failed';
    const a = await step(db, kind, brain(() => ({})));
    assert.equal(a.generation, 1); assert.ok(isResidueRetryable(200, aiErrors(a)), say(a.errors)); assert.equal(db.tr.length, 0);
    db.failPublish = null;
    const b = await step(db, kind, brain(() => ({ uk: false })));
    assert.deepEqual(b.calls, [], 'no model call'); assert.equal(db.tr.length, 2, say(b.errors)); assert.equal(db.ex.length, 1);
  });
  for (const [title, fail] of [['503', () => new Response('busy', { status: 503 })], ['a timeout', () => { throw new DOMException('The operation was aborted due to timeout', 'TimeoutError'); }]] as const)
    test(`${word}: ${title} of the reviewer of a new translation -> the same proposal is reviewed later, not generated anew`, async () => {
      const db = database();
      const a = await step(db, kind, (c) => c.kind === 'review' ? fail() : brain(() => ({}))(c));
      assert.equal(a.generation, 1, say(a.calls)); assert.equal(a.writes, 0);
      assert.ok(aiErrors(a).length > 0 && (isResidueRetryable(200, aiErrors(a)) || continuationWaitOf(aiErrors(a))), say(a.errors));
      const b = await step(db, kind, brain(() => ({})));
      assert.equal(b.generation, 0, say(b.calls)); assert.equal(db.tr.length, 2, say(b.errors));
    });
  test(`${word}: the same refused new proposal returns -> refused from memory; another one is reviewed`, async () => {
    const db = database();
    const a = await step(db, kind, (c) => c.kind === 'generation' && lastOpenAi ? new Response('busy', { status: 503 }) : brain(() => ({ uk: false, en: false }))(c));
    assert.equal(a.translationReviews, 1, say(a.calls)); assert.equal(db.tr.length, 0);
    const b = await step(db, kind, (c) => { generated = () => lastOpenAi ? { translation_ua: ['робити виправлений переклад'], translation_en: ['corrected'], example_translation_ua: 'Вони хотіли робити виправлений переклад.', example_highlights_uk: ['робити виправлений переклад'] } : {}; return brain(() => ({}))(c); });
    generated = () => ({});
    assert.equal(b.translationReviews, 1, 'only the corrected proposal is reviewed: ' + say(b.calls)); assert.deepEqual(shown(db, 'uk'), ['ai_fallback:робити виправлений переклад'], say(b.errors));
  });
  test(`${word}: the old example refused once -> the next calls of the job never keep it and do not review it again`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true);
    const a = await step(db, kind, (c) => c.kind === 'generation' ? new Response('busy', { status: 503 }) : brain((x) => ({ example: !x.missing.includes('example') }))(c));
    assert.equal(a.review, 2, 'the pair with its example, then the translation alone: ' + say(a.calls));
    const asked: any[] = [];
    const b = await step(db, kind, (c) => { if (c.kind === 'review') asked.push(...c.refs); return brain(() => ({}))(c); });
    assert.ok(asked.every((x) => !/старий/.test(x.answer.example_translation_ua)), 'the refused example is not offered again: ' + say(asked.map((x) => x.answer)));
    assert.equal(b.review, 1, say(b.calls)); assert.match(db.ex[0].translation_uk, /новий/); assert.match(shown(db, 'uk')[0], /старий/);
  });
  test(`${word}: only the example is open, its review fails (503) or its write fails -> it waits, no new example`, async () => {
    for (const mode of ['review', 'write'] as const) {
      const db = await oldContent(kind, ['uk', 'en'], true);
      for (const t of db.tr) t.source = 'lexin';   // both languages are covered by the dictionary: the example alone is asked
      const before = JSON.stringify(db.ex);
      if (mode === 'write') db.failPublish = 'connection closed before message completed';
      const a = await step(db, kind, mode === 'review' ? () => new Response('busy', { status: 503 }) : brain(() => ({})));
      assert.equal(a.generation, 0, mode + say(a.calls)); assert.equal(JSON.stringify(db.ex), before); assert.ok(isResidueRetryable(200, aiErrors(a)), say(a.errors));
      assert.ok(a.errors.every((e: any) => e.id === CARD[kind]), 'the error names its card');
      db.failPublish = null;
      const b = await step(db, kind, brain(() => ({ example: mode === 'review' })));
      assert.equal(b.generation, 0, mode + say(b.calls)); assert.equal(b.review, mode === 'review' ? 1 : 0, mode); assert.match(db.ex[0].translation_uk, /старий/); assert.equal(b.errors.length, 0, say(b.errors));
    }
  });
  test(`${word}: a dictionary example waits for its failed review, no AI example is made instead`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], false);
    for (const t of db.tr) t.source = 'lexin';
    db.ex.push({ id: uuid(60), [kind === 'lexeme' ? 'lexeme_id' : 'expression_id']: CARD[kind], language_code: 'nb', source: 'lexin', sense_class: 'unknown', example_text: NB[kind], translation_uk: 'Словниковий приклад.', enrichment_evidence: {}, updated_at: '2026-01-01' });
    const a = await step(db, kind, () => new Response('busy', { status: 503 }));
    assert.equal(a.generation, 0, say(a.calls)); assert.ok(isResidueRetryable(200, aiErrors(a)) && a.errors[0].id === CARD[kind], say(a.errors));
  });
  test(`${word}: the translation passed, the new example did not, the write failed -> the translation is published later, not generated`, async () => {
    const db = database();
    db.failPublish = 'connection reset by peer';
    const a = await step(db, kind, brain((x) => ({ example: !x.missing.includes('example') })));
    assert.equal(db.tr.length, 0); assert.ok(aiErrors(a).some((e: string) => /AI_REVIEW_DEFERRED: error/.test(e)), say(a.errors));
    db.failPublish = null;
    const missing: any[] = [];
    const b = await step(db, kind, (c) => { missing.push(...c.refs.map((x) => `${c.kind}:${x.missing}`)); return brain(() => ({}))(c); });
    assert.equal(db.tr.length, 2, say(b.errors)); assert.equal(db.ex.length, 1, say(b.errors));
    assert.ok(missing.every((x) => !x.includes('translation')), 'only the example is generated and reviewed: ' + missing);
  });
}

test('neighbours: the failed item waits, the other card of the call is finished', async () => {
  const db = database(); db.words[other] = 'undersøke';
  const rpc = db.client.rpc;
  db.client.rpc = async (n: string, a: any) => /^d10_publish_word/.test(n) && a.p_lexeme_id === CARD.lexeme ? { data: null, error: { message: 'connection reset by peer' } } : rpc(n, a);
  const r = await step(db, 'lexeme', brain(() => ({})), [candidate('lexeme'), candidate('lexeme', other, 'undersøke')]);
  assert.ok(r.errors.length === 1 && r.errors[0].id === CARD.lexeme, say(r.errors)); assert.equal(db.tr.filter((t) => t.lexeme_id === other).length, 2);
});
test('a definite publication error stays the item\'s own error and is not retried', async () => {
  for (const kind of ['lexeme', 'expression']) { const db = database(); db.failPublish = 'new row violates check constraint "x"';
    const r = await step(db, kind, brain(() => ({}))); assert.ok(r.errors.length === 1 && /check constraint/.test(aiErrors(r)[0]), say(r.errors)); assert.equal(isResidueRetryable(200, aiErrors(r)), false, say(r.errors)); }
});
test('a full audit in a NEW job reviews the translation again: the memory belongs to one job', async () => {
  const db = await oldContent('lexeme', ['uk', 'en'], true);
  const r = await step(db, 'lexeme', brain(() => ({}))); assert.equal(r.review, 1); assert.equal(r.generation, 0);
});

// ---------------------------------------------------------------- C-1215-03: one card is never paid for again and again
// the rules of job-enrichment-batch-worker until the item is final: at most 3 attempts, at most 8 free waits
async function queue(db: DB, kind: string, react: (c: Call, n: number) => any, before?: (n: number) => void) {
  let attempts = 0, waits = 0, paid = 0, reviews = 0, calls = 0, end = 'endless';
  for (let n = 0; n < 20; n++) {
    before?.(n); const r = await step(db, kind, (c) => react(c, n)); calls++; paid += r.review + r.generation; reviews += r.review;
    const e = aiErrors(r); if (!e.length) { end = 'done'; break; }
    const w = continuationWaitOf(e);
    if (w) { if (w.counts && ++waits > 8) { end = 'waits'; break; } }
    else if (isResidueRetryable(200, e)) { if (++attempts >= 3) { end = 'attempts'; break; } }
    else { end = 'final'; break; }
  }
  return { end, calls, paid, reviews, attempts, waits };
}
const failing = (db: DB, times: number, message = 'AI_BASIS_CHANGED: x') => { const rpc = db.client.rpc; let left = times;
  db.client.rpc = async (n: string, a: any) => /^d10_publish/.test(n) && left-- > 0 ? { data: null, error: { message } } : rpc(n, a); };
for (const kind of ['lexeme', 'expression'] as const) {
  test(`loops, ${kind}: a published translation the next call does not recognise (slå av, 14.12.2026) is not reviewed again`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], false);
    const r = await queue(db, kind, (c, n) => c.kind === 'generation' && !n ? new Response('busy', { status: 503 }) : brain(() => ({}))(c),
      () => { for (const t of db.tr) { delete t.enrichment_evidence?.job_publication; delete t.enrichment_evidence?.g7_publication; } });
    assert.deepEqual(r, { end: 'done', calls: 2, paid: 4, reviews: 2, attempts: 1, waits: 0 });   // the pair once, the example once; two generations
  });
  test(`loops, ${kind}: the old example was published, the call died -> its repetition pays nothing`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true); for (const t of db.tr) t.source = 'lexin';
    await step(db, kind, brain(() => ({}))); const r = await queue(db, kind, brain(() => ({ example: false })));
    assert.deepEqual([r.end, r.calls, r.paid], ['done', 1, 0]);
  });
  test(`loops, ${kind}: the basis "changed" at the publication and is the same again -> the paid verdict is published`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true); failing(db, 1);
    const r = await queue(db, kind, brain(() => ({}))); assert.deepEqual([r.end, r.calls, r.reviews], ['done', 2, 1]);
  });
  test(`loops, ${kind}: the publication never succeeds -> three attempts, one paid review`, async () => {
    for (const message of ['AI_BASIS_CHANGED: x', 'connection reset by peer']) { const db = await oldContent(kind, ['uk', 'en'], true); failing(db, 99, message);
      const r = await queue(db, kind, brain(() => ({}))); assert.deepEqual([r.end, r.calls, r.paid], ['attempts', 3, 1], message); }
  });
  test(`loops, ${kind}: every proposal is refused and the second attempt is left for the next call -> three attempts`, async () => {
    const db = database(); const real = Date.now; let shift = 0, k = 0; Date.now = () => real() + shift;
    try {
      const r = await queue(db, kind, (c) => { if (c.kind === 'review') shift += 19000;
        if (c.kind === 'generation') { k++; generated = () => ({ translation_ua: ['варіант ' + k], translation_en: ['variant ' + k], example_translation_ua: 'Вони хотіли варіант ' + k, example_highlights_uk: ['варіант ' + k] }); }
        return brain(() => ({ uk: false, en: false, example: false }))(c); });
      assert.deepEqual([r.end, r.calls, r.waits], ['attempts', 3, 0]); assert.ok(r.paid <= 6, say(r));
    } finally { Date.now = real; generated = () => ({}); }
  });
}
test('a wait is free: only an unpaid deferral or a verdict another call holds; every paid loss is an attempt', () => {
  const d = (c: string) => [`AI_REVIEW_DEFERRED: ${c} - x (temporarily unavailable, the item is not written)`];
  assert.equal(continuationWaitOf(d('budget'))?.kind, 'budget'); assert.equal(continuationWaitOf(d('claimed'))?.kind, 'claimed');
  for (const e of [d('error'), d('short_timeout'), ['AI_RETRY_NEXT_CALL: x (temporarily unavailable)']]) { assert.equal(continuationWaitOf(e), null); assert.equal(isResidueRetryable(200, e), true); }
});

// ---------------------------------------------------------------- C-1215-04: gå over styr, audit 8c226662 (15.12.2026)
// an expression (and a word) with one language from the dictionary: only the other one is asked for
for (const kind of ['lexeme', 'expression'] as const) for (const asked of ['uk', 'en'] as const) {
  const other = asked === 'uk' ? 'en' : 'uk', kept = `lexin ${other}`;
  const fresh = () => { const db = database(); db.tr.push({ id: uuid(50), [kind === 'lexeme' ? 'lexeme_id' : 'expression_id']: CARD[kind], card: kind === 'lexeme' ? CARD[kind] : uuid(22), language_code: other, translation: kept,
    translation_type: kind === 'lexeme' ? 'primary' : 'expression_primary', translation_rank: 1, source: 'lexin', enrichment_evidence: null }); return db; };
  test(`own write, ${kind} ${asked}: the translation is written, then its example in the same call - the own write is no foreign change`, async () => {
    const run = async () => { const db = fresh(); let n = 0;
      const r = await queue(db, kind, (c) => brain((x) => ({ example: !(x.missing.length > 1 && x.missing.includes('example')) || n++ > 0 }))(c)); return { db, r }; };
    const { db, r } = await run();
    assert.equal(r.end, 'done', say(r)); assert.equal(r.calls, 1, say(r)); assert.equal(db.ex.length, 1);
    if (kind === 'expression') { refreshExpressionCard = false;   // the database function before C-1215-04
      try { const old = await run(); assert.ok(old.r.calls > 1, 'reproduces the live failure: ' + say(old.r)); } finally { refreshExpressionCard = true; } }
  });
  test(`retained language, ${kind} ${asked}: every review judges the pair the card shows, never the generator's own ${other}`, async () => {
    const db = fresh(); const pairs: string[] = [];
    const r = await queue(db, kind, (c) => { if (c.kind === 'review') for (const x of c.refs) pairs.push(String(x.answer?.[other === 'en' ? 'translation_en' : 'translation_ua'])); return brain(() => ({}))(c); });
    assert.equal(r.end, 'done', say(r)); assert.ok(pairs.length > 0 && pairs.every((p) => p === kept), say(pairs));
    assert.deepEqual(shown(db, other), [`lexin:${kept}`], 'the dictionary translation is untouched');
  });
  test(`retained language, ${kind} ${asked}: just published, the example failed technically -> recognised, not reviewed again`, async () => {
    const db = fresh(); let reviews = 0;
    const r = await queue(db, kind, (c, n) => { if (c.kind === 'review' && c.refs.some((x) => x.missing.some((f: string) => f.startsWith('translation')))) reviews++;
      if (c.kind === 'generation' && !n && c.refs.every((x) => x.missing.join() === 'example')) return new Response('busy', { status: 503 });
      return brain((x) => ({ example: !(x.missing.length > 1) }))(c); });
    assert.equal(r.end, 'done', say(r)); assert.ok(reviews <= 2, 'the pair with its example and the translation alone, once: ' + reviews);
  });
}

for (const kind of ['lexeme', 'expression'] as const) test(`C-1216-01, ${kind}: a Cyrillic "Norwegian" example is refused without a paid review of it, the card is finished`, async () => {
  const db = database(); let k = 0; const paidFor: string[] = [];
  const r = await queue(db, kind, (c) => { if (c.kind === 'review') for (const x of c.refs) if (x.missing.includes('example')) paidFor.push(String(x.answer.example_nb));
    if (c.kind === 'generation') { k++; generated = () => k === 1 ? { example_nb: 'Економіка пішла не за планом.', example_highlights_nb: ['Економіка'] } : {}; } return brain(() => ({}))(c); });
  generated = () => ({});
  assert.equal(r.end, 'done', say(r)); assert.ok(paidFor.every((e) => !/\p{Script=Cyrillic}/u.test(e)), say(paidFor)); assert.equal(db.ex.length, 1); assert.ok(r.paid <= 5, say(r));
});

// ---------------------------------------------------------------- C-1216-02 (R-EN): gå over styr c908cebb, stevne / beherske 8c226662
// the card keeps a Lexin English of ANOTHER sense: the Ukrainian is judged by its own basis, published and never retired for it
const plainTest = test;
const paidUnmarked: Record<string, number> = {};
const otherSense = (c: Call, ukOk: (x: any) => boolean, exampleOk: (x: any) => boolean = () => true) => verdicts(c, (x) => ({ example: exampleOk(x) })).map((v, i) => {
  const asked = c.refs[i].missing.includes('translation_ua'); if (!asked) return v; const uk = ukOk(c.refs[i]);
  return { ...v, language_pair_supported: false, same_selected_sense: false, en_scope_supported: false, meaning_en: false, uk_scope_supported: uk, meaning_uk: uk, translation_supported: uk, supported: false,
    reason: 'the English is of another sense', quality_reason: 'the English is of another sense', translation_reason: 'the English is of another sense',
    translation_pairs: v.translation_pairs.map((p: any) => ({ ...p, uk_supported: uk, en_supported: false, same_sense: false })) }; });
const lexinEnglish = (db: DB, kind: string) => db.tr.push({ id: uuid(50), [kind === 'lexeme' ? 'lexeme_id' : 'expression_id']: CARD[kind], card: kind === 'lexeme' ? CARD[kind] : uuid(22), language_code: 'en', translation: 'summons',
  translation_type: kind === 'lexeme' ? 'primary' : 'expression_primary', translation_rank: 1, source: 'lexin', enrichment_evidence: null });
const conflictOf = (db: DB) => db.tr.find((t) => t.language_code === 'uk')?.enrichment_evidence?.review?.retained_language_conflict;
for (const kind of ['lexeme', 'expression'] as const) {
  const test = (name: string, run: () => Promise<void>) => plainTest(name, async () => { ownExplanation = true; try { await run(); } finally { ownExplanation = false; } });
  test(`R-EN, ${kind}: the earlier Ukrainian is right, the Lexin English is of another sense -> kept, not retired, not generated anew`, async () => {
    const db = await oldContent(kind, ['uk'], true); const before = shown(db, 'uk');
    const r = await step(db, kind, (c) => c.kind === 'review' ? reply(c, otherSense(c, () => true)) : reply(c, proposals(c)));
    assert.equal(r.errors.length, 0, say(r.errors)); assert.ok(!r.log.includes('RETIRE')); assert.equal(r.generation, 0, say(r.calls)); assert.equal(r.review, 1);
    assert.deepEqual(shown(db, 'uk'), before); assert.deepEqual(shown(db, 'en'), ['lexin:lexin en'], 'the dictionary row is untouched');
    assert.equal(conflictOf(db)?.value, 'lexin en'); assert.equal(conflictOf(db)?.entry_id, '5');
  });
  test(`R-EN, ${kind}: a new Ukrainian is published next to that English, its example is compared with the Ukrainian alone`, async () => {
    const db = database(); lexinEnglish(db, kind); const english: string[] = [];
    let n = 0;
    const r = await queue(db, kind, (c) => { if (c.kind === 'review') for (const x of c.refs) if (x.missing.join() === 'example') english.push(JSON.stringify(x));
      return c.kind === 'review' ? reply(c, otherSense(c, () => true, (x) => x.missing.length === 1 || n++ > 0)) : reply(c, proposals(c)); });
    assert.equal(r.end, 'done', say(r)); assert.deepEqual(shown(db, 'uk'), ['ai_fallback:робити новий переклад']); assert.equal(db.ex.length, 1); assert.equal(conflictOf(db)?.value, 'summons');
    assert.ok(english.length > 0 && english.every((e) => !e.includes('summons')), say(english));
  });
  test(`R-EN, ${kind}: the example is asked for in a later call -> still compared with the Ukrainian alone`, async () => {
    const db = database(); lexinEnglish(db, kind);
    await queue(db, kind, (c) => c.kind === 'review' ? reply(c, otherSense(c, () => true)) : reply(c, proposals(c)));
    db.ex.length = 0; const seen: string[] = [];
    const r = await step(db, kind, (c) => { if (c.kind === 'review') for (const x of c.refs) seen.push(x.missing.join() + JSON.stringify([x.answer.translation_en ?? [], JSON.stringify(x.context).includes('summons')]));
      return brain(() => ({}))(c); });
    assert.equal(r.errors.length, 0, say(r.errors)); assert.equal(db.ex.length, 1); assert.deepEqual(seen, ['example[[],false]'], say(seen));
  });
  test(`R-EN, ${kind}: the Ukrainian itself is wrong -> refused, retired as before`, async () => {
    const db = await oldContent(kind, ['uk'], true);
    const r = await queue(db, kind, (c) => c.kind === 'review' ? reply(c, otherSense(c, () => false)) : reply(c, proposals(c)));
    assert.notEqual(r.end, 'done', say(r)); assert.ok(!shown(db, 'uk').includes('ai_fallback:робити новий переклад')); assert.equal(conflictOf(db), undefined);
  });
  test(`R-EN, ${kind}: accepted, the publication fails -> published later without a second payment, the conflict kept`, async () => {
    const db = await oldContent(kind, ['uk'], true); failing(db, 1);
    const r = await queue(db, kind, (c) => c.kind === 'review' ? reply(c, otherSense(c, () => true)) : reply(c, proposals(c)));
    assert.deepEqual([r.end, r.reviews], ['done', 1], say(r)); assert.equal(conflictOf(db)?.value, 'lexin en');
  });
}

// ---------------------------------------------------------------- C-1216-03: audit 7c2382e6, stevne - the English spoils the verdict about the Ukrainian
// The reviewer that SEES the English refuses the Ukrainian; without the English it answers about the Ukrainian itself.
for (const kind of ['lexeme', 'expression'] as const) {
  const test = (name: string, run: () => Promise<void>) => plainTest(name, async () => { ownExplanation = true; try { await run(); } finally { ownExplanation = false; } });
  const sees = (x: any) => /lexin en|summons/.test(JSON.stringify([x.context, x.answer?.translation_en ?? []]));
  // own = the named checks of the Ukrainian fail as well (Gemini); otherwise only the overall flag (Luna)
  const spoiled = (c: Call, own: boolean, really: boolean) => otherSense(c, () => true).map((v, i) => !c.refs[i].missing.includes('translation_ua') ? v
    : !sees(c.refs[i]) ? verdicts({ ...c, refs: [c.refs[i]] }, () => ({ uk: really }))[0]
    : { ...v, translation_supported: false, meaning_uk: false, ...(own ? { uk_scope_supported: false, uk_well_formed: false, translation_pairs: v.translation_pairs.map((p: any) => ({ ...p, uk_supported: false })) } : {}) });
  const owns = [false];   // C-1218-08: no Gemini review any more; the named checks of gpt-6-luna are a clear answer (below)
  for (const own of owns) {
    test(`C-1216-03, ${kind}: a refusal spoiled by the English (${own ? 'named checks' : 'overall flag'}) -> one review without it, the earlier Ukrainian is kept`, async () => {
      const db = await oldContent(kind, ['uk'], true); const before = shown(db, 'uk');
      const r = await step(db, kind, (c) => c.kind === 'review' ? reply(c, spoiled(c, own, true)) : reply(c, proposals(c)));
      assert.equal(r.errors.length, 0, say(r.errors)); assert.deepEqual([r.review, r.generation], [2, 0], say(r.calls)); assert.ok(!r.log.includes('RETIRE'));
      assert.deepEqual(shown(db, 'uk'), before); assert.equal(conflictOf(db)?.value, 'lexin en');
      const again = await step(db, kind, brain(() => ({ uk: false }))); assert.equal(again.translationReviews + again.generation, 0, 'the same job does not pay for the translation again: ' + say(again.calls));
    });
    test(`C-1216-03, ${kind}: the Ukrainian is wrong without the English too (${own ? 'named checks' : 'overall flag'}) -> refused`, async () => {
      const db = await oldContent(kind, ['uk'], true);
      const r = await queue(db, kind, (c) => c.kind === 'review' ? reply(c, spoiled(c, own, false)) : reply(c, proposals(c)));
      assert.notEqual(r.end, 'done', say(r)); assert.equal(conflictOf(db), undefined); assert.ok(r.paid <= 8, say(r));
    });
  }
  test(`C-1218-08, ${kind}: gpt-6-luna names the fault of the Ukrainian itself -> a clear answer, no second review`, async () => {
    const db = await oldContent(kind, ['uk'], true);
    const r = await step(db, kind, (c) => c.kind === 'review' ? reply(c, spoiled(c, true, true)) : new Response('busy', { status: 503 }));
    assert.equal(r.review, 1, say(r.calls)); assert.equal(conflictOf(db), undefined);
  });
  test(`C-1216-03, ${kind}: the review without the English answers 503 -> the item waits, nothing is retired or generated`, async () => {
    const db = await oldContent(kind, ['uk'], true); const before = say(db.tr);
    const r = await step(db, kind, (c) => c.kind === 'review' && c.refs.some((x) => !sees(x)) ? new Response('busy', { status: 503 })
      : c.kind === 'review' ? reply(c, spoiled(c, false, true)) : reply(c, proposals(c)));
    assert.equal(r.generation, 0, say(r.calls)); assert.equal(say(db.tr), before); assert.ok(aiErrors(r).length === 1 && /AI_REVIEW_DEFERRED: error/.test(aiErrors(r)[0]), say(r.errors));
    // C-1217-14: the first, paid review is kept - the next call asks only without the English
    const next = await step(db, kind, (c) => c.kind === 'review' ? reply(c, spoiled(c, false, true)) : reply(c, proposals(c)));
    assert.deepEqual([next.translationReviews, next.generation, next.errors.length], [1, 0, 0], 'C-1217-14: ' + say([next.calls, next.errors])); assert.equal(conflictOf(db)?.value, 'lexin en');
  });
}

// ---------------------------------------------------------------- C-1216-05: stevne - the Lexin entry of the selected sense is chosen, its translation is ready
for (const kind of ['lexeme', 'expression'] as const) {
  const test = (name: string, run: () => Promise<void>) => plainTest(name, async () => { ownExplanation = true; lexinGloss = { 17491: 'gå til rettssak mot; kall inn som vitne', 31079: 'seile eller gå framover' }; matchCalls = 0;
    entryMatch = (e) => e.entry_id === '31079' ? 'same' : 'other';
    try { await run(); } finally { ownExplanation = false; lexinGloss = { 5: 'samme bruk som i artikkelen' }; entryMatch = () => 'same'; } });
  const lexin = (db: DB, translation: string, source_entry_id: number) => db.tr.push({ id: uuid(source_entry_id), [kind === 'lexeme' ? 'lexeme_id' : 'expression_id']: CARD[kind], card: kind === 'lexeme' ? CARD[kind] : uuid(22), language_code: 'en', translation,
    source_entry_id, translation_type: kind === 'lexeme' ? 'primary' : 'expression_primary', translation_rank: 1, source: 'lexin', enrichment_evidence: null });
  const nextJob = (db: DB) => { for (const t of [...db.tr, ...db.ex]) for (const k of ['job_publication', 'g7_publication']) if (t.enrichment_evidence?.[k]) t.enrichment_evidence[k].job_id = uuid(901); db.verdictRows.length = 0; };
  const both = () => { const db = database(); lexin(db, 'summons', 17491); lexin(db, 'head for', 31079); return db; };
  test(`C-1216-05, ${kind}: of two ready Lexin translations the one of the selected sense is used, whatever their order`, async () => {
    const db = both(); const seen: string[] = [];
    const r = await queue(db, kind, (c) => { seen.push(JSON.stringify(c.refs)); return brain(() => ({}))(c); });
    assert.equal(r.end, 'done', say(r)); assert.deepEqual(db.bindings[CARD[kind]].accepted, ['31079']); assert.equal(matchCalls, 1);
    assert.ok(seen.every((x) => !x.includes('summons')), 'the other entry reaches neither the generator nor a reviewer: ' + say(seen)); assert.ok(seen.some((x) => x.includes('head for')));
    assert.ok(seen.every((x) => !/rettssak|seile eller/.test(x)), 'the Lexin explanations are only the key of the choice');
    assert.ok(/rettssak/.test(matchInput) && !/summons|head for|новий/.test(matchInput), 'Norwegian against Norwegian only');
    assert.deepEqual(shown(db, 'en').sort(), ['lexin:head for', 'lexin:summons'], 'the rows stay'); assert.ok(shown(db, 'uk').length === 1);
    nextJob(db); const audit = await step(db, kind, brain(() => ({}))); assert.equal(audit.review, 1, 'fixture: the next audit reviews again ' + say(audit.calls)); assert.equal(matchCalls, 1, 'the same explanations are not paid for again');
  });
  test(`C-1216-05, ${kind}: no entry is proven -> the Ukrainian is checked and published alone, no AI English, in one job without a second payment`, async () => {
    for (const verdict of ['other', 'unclear']) { entryMatch = () => verdict; const db = both(); const seen: string[] = [];
      const r = await queue(db, kind, (c) => { seen.push(JSON.stringify(c.refs)); return brain(() => ({}))(c); });
      assert.equal(r.end, 'done', say(r)); assert.deepEqual(shown(db, 'uk'), ['ai_fallback:робити новий переклад']); assert.ok(!db.tr.some((t) => t.language_code === 'en' && t.source === 'ai_fallback'));
      assert.deepEqual(db.bindings[CARD[kind]].accepted, []); assert.ok(seen.every((x) => !/summons|head for/.test(x)), say(seen));
      const again = await step(db, kind, brain(() => ({ uk: false }))); assert.equal(again.translationReviews + again.generation, 0, say(again.calls)); }
  });
  test(`C-1216-05, ${kind}: the earlier Ukrainian is kept when no English is proven`, async () => {
    entryMatch = () => 'other'; const db = await oldContent(kind, ['uk'], true); for (const t of db.tr) if (t.source === 'lexin') Object.assign(t, { source_entry_id: 17491, translation: 'summons' });
    for (const k of Object.keys(db.bindings)) delete db.bindings[k]; const before = shown(db, 'uk');
    const r = await step(db, kind, brain(() => ({}))); assert.equal(r.errors.length, 0, say(r.errors)); assert.deepEqual([r.review, r.generation], [1, 0], say(r.calls)); assert.deepEqual(shown(db, 'uk'), before); assert.ok(!r.log.includes('RETIRE'));
  });
  test(`C-1216-05, ${kind}: an entry without any explanation is not proven and costs no call; a changed explanation is judged again`, async () => {
    lexinGloss = {}; const db = both(); await queue(db, kind, brain(() => ({}))); assert.equal(matchCalls, 0); assert.deepEqual(db.bindings[CARD[kind]].accepted, []);
    nextJob(db); lexinGloss = { 31079: 'seile eller gå framover' }; await step(db, kind, brain(() => ({})), [{ ...candidate(kind) }]); assert.equal(matchCalls, 1); assert.deepEqual(db.bindings[CARD[kind]].accepted, ['31079']);
  });
  test(`C-1216-05, ${kind}: the matching fails or answers incompletely -> the card waits, nothing is generated, retired or hidden`, async () => {
    for (const bad of [() => new Response('busy', { status: 503 }), () => openAi([])]) { const db = await oldContent(kind, ['uk'], true); for (const k of Object.keys(db.bindings)) delete db.bindings[k]; for (const t of db.tr) if (t.source === 'lexin') t.source_entry_id = 5;
      lexinGloss = { 5: 'noe nytt' }; const before = say(db.tr); const saved = (globalThis as any).fetch; (globalThis as any).fetch = async (u: any, i: any) => /lexin_entry_match/.test(String(i?.body)) ? bad() : saved(u, i);
      try { const r = await step(db, kind, brain(() => ({}))); assert.equal(r.review + r.generation, 0, say(r.calls)); assert.ok(/AI_REVIEW_DEFERRED: error/.test(aiErrors(r)[0] ?? ''), say(r.errors)); assert.equal(isResidueRetryable(200, aiErrors(r)), true); assert.equal(say(db.tr), before); assert.deepEqual(db.bindings, {}); }
      finally { (globalThis as any).fetch = saved; } }
  });
}

// ---------------------------------------------------------------- C-1216-07: audit 288a07b6, sette pels - a right but long old translation and no good new one
for (const kind of ['lexeme', 'expression'] as const) for (const [fault, kept] of [['retold', true], ['meaning', false], ['added', false]] as const) {
  plainTest(`C-1216-07, ${kind}: the old translation is refused (${fault}), the new one too -> the old one stays${kept ? '' : ', marked unconfirmed (C-1216-13)'}`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true); const before = shown(db, 'uk'); let marked = 0, paid = 0;
    const own = (c: Call) => verdicts(c, () => ({})).map((v: any, i: number) => {
      const old = c.refs[i].answer?.translation_ua?.[0] === 'робити старий переклад';
      const scope = false, form = true;   // C-1216-08: as the live reviewer answers - the flags are the same for a long and for a wrong translation
      return { ...v, translation_supported: false, supported: false, meaning_uk: scope, natural_uk: form, uk_scope_supported: scope, uk_well_formed: form, en_scope_supported: false, meaning_en: false,
        refusal_kind: old ? (fault === 'added' ? 'retold' : fault) : 'meaning', added_content: old && fault === 'added' ? 'сидіти' : '', quality_reason: 'q', reason: 'r', translation_reason: 't',
        translation_pairs: v.translation_pairs.map((p: any) => ({ ...p, uk_supported: scope, uk_well_formed: form, en_supported: false, reason: 'p' })) }; });
    for (let n = 0; n < 4; n++) { const r = await step(db, kind, (c) => c.kind === 'review' ? reply(c, own(c)) : reply(c, proposals(c))); if (r.log.includes('MARK')) marked++; assert.ok(!r.log.includes('RETIRE')); paid += r.generation + r.review; }
    assert.equal(marked > 0, !kept, 'marked ' + marked); paidUnmarked[kind] ??= paid; assert.equal(paid, paidUnmarked[kind], 'the mark costs nothing more than the same refusal without it');
    assert.equal(db.tr.some((t) => t.enrichment_evidence?.g7_unconfirmed), !kept); assert.deepEqual(shown(db, 'uk'), before);
    if (kept) return;   // C-1216-13: the next analysis - an accepted review (of the old one) or an accepted new one ends the mark
    for (const uk of [true, false]) { const next = { ...database() }; next.tr.push(...structuredClone(db.tr)); next.ex.push(...structuredClone(db.ex));
      for (const t of [...next.tr, ...next.ex]) for (const p of ['job_publication', 'g7_publication']) if (t.enrichment_evidence?.[p]) t.enrichment_evidence[p].job_id = uuid(901);
      await queue(next, kind, uk ? brain(() => ({})) : brain((x: any) => ({ uk: x.answer?.translation_ua?.[0] !== 'робити старий переклад' })));
      assert.ok(!next.tr.some((t) => t.enrichment_evidence?.g7_unconfirmed), say(next.tr)); assert.equal(shown(next, 'uk').length, 1);
      assert.equal(shown(next, 'uk')[0], uk ? before[0] : 'ai_fallback:робити новий переклад'); }
  });
}

// C-1216-18 / D108: the mark «not confirmed» follows the FINAL verdict of the item in the job, not the number of calls.
// `slow` = the second attempt does not fit into the call (> 18 s), as stå elg in the audit 06862b39.
const realNow = Date.now;
async function slowStep(db: DB, kind: string, final: boolean, react: (c: Call) => Response | Promise<Response>) {
  let shift = 0, made = false; Date.now = () => realNow() + shift;
  try {
    return await step(db, kind, async (c) => { const out = await react(c); if (c.kind === 'generation') { made = true;
      // C-1217-14: the example accepted alone in an earlier call is not reviewed again, the generation is then the slow part
      if (kind === 'lexeme' || db.verdictRows.some((r: any) => r.path === 'example')) shift = 19000; } else if (made && c.kind === 'review') shift = 19000; return out; },
      [{ ...candidate(kind), finalAttempt: final }]);
  } finally { Date.now = realNow; }
}
const refusedAll = brain(() => ({ uk: false, en: false }));
const marks = (db: DB) => db.tr.filter((t) => t.source === 'ai_fallback' && t.enrichment_evidence?.g7_unconfirmed).length;
for (const { kind, langs, name } of CLASSES) {
  test(`D108 ${name}: refused in separate calls -> no mark before the last attempt, the mark with it, nothing removed`, async () => {
    const db = await oldContent(kind, langs, false);
    for (const n of [1, 2]) {
      const r = await slowStep(db, kind, false, refusedAll);
      assert.ok(aiErrors(r).some((e: string) => e.startsWith('AI_RETRY_NEXT_CALL')), say(r.errors));
      assert.equal(marks(db), 0, 'attempt ' + n + ' is not final');
    }
    const last = await slowStep(db, kind, true, refusedAll);
    assert.equal(marks(db), langs.length, say(last.errors));
    assert.ok(last.processed.some((p: any) => p.old_translation_unconfirmed === true), say(last.processed));
    assert.ok(aiErrors(last).every((e: string) => !e.startsWith('AI_RETRY_NEXT_CALL')), 'the real verdict is recorded: ' + say(last.errors));
    assert.equal(isResidueRetryable(200, aiErrors(last)), false);
    assert.ok(!last.log.includes('RETIRE'));
    for (const l of langs) assert.ok(shown(db, l).some((t) => /старий|old/.test(t)), say(shown(db, l)));
  });
  test(`D108 ${name}: the last attempt ends technically -> the old status stays, a technical error is recorded`, async () => {
    const db = await oldContent(kind, langs, false);
    await slowStep(db, kind, false, refusedAll);
    const before = JSON.stringify(db.tr);
    const last = await slowStep(db, kind, true, (c) => c.kind === 'generation' ? new Response('busy', { status: 503 }) : refusedAll(c));
    assert.equal(marks(db), 0); assert.equal(JSON.stringify(db.tr), before); assert.ok(last.errors.length > 0);
  });
  test(`D108 ${name}: a marked translation replaced by an accepted one loses the mark`, async () => {
    const db = await oldContent(kind, langs, false);
    await slowStep(db, kind, true, refusedAll);
    assert.equal(marks(db), langs.length);
    db.verdictRows.length = 0;
    generated = () => ({ translation_ua: ['робити інший переклад'], translation_en: ['another one'], example_translation_ua: 'Вони хотіли робити інший переклад.', example_highlights_uk: ['робити інший переклад'] });
    const r = await step(db, kind, brain((x) => /старий|old/.test(JSON.stringify(x.answer)) ? { uk: false, en: false } : {}));
    generated = () => ({});
    assert.equal(marks(db), 0, say(r.errors));
    for (const l of langs) assert.ok(shown(db, l).some((t) => /інший|another/.test(t)), say(shown(db, l)));
  });
}
test('D108: which attempt is the last one of the job (3 counted attempts)', async () => {
  (globalThis as any).__fakeSupabase ??= { from: () => ({}), rpc: async () => ({ data: null, error: null }) };
  const B = await import('../job-enrichment-batch-worker/index.ts');
  assert.deepEqual([undefined, 0, 1, 2, 3].map((n) => B.isLastAttempt(n)), [false, false, false, true, true]);
});

// ---- C-1217-08 / 09 (17.12.2026)
for (const kind of ['lexeme', 'expression'] as const) {
  const noVerdict = (c: Call) => c.kind === 'review' ? reply(c, verdicts(c, () => ({})).map((v) => ({ ...v, supported: false, example_supported: false,
    reason: 'The Norwegian example is missing.', translation_pairs: [] }))) : brain(() => ({}))(c);
  test(`C-1217-08 ${kind}: an answer that judges no translation replaces nothing: the old one waits (live: rangle)`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], false), before = JSON.stringify(db.tr);
    const a = await step(db, kind, noVerdict);
    assert.deepEqual([a.generation, a.writes, JSON.stringify(db.tr) === before, db.log.includes('MARK')], [0, 0, true, false], say(a.calls));
    assert.ok(aiErrors(a).length === 1 && isResidueRetryable(200, aiErrors(a)), say(a.errors));
    const b = await step(db, kind, brain(() => ({})));
    assert.ok(b.translationReviews > 0 && shown(db, 'uk').some((t) => /старий/.test(t)), 'the next attempt gets a real verdict');
  });
  test(`C-1217-08 ${kind}: a named fault beside an incomplete list is still a refusal`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], false);
    const a = await step(db, kind, (c) => c.kind === 'review' && /старий/.test(JSON.stringify(c.refs)) ? reply(c, verdicts(c, () => ({ uk: false })).map((v) => ({ ...v, translation_pairs: [] }))) : brain(() => ({}))(c));
    assert.ok(a.generation > 0, say(a.calls));
  });
  test(`C-1217-09 ${kind}: everything of the card was published in this job -> a repeated call asks the model nothing`, async () => {
    for (const langs of [['uk', 'en'], ['uk']] as ('uk' | 'en')[][]) {
      const db = await oldContent(kind, langs, true);
      const a = await step(db, kind, brain(() => ({})));
      assert.ok(a.review > 0 && db.ex[0]?.enrichment_evidence?.job_publication, say([a.calls, a.errors]));
      const before = JSON.stringify([db.tr, db.ex]);
      const b = await step(db, kind, brain(() => ({ uk: false, en: false, example: false })));
      assert.deepEqual([b.calls.length, b.errors.length, JSON.stringify([db.tr, db.ex]) === before], [0, 0, true], say([b.calls, b.errors]));
      db.ex[0].enrichment_evidence.job_publication.job_id = uuid(902);   // a new audit: a deliberate new check
      for (const t of db.tr) if (t.enrichment_evidence?.job_publication) t.enrichment_evidence.job_publication.job_id = uuid(902);
      for (const t of db.tr) delete t.enrichment_evidence?.g7_publication;
      db.verdictRows.length = 0;   // the kept verdicts belong to the job as well
      const c = await step(db, kind, brain(() => ({})));
      assert.ok(c.review > 0, 'a new job reviews again');
    }
  });
  test(`C-1217-09 ${kind}: the card shows another translation now -> the example of this job is asked again`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true);
    await step(db, kind, brain(() => ({})));
    db.ex[0].enrichment_evidence.job_publication.card_translation = 'робити інший переклад';
    const b = await step(db, kind, brain(() => ({})));
    assert.ok(b.calls.length > 0 && b.translationReviews === 0, say(b.calls));
  });
}

// ================================================================ C-1217-14: the user's acceptance list of 17.12.2026
const { highSlotPoll } = await import('../ai-enrichment-worker/ai-lease.ts');
highSlotPoll.ms = 5;
type Held = { c: Call; answer: (r?: Response) => void };
// handlers that run at the same time: every model call waits until the test answers it
function concurrent(db: DB, opinion: (x: any) => Opinion = () => ({})) {
  const held: Held[] = [], calls: Call[] = []; let shift = 0;
  Date.now = () => realNow() + shift; generated = () => ({});
  const answerOf = (c: Call) => /generation_batch/.test(c.stage) ? gemini(c.kind === 'review' ? verdicts(c, opinion) : proposals(c)) : openAi(c.kind === 'review' ? verdicts(c, opinion) : proposals(c));
  model = (c) => new Promise<Response>((ok) => { calls.push(c); held.push({ c, answer: (r) => ok(r ?? answerOf(c)) }); });
  const tick = async (until: () => boolean, what: string) => { for (let i = 0; i < 400 && !until(); i++) await new Promise((r) => setTimeout(r, 3)); assert.ok(until(), what + ': ' + say(calls.map((c) => [c.stage, c.high]))); };
  // a handler that still waits for the model after 3 s paid for a call the test does not expect
  const run = (cards: any[], startedAgo = 0): Promise<any> => { let timer: any;
    const p = Promise.race([W.processCandidatesBatch(db.client, cards, false, JOB, Date.now() - startedAgo),
      new Promise((_ok, no) => { timer = setTimeout(() => no(new Error('still waiting for a paid call: ' + say(calls.map((c) => [c.stage, c.high])))), 3000); })]).finally(() => clearTimeout(timer));
    p.catch(() => null); return p; };
  return { held, calls, tick, run,
    next: async (kind: Call['kind']) => { await tick(() => held.some((h) => h.c.kind === kind), 'waiting for ' + kind); return held.splice(held.findIndex((h) => h.c.kind === kind), 1)[0]; },
    later: (s: number) => { shift += s * 1000; }, end: () => { model = null; Date.now = realNow; } };
}
const card2 = (n: number) => candidate('expression', uuid(30 + n));
const paid = (calls: Call[], kind: Call['kind']) => calls.filter((c) => c.kind === kind).length;

for (const kind of ['lexeme', 'expression'] as const) {
  const word = kind === 'lexeme' ? 'word' : 'expression';
  test(`C-1217-14 ${word}: two handlers, one check -> one paid review, the second one waits without a payment`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true); const t = concurrent(db);
    try {
      const a = t.run([candidate(kind)]); const review = await t.next('review');
      const b = await t.run([candidate(kind)]);
      assert.equal(t.calls.length, 1, 'the second handler pays nothing: ' + say(t.calls));
      assert.match(aiErrors(b).join(), /^AI_REVIEW_DEFERRED: claimed/); assert.ok(continuationWaitOf(aiErrors(b)), 'a wait, not an attempt');
      review.answer(); const r = await a; assert.deepEqual(r.errors, []); assert.equal(t.calls.length, 1);
    } finally { t.end(); }
  });
  test(`C-1217-14 ${word}: two handlers, a new card -> one paid generation`, async () => {
    const db = database(); const t = concurrent(db);
    try {
      const a = t.run([candidate(kind)]); const generation = await t.next('generation');
      const b = await t.run([candidate(kind)]);
      assert.deepEqual([paid(t.calls, 'generation'), paid(t.calls, 'review')], [1, 0]); assert.match(aiErrors(b).join(), /^AI_REVIEW_DEFERRED: claimed/);
      generation.answer(); (await t.next('review')).answer(); assert.deepEqual((await a).errors, []); assert.equal(db.tr.length, 2);
    } finally { t.end(); }
  });
  test(`C-1217-14 ${word}: the handler dies during the review -> after the term the same proposal is reviewed, no second generation; the late answer changes nothing`, async () => {
    const db = database(); const t = concurrent(db);
    try {
      const a = t.run([candidate(kind)]); (await t.next('generation')).answer(); const hung = await t.next('review');
      assert.equal(db.verdictRows.length, 1, 'the proposal is stored before its review');
      t.later(60); assert.match(aiErrors(await t.run([candidate(kind)])).join(), /claimed/, 'inside the term the check stays locked');
      t.later(120);
      const b = t.run([candidate(kind)]); (await t.next('review')).answer(); assert.deepEqual((await b).errors, []);
      assert.deepEqual([paid(t.calls, 'generation'), paid(t.calls, 'review')], [1, 2]);
      const after = JSON.stringify([db.tr, db.ex, db.verdictRows]); const writes = db.log.length;
      hung.answer(); const late = await a;
      assert.equal(JSON.stringify([db.tr, db.ex, db.verdictRows]), after, 'the late handler overwrites nothing'); assert.equal(db.log.slice(writes).filter((x) => /MARK|RETIRE/.test(x)).length, 0);
      assert.ok(late.errors.length > 0);
    } finally { t.end(); }
  });
  test(`C-1217-14 ${word}: a late REFUSAL neither marks nor replaces the result of the handler that took over`, async () => {
    const db = await oldContent(kind, ['uk', 'en'], true); const t = concurrent(db);
    try {
      const a = t.run([candidate(kind)]); const hung = await t.next('review'); t.later(200);
      const b = t.run([candidate(kind)]); (await t.next('review')).answer(); assert.deepEqual((await b).errors, []);
      const after = JSON.stringify([db.tr, db.ex, db.verdictRows]);
      const no = verdicts(hung.c, () => ({ uk: false, en: false })); hung.answer(openAi(no));
      await Promise.race([a, (async () => { for (;;) (await t.next('generation')).answer(); })().catch(() => null)]);
      assert.equal(JSON.stringify([db.tr, db.ex, db.verdictRows]), after); assert.equal(paid(t.calls, 'generation'), 0, 'and it generates nothing');
    } finally { t.end(); }
  });
  test(`C-1217-14 ${word}: too little time left -> no model call starts, the item waits without an attempt`, async () => {
    for (const db of [database(), await oldContent(kind, ['uk', 'en'], true)]) { const t = concurrent(db);
      try { const before = JSON.stringify([db.tr, db.ex]);
        const r = await t.run([candidate(kind)], 32000); assert.equal(t.calls.length, 0, say(t.calls)); assert.equal(JSON.stringify([db.tr, db.ex]), before);
        assert.equal(continuationWaitOf(aiErrors(r))?.kind, 'budget', say(r.errors)); } finally { t.end(); } }
  });
}
test('C-1217-14: a verdict is saved when it arrives; the handler dies in the next review of the group -> only that one is paid again', async () => {
  const db = database(); const t = concurrent(db);
  try {
    void t.run([card2(1), card2(2)]).catch(() => null); (await t.next('generation')).answer();
    const first = await t.next('review'); await t.next('review'); first.answer();
    await t.tick(() => db.verdictRows.filter((r: any) => r.status === 'reviewed').length === 1, 'the first verdict is in the database while the second review runs');
    t.later(200); const paidBefore = t.calls.length;
    const b = t.run([card2(1), card2(2)]); (await t.next('review')).answer(); const r = await b;
    assert.deepEqual(r.errors, []); assert.equal(t.calls.length - paidBefore, 1, 'one review: ' + say(t.calls));
    assert.equal(new Set(db.tr.map((x: any) => x.expression_id)).size, 2, 'both are published');
  } finally { t.end(); }
});
test('C-1217-14: at most two high reviews at once for all handlers and jobs; everyone gets a place in turn', async () => {
  const db = database(); const t = concurrent(db); let most = 0;
  try {
    const runs = [1, 2, 3, 4, 5].map((n) => t.run([card2(n)])); let open = true; const all = Promise.all(runs).finally(() => { open = false; });
    while (open) { await new Promise((r) => setTimeout(r, 12));
      most = Math.max(most, t.held.filter((h) => h.c.high).length); for (const h of t.held.splice(0)) h.answer(); }
    assert.deepEqual((await all).flatMap((r) => r.errors), []); assert.equal(most, 2); assert.equal(t.calls.filter((c) => c.high).length, 5);
  } finally { t.end(); }
});
test('C-1217-14: both places stay taken -> the review waits, the wait is neither an attempt nor counted; a hung holder loses its place', async () => {
  const db = database(); const t = concurrent(db);
  try {
    for (const p_token of [uuid(1), uuid(2)]) assert.equal((await db.client.rpc('d10_ai_lease_acquire_v1', { p_kind: 'high_review', p_key: null, p_token, p_ttl_s: 45 })).data.acquired, true);
    const a = t.run([card2(1)], 15000); (await t.next('generation')).answer(); await new Promise((r) => setTimeout(r, 40)); t.later(5); const r = await a;
    assert.match(aiErrors(r).join(), /^AI_REVIEW_DEFERRED: slot/); assert.deepEqual([continuationWaitOf(aiErrors(r))?.kind, continuationWaitOf(aiErrors(r))?.counts], ['slot', false]);
    assert.equal(paid(t.calls, 'review'), 0);
    t.later(60); const b = t.run([card2(1)]); (await t.next('review')).answer(); assert.deepEqual((await b).errors, []); assert.equal(paid(t.calls, 'generation'), 1, 'the proposal was kept');
    assert.equal((await db.client.rpc('d10_ai_lease_release_v1', { p_key: 'high_review:1', p_token: uuid(1) })).data, false, 'a late holder cannot give back a place that is not its own');
  } finally { t.end(); }
});
test('C-1217-14: the lock is the concrete check - the translation being reviewed does not lock the example of the same card', async () => {
  const { reserveReviews } = await import('../ai-enrichment-worker/review-continuation-flow.ts'); const { continuationStore } = await import('../ai-enrichment-worker/review-continuation.ts');
  const db = database(), store = continuationStore(db.client.rpc);
  const c = { jobId: JOB, kind: 'expression', id: CARD.expression, lemma: 'x', selectedContext: '{"a":1}' }, item = (missing: string[], proposal: any, over: any = {}) => ({ ref: 0, candidate: { ...c, ...over }, path: 'g7' as const, missing, proposal });
  const free = async (x: any) => (await reserveReviews(store, 'B', [x], new Map())).out.size === 0;
  await reserveReviews(store, 'A', [item(['translation_ua'], { t: 1 })], new Map());
  assert.equal(await free(item(['translation_ua'], { t: 1 })), false, 'the same check');
  assert.equal(await free(item(['example'], { e: 1 })), true, 'another operation'); assert.equal(await free(item(['translation_ua'], { t: 2 })), true, 'another content');
  assert.equal(await free(item(['translation_ua'], { t: 1 }, { id: uuid(40) })), true, 'another card'); assert.equal(await free(item(['translation_ua'], { t: 1 }, { jobId: uuid(902) })), true, 'another job');
  assert.equal(await free(item(['translation_ua'], { t: 1 }, { selectedContext: '{"a":2}' })), true, 'another basis (the sense)');
});
for (const kind of ['lexeme', 'expression'] as const) for (const good of [true, false]) {
  test(`C-1217-14 ${kind}: the highlight repair (${good ? 'accepted' : 'refused'}) is kept with the verdict -> a failed publication is repeated without any model call`, async () => {
    const db = database(); let n = 0; db.failPublish = 'connection reset by peer';
    const marked = (c: Call) => { const ok = c.refs.some((x) => x.missing?.some((f: string) => f.startsWith('translation'))) && n++ > 0 && good;
      return verdicts(c, () => ({})).map((v) => ({ ...v, highlights: ok, highlights_supported: ok, highlights_uk: ok, highlights_nb: ok, example_reason: ok ? '' : 'the wrong fragment is marked' })); };
    const a = await step(db, kind, (c) => reply(c, c.kind === 'review' ? marked(c) : c.kind === 'generation' ? proposals(c) : []));
    assert.ok(a.review >= 2, 'the repair was paid: ' + say(a.calls)); assert.equal(db.tr.length, 0);
    db.failPublish = null;
    const b = await step(db, kind, brain(() => ({ uk: false })));
    assert.deepEqual(b.calls, [], 'no model call'); assert.deepEqual([db.tr.length, db.ex.length, b.errors.length], [2, 1, 0], say(b.errors));
    assert.equal(db.ex[0].enrichment_evidence?.review?.saved_repair ?? null, null, 'only the memory of the job holds the mark');
  });
}
// C-1217-15 (the user's question, 17.12): the term ended, nobody took the place, and the earlier holder extends it
for (const kind of ['lexeme', 'expression'] as const) for (const other of ['nobody', 'running', 'finished'] as const) {
  test(`C-1217-15 ${kind}: the generation outlives its term, meanwhile ${other === 'nobody' ? 'nobody came' : `another handler is ${other}`} -> one publication, nothing paid twice for the same content`, async () => {
    const db = database(); const t = concurrent(db);
    try {
      const a = t.run([candidate(kind)]); const slow = await t.next('generation'); t.later(130);
      let b: Promise<any> | null = null, second: Held | null = null;
      if (other !== 'nobody') { b = t.run([candidate(kind)]); second = await t.next('generation'); }   // its own place: the term of the first one is over
      if (other === 'finished') { second!.answer(); (await t.next('review')).answer(); assert.deepEqual((await b!).errors, []); }
      const before = JSON.stringify([db.tr, db.ex, db.verdictRows]), reviews = paid(t.calls, 'review');
      slow.answer(); const late = await a;
      assert.equal(continuationWaitOf(aiErrors(late))?.kind, other === 'nobody' ? 'budget' : 'claimed', say(late.errors));
      assert.equal(paid(t.calls, 'review'), reviews, 'the late handler starts no review');
      if (other !== 'nobody') assert.equal(JSON.stringify([db.tr, db.ex, db.verdictRows]), before, 'it was told that the card is not its own');
      else assert.deepEqual([db.tr.length, db.verdictRows.map((r: any) => r.status)], [0, ['open']], 'its paid proposal is stored, nothing is published');
      if (other === 'running') { second!.answer(); (await t.next('review')).answer(); assert.deepEqual((await b!).errors, []); }
      if (other === 'nobody') { const c = t.run([candidate(kind)]); (await t.next('review')).answer(); assert.deepEqual((await c).errors, []); }
      assert.deepEqual([paid(t.calls, 'generation'), paid(t.calls, 'review'), db.tr.length], [other === 'nobody' ? 1 : 2, 1, 2]);
    } finally { t.end(); }
  });
}
// C-1217-16 (control 144d9211): of three cards of one call the third was never tried - the first two had waited for a place until the
// time was over; it was recorded as «too little time», a counted wait (3 of 10 cards)
test('C-1217-16: no place for any card of the call -> not one of the waits is counted; without a wait for a place «too little time» stays counted', async () => {
  const db = database(); const t = concurrent(db);
  try {
    for (const p_token of [uuid(1), uuid(2)]) await db.client.rpc('d10_ai_lease_acquire_v1', { p_kind: 'high_review', p_key: null, p_token, p_ttl_s: 60 });
    const a = t.run([card2(1), card2(2), card2(3)], 15000); (await t.next('generation')).answer(); await new Promise((r) => setTimeout(r, 40)); t.later(5);
    const r = await a; assert.equal(r.errors.length, 3); assert.equal(paid(t.calls, 'review'), 0);
    for (const e of aiErrors(r)) assert.deepEqual([continuationWaitOf([e])?.kind, continuationWaitOf([e])?.counts], ['slot', false], e);
    t.later(60); const b = t.run([card2(4)], 18000); (await t.next('generation')).answer(); assert.equal(continuationWaitOf(aiErrors(await b))?.kind, 'budget', 'another call, the places are free');
  } finally { t.end(); }
});
// C-1218-02 (være god og gøy): the repaired highlights are right, the second reviewer doubts the same, already accepted sentence
for (const kind of ['lexeme', 'expression'] as const) for (const right of [true, false]) {
  test(`C-1218-02 ${kind}: the repair ${right ? 'marks the right words, an accepted sentence is not judged twice' : 'is still wrong -> the highlights stay pending'}`, async () => {
    const db = database(); let n = 0; const judged: any[] = [];
    const r = await step(db, kind, (c) => {
      if (c.kind !== 'review') return reply(c, c.kind === 'generation' ? proposals(c) : []);
      const first = n++ === 0; judged.push(...c.refs);
      return reply(c, verdicts(c, () => ({})).map((v) => first || !right ? { ...v, highlights: false, highlights_supported: false, highlights_nb: false, highlights_uk: false, example_reason: 'the wrong fragment' }
        : { ...v, form_supported: false, supported: false, example_reason: 'the form is not supported', reason: 'the form is not supported' }));
    });
    assert.deepEqual(r.errors, [], say(r.errors)); assert.equal(db.ex.length, 1); const h = db.ex[0].enrichment_evidence;
    assert.equal(h.review.highlight_review.status, right ? 'accepted' : 'pending', say(h.review.highlight_review));
    if (right) { assert.equal(h.review.status, 'accepted'); assert.match(h.review.highlight_repair_note.reason, /form is not supported/); assert.ok(h.example_highlights?.nb?.fragments?.length, say(h.example_highlights)); }
    assert.ok(judged.every((x) => !('accepted_review' in x)), 'the second reviewer is not told about the first approval');
  });
}
