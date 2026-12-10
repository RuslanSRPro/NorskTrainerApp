// C-1207-19 stage B against the REAL SQL (PostgreSQL 16, migrations 20261210100000..140000 on stubs of the live tables):
// the word basis is read with its fingerprint (word_row incl. verification_evidence, siblings, card content, bindings,
// forms, source snapshots by content SHA), the guarded word publication writes translations, example and notes in ONE
// transaction with explicit actions only, a late refusal never removes corrected content, the old-example mark and the
// retirement check the basis, the review mark read with the basis is the only one cleared, and every guarded write
// returns the fingerprints after its own write. Needs C120719B_PG_DB=<db> (psql as postgres; the db is reset).
// Run: C120719B_PG_DB=c19b node --experimental-transform-types --test supabase/functions/tests/c1207-19b-word-guard-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';

const DB = process.env.C120719B_PG_DB;
const skip = !DB ? 'C120719B_PG_DB not set (needs a local PostgreSQL)' : false;
const mig = (f: string) => readFileSync(new URL(`../../migrations/${f}`, import.meta.url), 'utf8');
const psql = (sql: string) => execFileSync('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1'],
  { input: sql, encoding: 'utf8' }).trim();
const psqlTry = (sql: string): { out: string; err: string } => {
  try { return { out: psql(sql), err: '' }; } catch (e: any) { return { out: '', err: String(e.stderr ?? e) }; }
};
const psqlAsync = (sql: string) => new Promise<{ out: string; err: string; ms: number }>((resolve) => {
  const t0 = Date.now();
  const p = spawn('sudo', ['-u', 'postgres', 'psql', '-d', DB!, '-Atq', '-v', 'ON_ERROR_STOP=1']);
  let out = '', err = ''; p.stdout.on('data', d => out += d); p.stderr.on('data', d => err += d);
  p.on('close', () => resolve({ out: out.trim(), err, ms: Date.now() - t0 })); p.stdin.end(sql);
});
const q = (v: unknown) => `'${JSON.stringify(v).replace(/'/g, "''")}'::jsonb`;
const W = '00000000-0000-0000-0000-0000000000a1', S = '00000000-0000-0000-0000-0000000000a2';
const E1 = '00000000-0000-0000-0000-0000000000e1', R1 = '00000000-0000-0000-0000-0000000000a3';
const EX_OLD = '00000000-0000-0000-0000-0000000000f1';
const MARK_AT = '2026-12-10 10:00:00+00';

const wordReads: Array<[string, Record<string, unknown>]> = [
  ['word_row', { id: W }], ['word_siblings', { id: W, lemma: 'lys', pos: 'noun' }],
  ['card_ai_content', { lexeme_id: W }], ['word_card', { lexeme_id: W }], ['card_translation_basis', { lexeme_id: W }],
  ['naob_binding', { lexeme_id: W }], ['morph_bindings', { lexeme_id: W }], ['word_forms', { lexeme_id: W }],
  ['ordbokene_article', { dictionary_code: 'bm', article_id: 36300 }], ['naob_page', { slug: 'lys_1' }],
  ['naob_search', { query: 'lys' }], ['lexin_response', { query: 'lys', lang: 'ru_hint:bokmål-russisk', include_eng: false }],
];
const read = (kind: string, args: Record<string, unknown>) => JSON.parse(psql(`SELECT public.d10_basis_read_v1('${kind}', ${q(args)})::text`));
const manifest = (list = wordReads) => list.map(([kind, args]) => ({ kind, args, fp: read(kind, args).fp }));
const accepted = { review: { status: 'accepted' } };
const trRows = (uk: string, en: string) => [
  { lexeme_id: W, expression_id: null, language_code: 'uk', translation: uk, translation_type: 'primary', translation_rank: 1,
    source: 'ai_fallback', enrichment_evidence: accepted },
  { lexeme_id: W, expression_id: null, language_code: 'en', translation: en, translation_type: 'primary', translation_rank: 1,
    source: 'ai_fallback', enrichment_evidence: accepted }];
const exRow = (text: string) => ({ lexeme_id: W, expression_id: null, language_code: 'nb', example_text: text, translation_uk: text + '-uk',
  source: 'ai_fallback', enrichment_evidence: { ...accepted, example_highlights: { nb: ['lys'] } } });
const publish = (m: unknown, actions: Record<string, unknown>) =>
  psqlTry(`SELECT public.d10_publish_word_guarded_v1('${W}', ${q(actions)}, ${q(m)})::text;`);
const cardTr = () => psql(`SELECT coalesce(string_agg(language_code || ':' || translation, ',' ORDER BY language_code), '') FROM public.entity_translations
  WHERE lexeme_id = '${W}' AND expression_id IS NULL AND source = 'ai_fallback'`);
const cardEx = () => psql(`SELECT coalesce(string_agg(example_text, ',' ORDER BY example_text), '') FROM public.entity_examples
  WHERE lexeme_id = '${W}' AND expression_id IS NULL AND source = 'ai_fallback'`);

function reset() {
  psql(`TRUNCATE public.lexemes, public.entity_translations, public.entity_examples, public.ordbokene_article_cache, public.naob_article_cache,
    private.d10_naob_search_cache_v1, private.d10_lexin_response_cache_v1, private.d10_ai_review_rejections_v1,
    private.authoritative_morphology_article_bindings_v2, private.d10_naob_homograph_cards_v1, public.lexeme_form_display_v2,
    private.lexeme360_expression_roots_v1, private.d10_card_main_sense_v1, public.expression_catalog, private.d10_retired_ai_content_v1;
  INSERT INTO public.lexemes (id, lemma, pos, homograph_key, dictionary_status, notes, verification_evidence) VALUES
    ('${W}', 'lys', 'noun', '', 'active', null, '{"Ordbokene":{"status":"done"}}'),
    ('${R1}', 'tenne', 'verb', '', 'active', null, '{}');
  INSERT INTO public.entity_translations (lexeme_id, language_code, translation, translation_type, translation_rank, source, enrichment_evidence) VALUES
    ('${W}', 'uk', 'світло', 'primary', 1, 'ai_fallback', '{"sense_ref":"1"}'), ('${W}', 'en', 'light', 'primary', 1, 'ai_fallback', '{}');
  INSERT INTO public.entity_examples (id, lexeme_id, language_code, example_text, translation_uk, source, enrichment_evidence, updated_at) VALUES
    ('${EX_OLD}', '${W}', 'nb', 'gammelt lys', 'старе світло', 'ai_fallback', '{"example_highlights":{"nb":["lys"]}}', '2026-12-01');
  INSERT INTO public.ordbokene_article_cache VALUES (36300, 'bm', '{"lemmas":[{"lemma":"lys"}]}', now() - interval '1 hour');
  INSERT INTO public.naob_article_cache (normalized_key, url, html, fetched_at) VALUES ('lys_1', 'https://naob.no/ordbok/lys_1', '<p>lys</p>', now());
  INSERT INTO private.d10_naob_search_cache_v1 VALUES ('lys', 'https://naob.no/søk?q=lys', '<ul>lys_1</ul>', now());
  INSERT INTO private.d10_lexin_response_cache_v1 VALUES ('lys', 'ru_hint:bokmål-russisk', false, '{"findwords":[1]}', now());
  INSERT INTO private.d10_ai_review_rejections_v1 VALUES ('${W}', null, 'AI_POS_SENSE_REVIEW_REJECTED', '{}', '${MARK_AT}');
  INSERT INTO public.lexeme_form_display_v2 VALUES ('${W}', 'bm', 'noun_singular_definite', '{lyset}', '{}', '{}', 'noun', 36300),
    ('${R1}', 'bm', 'infinitive', '{tenne}', '{}', '{}', 'verb', 500);
  INSERT INTO public.expression_catalog (id, lemma, raw_sources, verification_evidence, lexeme_id) VALUES ('${E1}', 'som et tent lys', null, '{}', null);
  INSERT INTO private.lexeme360_expression_roots_v1 VALUES ('${E1}', '${R1}', 'naob_parent_article');`);
}

test('setup: stubs of the live tables, the real functions and the migrations of stages A and B', { skip }, () => {
  psql(`DROP SCHEMA IF EXISTS private CASCADE; DROP SCHEMA IF EXISTS public CASCADE; DROP SCHEMA IF EXISTS auth CASCADE;
CREATE SCHEMA public; CREATE SCHEMA private; CREATE SCHEMA auth;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql AS $$ SELECT 'service_role' $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$;
CREATE TABLE public.expression_catalog (id uuid PRIMARY KEY, lemma text, raw_sources jsonb, verification_evidence jsonb, lexeme_id uuid);
CREATE TABLE public.lexeme_processing_items (id uuid PRIMARY KEY, expression_id uuid);
CREATE TABLE public.lexeme_source_checks (id uuid PRIMARY KEY, item_id uuid, source text, last_checked_at timestamptz, status text,
  found boolean, quality text, error_message text, error_code text, registered_entry boolean, whole_unit_match boolean,
  component_match boolean, usage_match boolean, evidence jsonb);
CREATE TABLE public.naob_expression_glosses (id uuid PRIMARY KEY, naob_slug text, anchor_id text, expression_lemma text, gloss_text text,
  gloss_type text, context_label text, reference_slug text, reference_anchor_id text, gloss_index int, stale_at timestamptz, source_html_sha256 text,
  anchor_id_source text DEFAULT 'naob');
CREATE TABLE private.naob_gloss_publications_v1 (slug text PRIMARY KEY, source_html_sha256 text, source_fetched_at timestamptz DEFAULT now());
CREATE TABLE private.naob_article_identity_v1 (slug text, source_html_sha256 text, source_fetched_at timestamptz, identity jsonb,
  recorded_at timestamptz DEFAULT now(), PRIMARY KEY (slug, source_html_sha256));
CREATE TABLE public.naob_article_cache (normalized_key text PRIMARY KEY, url text, html text, fetched_at timestamptz, lemma text, updated_at timestamptz);
CREATE TABLE public.synonym_candidate_queue (id uuid PRIMARY KEY, source_entity_id uuid, naob_gloss text, stage1_status text, gloss_id uuid,
  target_kind text, source_entity_type text, target_text text);
CREATE TABLE public.lexemes (id uuid PRIMARY KEY, lemma text, pos text, homograph_key text, dictionary_status text, notes text,
  verification_evidence jsonb, updated_at timestamptz DEFAULT now());
CREATE TABLE public.ordbokene_article_cache (article_id bigint, dictionary_code text, payload jsonb, fetched_at timestamptz, PRIMARY KEY (article_id, dictionary_code));
CREATE TABLE public.ordbokene_expression_candidates (id uuid PRIMARY KEY, lemma text, candidate_article_id bigint, candidate_dictionary_code text,
  parent_article_id bigint, parent_dictionary_code text, definition_preview text, examples jsonb, updated_at timestamptz,
  promoted_expression_id uuid, candidate_kind text, status text);
CREATE TABLE public.entity_translations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), expression_id uuid, lexeme_id uuid, language_code text,
  translation text, translation_type text, translation_rank int, source text, source_pos text, enrichment_evidence jsonb, confidence text,
  notes text, updated_at timestamptz DEFAULT now(), canonical_translation text, source_entry_id text);
CREATE TABLE public.entity_examples (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), expression_id uuid, lexeme_id uuid, language_code text,
  example_text text, translation_uk text, source text, source_type text, enrichment_evidence jsonb, updated_at timestamptz DEFAULT now());
CREATE TABLE private.d10_ai_review_rejections_v1 (lexeme_id uuid PRIMARY KEY, job_id uuid, reason text, detail jsonb, recorded_at timestamptz);
CREATE TABLE private.authoritative_morphology_article_bindings_v2 (lexeme_id uuid, dictionary_code text, article_id bigint, pos text,
  normalized_lemma text, is_active boolean DEFAULT true);
CREATE TABLE private.d10_naob_homograph_cards_v1 (card_lexeme_id uuid, slug text, definition text, main_lexeme_id uuid, decision text);
CREATE TABLE public.lexeme_form_display_v2 (lexeme_id uuid, dictionary_code text, form_key text, primary_values text[], alternative_values text[],
  accepted_articles text[], pos text, article_id bigint);
CREATE TABLE private.lexeme360_expression_roots_v1 (expression_id uuid, root_lexeme_id uuid, source_kind text);
CREATE TABLE private.d10_card_main_sense_v1 (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), lexeme_id uuid, expression_id uuid, source text,
  main_ref text, homograph smallint, reason text);
CREATE TABLE private.d10_retired_ai_content_v1 (id bigserial PRIMARY KEY, lexeme_id uuid, expression_id uuid, job_id uuid, reason text,
  kind text, row_data jsonb, retired_at timestamptz DEFAULT now());
CREATE TABLE private.capture (payload jsonb);
CREATE TABLE private.lexeme360_refresh_queue_v1 (id bigserial PRIMARY KEY, lexeme_id uuid);
CREATE INDEX lexeme360_refresh_queue_v1_lexeme_idx ON private.lexeme360_refresh_queue_v1 (lexeme_id, id);
CREATE TABLE private.d10_job_enrichment_item_state_v1 (job_id uuid, chain text, item_id uuid, status text);
-- the shown translation (stub of d10_card_translation_basis_v1 with the same columns): rank-1 primary rows of the card
CREATE FUNCTION public.d10_card_translation_basis_v1(p_lexeme_ids uuid[])
RETURNS TABLE(lexeme_id uuid, language_code text, translation_id uuid, value text, source text, entry_id text, sense_ref text)
LANGUAGE sql STABLE AS $f$ SELECT t.lexeme_id, t.language_code, t.id, t.translation, t.source, t.source_entry_id, t.enrichment_evidence->>'sense_ref'
  FROM public.entity_translations t WHERE t.lexeme_id = ANY (p_lexeme_ids) AND t.expression_id IS NULL AND t.translation_rank = 1 $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v2(p_expression_id uuid, p_translations jsonb, p_example jsonb) RETURNS jsonb
LANGUAGE plpgsql AS $f$ BEGIN
  DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback';
  INSERT INTO public.entity_translations (expression_id, language_code, translation, translation_type, translation_rank, source)
    SELECT p_expression_id, x->>'language_code', x->>'translation', 'expression_primary', 1, 'ai_fallback' FROM jsonb_array_elements(p_translations) x;
  RETURN jsonb_build_object('translations_written', jsonb_array_length(p_translations)); END $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v3(uuid, jsonb, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT public.d10_publish_expression_enrichment_v2($1, $2, $3) $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v4(uuid, jsonb, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT public.d10_publish_expression_enrichment_v2($1, $2, $3) $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v5(uuid, jsonb, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT public.d10_publish_expression_enrichment_v2($1, $2, $3) $f$;
CREATE FUNCTION public.d10_publish_expression_example_v1(uuid, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT '{}'::jsonb $f$;`);
  const between = (f: string, from: string, to: string) => { const s = mig(f); return s.slice(s.indexOf(from), s.indexOf(to, s.indexOf(from))); };
  psql(between('20261127190000_d10_publish_word_translations_v1.sql', 'CREATE FUNCTION public.d10_publish_word_translations_v1', 'REVOKE ALL'));
  psql(between('20261117190000_d10_lexin_response_cache_v1.sql', 'CREATE TABLE IF NOT EXISTS private.d10_lexin_response_cache_v1', 'CREATE INDEX'));
  psql(between('20261117190000_d10_lexin_response_cache_v1.sql', 'CREATE OR REPLACE FUNCTION public.d10_lexin_cache_put_v1', 'REVOKE ALL'));
  psql(between('20261024100000_d10_naob_homographs_v1.sql', 'CREATE OR REPLACE FUNCTION public.d10_naob_card_binding_v1', '$body$;') + '$body$;');
  psql(between('20261207230000_d10_c1207_06_expression_component_forms_v1.sql', 'CREATE OR REPLACE FUNCTION public.d10_expression_component_forms_v1', 'REVOKE ALL'));
  psql(between('20261201210000_d10_c1201_07_expression_approx_and_g7_retire_v1.sql', 'CREATE OR REPLACE FUNCTION public.d10_retire_refused_ai_content_v2', 'REVOKE ALL'));
  const cont = mig('20261208140000_d10_c1207_08_review_continuation_v1.sql');
  psql(cont.slice(cont.indexOf('CREATE TABLE'), cont.indexOf('-- the live row of an identity')));
  for (const f of ['20261210100000_d10_c1207_19_guarded_publication_v1.sql', '20261210110000_d10_c1207_19_guard_fixes_v1.sql',
    '20261210120000_d10_c1207_21_naob_snapshot_history_v1.sql', '20261210130000_d10_c1207_21_gloss_ids_sha_v1.sql',
    '20261210140000_d10_c1207_19_word_guarded_publication_v1.sql', '20261210150000_d10_c1207_19_load_fix_v1.sql']) psql(mig(f));
  reset();
});

test('every word read returns rows + fingerprint (+ content as meta); a publication with all actions writes in one go', { skip }, () => {
  reset();
  const a = manifest(), b = manifest();
  assert.deepEqual(a.map(x => x.fp), b.map(x => x.fp));
  const art = read('ordbokene_article', { dictionary_code: 'bm', article_id: 36300 });
  assert.equal(art.rows.length, 1); assert.ok(art.rows[0].content_sha256); assert.equal(art.rows[0].payload, undefined, 'content is not in the rows');
  assert.deepEqual(art.meta.payload, { lemmas: [{ lemma: 'lys' }] });
  const row = read('word_row', { id: W });
  assert.equal(row.meta.review_mark.reason, 'AI_POS_SENSE_REVIEW_REJECTED');
  const r = publish(a, { translations: { action: 'replace', rows: trRows('свічка', 'candle') }, example: { action: 'replace', row: exRow('et tent lys') },
    notes: { action: 'set', value: 'примітка', expected_old: null }, clear_mark: { recorded_at: MARK_AT } });
  assert.equal(r.err, '');
  const out = JSON.parse(r.out);
  assert.equal(out.translations_written, 2); assert.equal(out.example_written, true); assert.equal(out.examples_removed, 1);
  assert.equal(out.notes_written, true); assert.equal(out.mark_cleared, true);
  assert.equal(cardTr(), 'en:candle,uk:свічка'); assert.equal(cardEx(), 'et tent lys');
  assert.equal(psql(`SELECT notes FROM public.lexemes WHERE id = '${W}'`), 'примітка');
  assert.equal(psql(`SELECT count(*) FROM private.d10_ai_review_rejections_v1`), '0');
  // refreshed: the card reads after the own write; a second write of the same call with them passes
  const refreshed = new Map(out.refreshed.map((x: any) => [x.kind, x.fp]));
  assert.ok(refreshed.has('word_row') && refreshed.has('card_ai_content') && refreshed.has('word_card'));
  const m2 = a.map(x => refreshed.has(x.kind) && (x.args as any).lexeme_id !== undefined || x.kind === 'word_row' ? { ...x, fp: refreshed.get(x.kind) } : x);
  assert.equal(publish(m2, { example: { action: 'replace', row: exRow('et nytt lys') } }).err, '');
  assert.equal(cardEx(), 'et nytt lys');
  assert.match(publish(a, { example: { action: 'replace', row: exRow('et tredje lys') } }).err, /AI_BASIS_CHANGED/, 'the manifest before the own write is stale');
});

test('Ordbøkene snapshot: the same JSON fetched again (new fetched_at) passes; a changed JSON stops the write, nothing written', { skip }, () => {
  reset();
  let m = manifest();
  psql(`UPDATE public.ordbokene_article_cache SET fetched_at = now() WHERE article_id = 36300`);
  assert.equal(publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') } }).err, '');
  reset(); m = manifest();
  psql(`UPDATE public.ordbokene_article_cache SET payload = '{"lemmas":[{"lemma":"lys"}],"x":2}', fetched_at = now() WHERE article_id = 36300`);
  const r = publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') }, example: { action: 'replace', row: exRow('nytt') } });
  assert.match(r.err, /AI_BASIS_CHANGED: ordbokene_article/);
  assert.equal(cardTr(), 'en:light,uk:світло'); assert.equal(cardEx(), 'gammelt lys');
});

test('NAOB page, NAOB search and Lexin answer: same content again passes, changed content stops', { skip }, () => {
  const cases: Array<[string, string, string, RegExp]> = [
    ['naob page', `UPDATE public.naob_article_cache SET fetched_at = now() + interval '1 min'`, `UPDATE public.naob_article_cache SET html = '<p>lys2</p>'`, /naob_page/],
    ['naob search', `UPDATE private.d10_naob_search_cache_v1 SET fetched_at = now() + interval '1 min'`, `UPDATE private.d10_naob_search_cache_v1 SET html = '<ul>lys_2</ul>'`, /naob_search/],
    ['lexin', `UPDATE private.d10_lexin_response_cache_v1 SET fetched_at = now() + interval '1 min'`, `UPDATE private.d10_lexin_response_cache_v1 SET response = '{"findwords":[2]}'`, /lexin_response/],
  ];
  for (const [name, same, changed, code] of cases) {
    reset(); let m = manifest(); psql(same);
    assert.equal(publish(m, { translations: { action: 'replace', rows: trRows('a', 'b') } }).err, '', name + ': same content');
    reset(); m = manifest(); psql(changed);
    assert.match(publish(m, { translations: { action: 'replace', rows: trRows('a', 'b') } }).err, code, name + ': changed content');
    assert.equal(cardTr(), 'en:light,uk:світло');
  }
});

test('word_row covers verification_evidence alone; every other word read covers its set', { skip }, () => {
  const changes: Array<[string, string, RegExp]> = [
    ['verification_evidence only', `UPDATE public.lexemes SET verification_evidence = '{"Ordbokene":{"status":"partial"}}' WHERE id = '${W}'`, /word_row/],
    ['a new sibling after an empty read', `INSERT INTO public.lexemes (id, lemma, pos, homograph_key, dictionary_status) VALUES ('${S}', 'lys', 'noun', '2', 'active')`, /word_siblings/],
    ['card translation changed', `UPDATE public.entity_translations SET translation = 'сяйво' WHERE lexeme_id = '${W}' AND language_code = 'uk'`, /card_ai_content|word_card|card_translation_basis/],
    ['lexin row added to the card', `INSERT INTO public.entity_translations (lexeme_id, language_code, translation, translation_type, translation_rank, source, source_entry_id) VALUES ('${W}', 'uk', 'світло', 'primary', 2, 'lexin', '77')`, /word_card/],
    ['NAOB card binding added', `INSERT INTO private.d10_naob_homograph_cards_v1 VALUES ('${W}', 'lys_2', 'def', null, 'main_article')`, /naob_binding/],
    ['article binding added', `INSERT INTO private.authoritative_morphology_article_bindings_v2 VALUES ('${W}', 'bm', 36300, 'noun', 'lys', true)`, /morph_bindings/],
    ['forms changed', `UPDATE public.lexeme_form_display_v2 SET primary_values = '{lysa}' WHERE lexeme_id = '${W}'`, /word_forms/],
    ['notes changed', `UPDATE public.lexemes SET notes = 'ny' WHERE id = '${W}'`, /word_row/],
  ];
  for (const [name, sql, code] of changes) {
    reset(); const m = manifest(); psql(sql);
    const r = publish(m, { translations: { action: 'replace', rows: trRows('a', 'b') }, example: { action: 'replace', row: exRow('nytt') } });
    assert.match(r.err, /AI_BASIS_CHANGED/, name); assert.match(r.err, code, name);
    assert.equal(cardEx(), 'gammelt lys', name + ': old example kept');
  }
});

test('a sibling that gets a translation after the read changes the basis (the homograph constraint)', { skip }, () => {
  reset();
  psql(`INSERT INTO public.lexemes (id, lemma, pos, homograph_key, dictionary_status) VALUES ('${S}', 'lys', 'noun', '2', 'active')`);
  const m = manifest();
  psql(`INSERT INTO public.entity_translations (lexeme_id, language_code, translation, translation_type, translation_rank, source) VALUES ('${S}', 'uk', 'свічка', 'primary', 1, 'ai_fallback')`);
  assert.match(publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') } }).err, /AI_BASIS_CHANGED: word_siblings/);
});

test('a failing example insert leaves the whole card: old translations and old example', { skip }, () => {
  reset();
  psql(`CREATE OR REPLACE FUNCTION private.t_fail() RETURNS trigger LANGUAGE plpgsql AS $f$ BEGIN
    IF NEW.example_text = 'FAIL' THEN RAISE EXCEPTION 'insert failed'; END IF; RETURN NEW; END $f$;
    DROP TRIGGER IF EXISTS t_fail ON public.entity_examples;
    CREATE TRIGGER t_fail BEFORE INSERT ON public.entity_examples FOR EACH ROW EXECUTE FUNCTION private.t_fail();`);
  const m = manifest();
  const r = publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') }, example: { action: 'replace', row: exRow('FAIL') },
    notes: { action: 'set', value: 'x', expected_old: null }, clear_mark: { recorded_at: MARK_AT } });
  assert.match(r.err, /insert failed/);
  assert.equal(cardTr(), 'en:light,uk:світло'); assert.equal(cardEx(), 'gammelt lys');
  assert.equal(psql(`SELECT coalesce(notes, '-') FROM public.lexemes WHERE id = '${W}'`), '-');
  assert.equal(psql(`SELECT count(*) FROM private.d10_ai_review_rejections_v1`), '1');
  psql(`DROP TRIGGER t_fail ON public.entity_examples;`);
});

test('explicit actions only: no example action keeps the example; remove_stale only with translations; notes need their old value', { skip }, () => {
  reset();
  let m = manifest();
  assert.equal(publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') } }).err, '');
  assert.equal(cardEx(), 'gammelt lys', 'an example that was not requested stays');
  reset(); m = manifest();
  assert.match(publish(m, { example: { action: 'remove_stale' } }).err, /only together with new translations/);
  assert.equal(cardEx(), 'gammelt lys');
  assert.equal(publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') }, example: { action: 'remove_stale' } }).err, '');
  assert.equal(cardEx(), '');
  reset(); m = manifest();
  assert.match(publish(m, { notes: { action: 'set', value: 'x', expected_old: 'something else' } }).err, /AI_BASIS_CHANGED: notes/);
  assert.match(publish(m, { example: { action: 'replace', row: { ...exRow('x'), enrichment_evidence: {} } } }).err, /WORD_EXAMPLE_ROW_INVALID/);
  assert.match(publish(m, { delete_everything: true }).err, /WORD_ACTION_UNKNOWN/);
  assert.match(publish([{ kind: 'word_siblings', args: {}, fp: 'x' }], { translations: { action: 'replace', rows: trRows('a', 'b') } }).err, /AI_BASIS_MANIFEST_REQUIRED/);
});

test('the review mark read with the basis is cleared; a mark recorded later stays', { skip }, () => {
  reset();
  const m = manifest();
  psql(`UPDATE private.d10_ai_review_rejections_v1 SET recorded_at = now(), reason = 'LATER'`);
  const r = publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') }, clear_mark: { recorded_at: MARK_AT } });
  assert.equal(r.err, ''); assert.equal(JSON.parse(r.out).mark_cleared, false);
  assert.equal(psql(`SELECT reason FROM private.d10_ai_review_rejections_v1`), 'LATER');
});

test('a late refusal never retires corrected content; an unchanged one retires with a backup', { skip }, () => {
  reset();
  const m = manifest();
  // the card was corrected after the refused content was read
  psql(`DELETE FROM public.entity_translations WHERE lexeme_id = '${W}';
    INSERT INTO public.entity_translations (lexeme_id, language_code, translation, translation_type, translation_rank, source, enrichment_evidence)
    VALUES ('${W}', 'uk', 'виправлено', 'primary', 1, 'ai_fallback', '{}')`);
  const late = psqlTry(`SELECT public.d10_retire_refused_ai_content_guarded_v1('${W}', NULL, NULL, 'G7_OLD_AND_NEW_REFUSED', ${q(m)})::text`);
  assert.match(late.err, /AI_BASIS_CHANGED/);
  assert.equal(cardTr(), 'uk:виправлено'); assert.equal(psql(`SELECT count(*) FROM private.d10_retired_ai_content_v1`), '0');
  const now = manifest();
  const ok = psqlTry(`SELECT public.d10_retire_refused_ai_content_guarded_v1('${W}', NULL, NULL, 'G7_OLD_AND_NEW_REFUSED', ${q(now)})::text`);
  assert.equal(ok.err, ''); assert.equal(cardTr(), ''); assert.equal(cardEx(), '');
  assert.equal(psql(`SELECT count(*) FROM private.d10_retired_ai_content_v1`), '2');
  assert.match(psqlTry(`SELECT public.d10_retire_refused_ai_content_guarded_v1('${W}', NULL, NULL, 'G7_OLD_AND_NEW_REFUSED', ${q(now.filter(x => x.kind !== 'card_ai_content'))})::text`).err,
    /AI_BASIS_MANIFEST_REQUIRED/);
});

test('the old-example mark checks the basis and its own row version; it does not change the fingerprints of the call', { skip }, () => {
  reset();
  const m = manifest();
  const sql = (man: unknown, at = '2026-12-01') => `SELECT public.d10_mark_old_word_example_rejected_guarded_v1('${EX_OLD}', '${at}', '${W}', 'wrong sense', ${q(man)})::text`;
  const stale = psqlTry(sql(m, '2026-11-01'));
  assert.equal(stale.err, ''); assert.equal(JSON.parse(stale.out).marked, false);
  const ok = psqlTry(sql(m));
  assert.equal(ok.err, ''); assert.equal(JSON.parse(ok.out).marked, true);
  assert.equal(psql(`SELECT enrichment_evidence->'old_example_rejection'->>'reason' FROM public.entity_examples WHERE id = '${EX_OLD}'`), 'wrong sense');
  // the mark is the call's own: the publication that follows still matches the basis read before it
  assert.equal(publish(m, { example: { action: 'replace', row: exRow('nytt') } }).err, '');
  reset(); const m2 = manifest();
  psql(`UPDATE public.lexemes SET verification_evidence = '{}' WHERE id = '${W}'`);
  assert.match(psqlTry(sql(m2)).err, /AI_BASIS_CHANGED: word_row/);
  assert.equal(psql(`SELECT count(*) FROM public.entity_examples WHERE enrichment_evidence ? 'old_example_rejection'`), '0');
});

test('a running writer of the card row or of a keyed source makes the write give way (AI_BASIS_BUSY), nothing written', { skip }, async () => {
  for (const writer of [`UPDATE public.lexemes SET verification_evidence = '{"w":1}' WHERE id = '${W}';`,
    `INSERT INTO public.lexeme_form_display_v2 VALUES ('${W}', 'bm', 'noun_plural_definite', '{lysa}', '{}', '{}', 'noun', 36300);`,
    `UPDATE public.ordbokene_article_cache SET fetched_at = now() WHERE article_id = 36300;`]) {
    reset(); const m = manifest();
    const hold = psqlAsync(`BEGIN; ${writer} SELECT pg_sleep(1.5); ROLLBACK;`);
    await new Promise(r => setTimeout(r, 400));
    const r = publish(m, { translations: { action: 'replace', rows: trRows('свічка', 'candle') } });
    assert.match(r.err, /AI_BASIS_BUSY/, writer); assert.equal(cardTr(), 'en:light,uk:світло');
    await hold;
  }
});

test('a writer waits for a running publication and then changes nothing it had read', { skip }, async () => {
  reset(); const m = manifest();
  const pub = psqlAsync(`BEGIN; SELECT public.d10_publish_word_guarded_v1('${W}', ${q({ translations: { action: 'replace', rows: trRows('свічка', 'candle') } })}, ${q(m)}); SELECT pg_sleep(1); COMMIT;`);
  await new Promise(r => setTimeout(r, 300));
  const w = await psqlAsync(`INSERT INTO public.lexeme_form_display_v2 VALUES ('${W}', 'bm', 'noun_plural_definite', '{lysa}', '{}', '{}', 'noun', 36300);`);
  const p = await pub;
  assert.equal(p.err.includes('ERROR'), false, p.err); assert.equal(w.err, '');
  assert.ok(w.ms >= 500, `the writer waited (${w.ms} ms)`);
});

test('expressions: component forms, card AI content and the shown translation are rechecked; refreshed after the own write', { skip }, () => {
  reset();
  const em = [['expression_row', { id: E1 }], ['component_forms', { expression_id: E1 }], ['card_ai_content', { expression_id: E1 }],
    ['card_content', { expression_id: E1 }]] as Array<[string, Record<string, unknown>]>;
  const pub = (m: unknown, text: string) => psqlTry(`SELECT public.d10_publish_expression_guarded_v1('${E1}', 'v2', ${q([{ language_code: 'uk', translation: text }])}, NULL, ${q(m)}, NULL)::text`);
  let m = manifest(em);
  assert.equal(read('component_forms', { expression_id: E1 }).rows.length, 1);
  psql(`UPDATE public.lexeme_form_display_v2 SET primary_values = '{tende}' WHERE lexeme_id = '${R1}'`);
  assert.match(pub(m, 'x').err, /AI_BASIS_CHANGED: component_forms/);
  reset(); m = manifest(em);
  psql(`UPDATE public.lexemes SET dictionary_status = 'excluded' WHERE id = '${R1}'`);
  assert.match(pub(m, 'x').err, /AI_BASIS_CHANGED: component_forms/, 'the root card excluded');
  reset(); m = manifest(em);
  const first = pub(m, 'перший');
  assert.equal(first.err, '');
  const refreshed = JSON.parse(first.out).refreshed as Array<{ kind: string; fp: string }>;
  assert.deepEqual(refreshed.map(x => x.kind).sort(), ['card_ai_content', 'card_content']);
  const m2 = m.map(x => refreshed.find(y => y.kind === x.kind) ?? x);
  assert.equal(pub(m2, 'другий').err, '', 'the second write of the same call compares with its own first write');
  assert.match(pub(m, 'третій').err, /AI_BASIS_CHANGED/);
});

test('the shown translation: a pinned main sense or a moved catalog entry takes the card key', { skip }, async () => {
  reset();
  const m = manifest();
  const hold = psqlAsync(`BEGIN; INSERT INTO private.d10_card_main_sense_v1 (lexeme_id, source, main_ref, reason) VALUES ('${W}', 'lexin', '1', 'x'); SELECT pg_sleep(1.2); ROLLBACK;`);
  await new Promise(r => setTimeout(r, 300));
  assert.match(publish(m, { translations: { action: 'replace', rows: trRows('a', 'b') } }).err, /AI_BASIS_BUSY/);
  await hold;
  const hold2 = psqlAsync(`BEGIN; UPDATE public.expression_catalog SET lexeme_id = '${W}' WHERE id = '${E1}'; SELECT pg_sleep(1.2); ROLLBACK;`);
  await new Promise(r => setTimeout(r, 300));
  assert.match(publish(m, { translations: { action: 'replace', rows: trRows('a', 'b') } }).err, /AI_BASIS_BUSY/);
  await hold2;
});

test('expression, example only: a changed earlier main sense (enrichment_evidence of the AI row) stops the write', { skip }, () => {
  reset();
  psql(`INSERT INTO public.entity_translations (expression_id, language_code, translation, translation_type, translation_rank, source, enrichment_evidence)
    VALUES ('${E1}', 'uk', 'сидіти', 'expression_primary', 1, 'ai_fallback', '{"sense_ref":"1"}')`);
  const em = [['expression_row', { id: E1 }], ['component_forms', { expression_id: E1 }], ['card_ai_content', { expression_id: E1 }]] as Array<[string, Record<string, unknown>]>;
  const m = manifest(em);
  psql(`UPDATE public.entity_translations SET enrichment_evidence = '{"sense_ref":"2"}' WHERE expression_id = '${E1}'`);
  const r = psqlTry(`SELECT public.d10_publish_expression_guarded_v1('${E1}', 'example_v1', NULL, ${q({ example_text: 'x' })}, ${q(m)}, NULL)::text`);
  assert.match(r.err, /AI_BASIS_CHANGED: card_ai_content/);
});

test('NAOB search: an empty listing that becomes a found article before the write changes the basis', { skip }, () => {
  reset();
  psql(`UPDATE private.d10_naob_search_cache_v1 SET html = '<html>ingen treff</html>'`);
  const m = manifest();
  psql(`UPDATE private.d10_naob_search_cache_v1 SET html = '<html><a href="/ordbok/lys_1">lys</a></html>', fetched_at = now()`);
  assert.match(publish(m, { translations: { action: 'replace', rows: trRows('a', 'b') } }).err, /AI_BASIS_CHANGED: naob_search/);
});

test('homographs converge: B refused after A is published, B passes after reading A again, A written again with the same content starts no new round', { skip }, () => {
  reset();
  psql(`INSERT INTO public.lexemes (id, lemma, pos, homograph_key, dictionary_status) VALUES ('${S}', 'lys', 'noun', '2', 'active')`);
  const sibReads = (id: string): Array<[string, Record<string, unknown>]> => [['word_row', { id }], ['word_siblings', { id, lemma: 'lys', pos: 'noun' }],
    ['card_ai_content', { lexeme_id: id }]];
  const rowsFor = (id: string, uk: string, en: string) => trRows(uk, en).map((r) => ({ ...r, lexeme_id: id }));
  const pub = (id: string, m: unknown, uk: string, en: string) =>
    psqlTry(`SELECT public.d10_publish_word_guarded_v1('${id}', ${q({ translations: { action: 'replace', rows: rowsFor(id, uk, en) } })}, ${q(m)})::text`);
  const mA = manifest(sibReads(W)), mB = manifest(sibReads(S));
  assert.equal(pub(W, mA, 'ліхтар', 'lantern').err, '', 'A gets a new translation');
  assert.match(pub(S, mB, 'свічка', 'candle').err, /AI_BASIS_CHANGED: word_siblings/, 'B read before A');
  const mB2 = manifest(sibReads(S));
  const mA2 = manifest(sibReads(W));
  assert.equal(pub(W, mA2, 'ліхтар', 'lantern').err, '', 'A written again with the same content (new rows)');
  assert.equal(pub(S, mB2, 'свічка', 'candle').err, '', 'B after reading A, not disturbed by A written again with the same content');
  // and A is not disturbed by B in a new round once A reads B again
  const mA3 = manifest(sibReads(W));
  assert.equal(pub(W, mA3, 'ліхтар', 'lantern').err, '');
});

test('load fix: card_ai_content reads by index also in the cached (generic) plan - no full scan of entity_translations / entity_examples', { skip }, () => {
  reset();
  psql(`CREATE INDEX IF NOT EXISTS t_lex ON public.entity_translations (lexeme_id); CREATE INDEX IF NOT EXISTS t_expr ON public.entity_translations (expression_id);
    CREATE INDEX IF NOT EXISTS x_lex ON public.entity_examples (lexeme_id); CREATE INDEX IF NOT EXISTS x_expr ON public.entity_examples (expression_id);
    INSERT INTO public.entity_translations (lexeme_id, language_code, translation, translation_type, translation_rank, source)
      SELECT gen_random_uuid(), 'uk', 'x' || g, 'primary', 1, 'ai_fallback' FROM generate_series(1, 20000) g;
    INSERT INTO public.entity_examples (lexeme_id, language_code, example_text, source)
      SELECT gen_random_uuid(), 'nb', 'x' || g, 'ai_fallback' FROM generate_series(1, 20000) g;
    ANALYZE public.entity_translations; ANALYZE public.entity_examples;`);
  // one transaction, the function's plan forced generic (as in a long-lived PostgREST connection); the transaction's own
  // table counters show how each read reached the rows
  const out = psql(`BEGIN; SET LOCAL plan_cache_mode = force_generic_plan;
    SELECT public.d10_basis_read_v1('card_ai_content', ${q({ lexeme_id: W })}) IS NOT NULL;
    SELECT public.d10_basis_read_v1('card_ai_content', ${q({ lexeme_id: S })}) IS NOT NULL;
    SELECT public.d10_basis_read_v1('card_ai_content', ${q({ expression_id: E1 })}) IS NOT NULL;
    SELECT coalesce(sum(seq_scan), 0) || '/' || coalesce(sum(idx_scan), 0) FROM pg_stat_xact_user_tables WHERE relname IN ('entity_translations', 'entity_examples');
    ROLLBACK;`).split('\n').filter(Boolean).pop()!;
  const [seq, idx] = out.split('/').map(Number);
  assert.equal(seq, 0, `full scans during 3 reads: ${seq}`);
  assert.ok(idx >= 12, `index reads: ${idx}`);
  // the content is unchanged by the fix
  const r = read('card_ai_content', { lexeme_id: W });
  assert.deepEqual(r.rows[0].translations.map((t: any) => t.translation).sort(), ['light', 'світло']);
  psql(`DELETE FROM public.entity_translations WHERE translation LIKE 'x%'; DELETE FROM public.entity_examples WHERE example_text LIKE 'x%';`);
});

test('load fix: the gloss reads of stage A use the new indexes in the cached (generic) plan', { skip }, () => {
  reset();
  psql(`INSERT INTO public.naob_expression_glosses (id, naob_slug, anchor_id, expression_lemma, gloss_text, gloss_type, gloss_index, source_html_sha256)
    SELECT gen_random_uuid(), 's' || g, 'a', 'lemma ' || g, 't', 'direct', 0, 'h' FROM generate_series(1, 20000) g; ANALYZE public.naob_expression_glosses;`);
  const out = psql(`BEGIN; SET LOCAL plan_cache_mode = force_generic_plan;
    SELECT public.d10_basis_read_v1('naob_glosses', ${q({ lemmas: ['fare feil'], slugs: null, gloss_type: 'direct', with_link: false, limit: 40 })}) IS NOT NULL;
    SELECT public.d10_basis_read_v1('naob_glosses', ${q({ lemmas: null, slugs: ['s2'], gloss_type: 'direct', with_link: false, limit: 40 })}) IS NOT NULL;
    SELECT coalesce(sum(seq_scan), 0) || '/' || coalesce(sum(idx_scan), 0) FROM pg_stat_xact_user_tables WHERE relname = 'naob_expression_glosses';
    ROLLBACK;`).split('\n').filter(Boolean).pop()!;
  assert.equal(psql(`SELECT count(*) FROM pg_indexes WHERE indexname IN ('naob_expression_glosses_slug_idx_v1', 'naob_expression_glosses_lemma_idx_v1')`), '2');
  psql(`DELETE FROM public.naob_expression_glosses WHERE gloss_text = 't'`);
  assert.equal(Number(out.split('/')[0]), 0, `full scans of the glosses during 2 reads: ${out}`);
});
