// C-1207-19 stage A against the REAL SQL (PostgreSQL 16, migration 20261210100000 on stubs of the live tables): the
// reads of the basis return rows and fingerprint together; the guarded publication rechecks every read after taking the
// keys and rows; writers of every basis set (UPDATE / INSERT / DELETE) either change the basis before the recheck
// (AI_BASIS_CHANGED) or wait for the publication to commit; a running writer makes the publication give way
// (AI_BASIS_BUSY); a writer transaction keeps within 48 exact keys; the continuation is owned and closed in the same
// transaction. Needs C120719_PG_DB=<db> (psql as postgres; the db is reset); skipped otherwise.
// Run: C120719_PG_DB=c19 node --experimental-transform-types --test supabase/functions/tests/c1207-19-guard-pg.test.mts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';

const DB = process.env.C120719_PG_DB;
const skip = !DB ? 'C120719_PG_DB not set (needs a local PostgreSQL)' : false;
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
const E1 = '00000000-0000-0000-0000-0000000000e1', L1 = '00000000-0000-0000-0000-0000000000a1';
const I1 = '00000000-0000-0000-0000-0000000000b1', TOK = '00000000-0000-0000-0000-0000000000c1';
const CONT = '00000000-0000-0000-0000-0000000000d1';

const reads = [
  ['expression_row', { id: E1 }], ['latest_check', { expression_id: E1 }],
  ['naob_glosses', { lemmas: ['fare feil', 'å fare feil'], slugs: null, gloss_type: 'direct', with_link: false, limit: 40 }],
  ['naob_glosses', { lemmas: null, slugs: ['s2'], gloss_type: 'direct', with_link: false, limit: 100 }],
  ['naob_gloss_ids', { ids: ['00000000-0000-0000-0000-00000000aa01'] }], ['synonym_hints', { lemma: 'fare feil' }],
  ['lexeme_rows', { ids: [L1] }], ['ordbokene_cache', { article_id: 100, dictionary_code: 'bm' }],
  ['ordbokene_candidates', { expression_id: E1, article_id: 100 }], ['card_content', { expression_id: E1 }],
] as const;
const manifest = (list: ReadonlyArray<readonly [string, Record<string, unknown>]> = reads) => list.map(([kind, args]) => {
  const r = JSON.parse(psql(`SELECT public.d10_basis_read_v1('${kind}', ${q(args)})::text`));
  return { kind, args, fp: r.fp };
});
const tr = (text: string) => [{ language_code: 'uk', translation: text }, { language_code: 'en', translation: text + '-en' }];
const publishSql = (m: unknown, cont: unknown = null, text = 'ny') =>
  `SELECT public.d10_publish_expression_guarded_v1('${E1}', 'v2', ${q(tr(text))}, NULL, ${q(m)}, ${cont === null ? 'NULL' : q(cont)})::text;`;
const publish = (m: unknown, cont: unknown = null, text = 'ny') => psqlTry(publishSql(m, cont, text));

function reset() {
  psql(`TRUNCATE public.expression_catalog, public.lexeme_processing_items, public.lexeme_source_checks, public.naob_expression_glosses,
    private.naob_gloss_publications_v1, private.naob_publication_history_v1, private.naob_article_identity_v1, private.capture,
    public.synonym_candidate_queue, public.lexemes, public.ordbokene_article_cache,
    public.ordbokene_expression_candidates, public.entity_translations, public.entity_examples, private.d10_ai_review_continuation_v1;
  INSERT INTO public.expression_catalog VALUES ('${E1}', 'fare feil', '{"source":"NAOB"}', '{"x":1}');
  INSERT INTO public.lexeme_processing_items VALUES ('${I1}', '${E1}');
  INSERT INTO public.lexeme_source_checks VALUES (gen_random_uuid(), '${I1}', 'Ordbokene', now() - interval '1 day', 'done', true, 'q', null, null, true, true, false, false, '{"a":1}');
  INSERT INTO private.naob_gloss_publications_v1 VALUES ('s1', 'h1', now()), ('s2', 'h2', now());
  INSERT INTO public.naob_expression_glosses VALUES ('00000000-0000-0000-0000-00000000aa01', 's1', 'a1', 'fare feil', 'gå seg vill', 'direct', null, null, null, 0, null, 'h1'),
    ('00000000-0000-0000-0000-00000000aa02', 's2', 'a2', 'noe annet', 'tekst', 'direct', null, null, null, 0, null, 'h2');
  INSERT INTO public.synonym_candidate_queue VALUES (gen_random_uuid(), '${L1}', 'gloss', 'done', null, 'expression', 'lexeme', 'Fare feil');
  INSERT INTO public.lexemes VALUES ('${L1}', 'villfare', 'verb');
  INSERT INTO public.ordbokene_article_cache VALUES (100, 'bm', '{"p":1}', now());
  INSERT INTO public.ordbokene_expression_candidates VALUES (gen_random_uuid(), 'fare feil', 100, 'bm', 50, 'bm', 'def', '[]', now(), '${E1}', 'expression', 'promoted');
  INSERT INTO public.entity_translations VALUES (gen_random_uuid(), '${E1}', null, 'uk', 'гаммель', 'expression_primary', 1, 'ai_fallback');`);
}

test('setup: stubs of the live tables, the variant functions and the migration', { skip }, () => {
  psql(`DROP SCHEMA IF EXISTS private CASCADE; DROP SCHEMA IF EXISTS public CASCADE; CREATE SCHEMA public; CREATE SCHEMA private;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$;
CREATE TABLE public.expression_catalog (id uuid PRIMARY KEY, lemma text, raw_sources jsonb, verification_evidence jsonb);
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
CREATE TABLE public.naob_article_cache (normalized_key text, html text);
CREATE TABLE private.capture (payload jsonb);
CREATE TABLE public.synonym_candidate_queue (id uuid PRIMARY KEY, source_entity_id uuid, naob_gloss text, stage1_status text, gloss_id uuid,
  target_kind text, source_entity_type text, target_text text);
CREATE TABLE public.lexemes (id uuid PRIMARY KEY, lemma text, pos text);
CREATE TABLE public.ordbokene_article_cache (article_id bigint, dictionary_code text, payload jsonb, fetched_at timestamptz, PRIMARY KEY (article_id, dictionary_code));
CREATE TABLE public.ordbokene_expression_candidates (id uuid PRIMARY KEY, lemma text, candidate_article_id bigint, candidate_dictionary_code text,
  parent_article_id bigint, parent_dictionary_code text, definition_preview text, examples jsonb, updated_at timestamptz,
  promoted_expression_id uuid, candidate_kind text, status text);
CREATE TABLE public.entity_translations (id uuid PRIMARY KEY, expression_id uuid, lexeme_id uuid, language_code text, translation text,
  translation_type text, translation_rank int, source text);
CREATE TABLE public.entity_examples (id uuid PRIMARY KEY, expression_id uuid, lexeme_id uuid, language_code text, example_text text,
  translation_uk text, source text);
CREATE FUNCTION public.d10_publish_expression_enrichment_v2(p_expression_id uuid, p_translations jsonb, p_example jsonb) RETURNS jsonb
LANGUAGE plpgsql AS $f$ BEGIN
  INSERT INTO private.capture VALUES (p_translations);
  DELETE FROM public.entity_translations WHERE expression_id = p_expression_id AND source = 'ai_fallback';
  INSERT INTO public.entity_translations SELECT gen_random_uuid(), p_expression_id, null, x->>'language_code', x->>'translation', 'expression_primary', 1, 'ai_fallback'
    FROM jsonb_array_elements(p_translations) x;
  RETURN jsonb_build_object('translations_written', jsonb_array_length(p_translations)); END $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v3(uuid, jsonb, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT public.d10_publish_expression_enrichment_v2($1, $2, $3) $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v4(uuid, jsonb, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT public.d10_publish_expression_enrichment_v2($1, $2, $3) $f$;
CREATE FUNCTION public.d10_publish_expression_enrichment_v5(uuid, jsonb, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT public.d10_publish_expression_enrichment_v2($1, $2, $3) $f$;
CREATE FUNCTION public.d10_publish_expression_example_v1(uuid, jsonb) RETURNS jsonb LANGUAGE sql AS $f$ SELECT '{}'::jsonb $f$;`);
  const cont = mig('20261208140000_d10_c1207_08_review_continuation_v1.sql');
  psql(cont.slice(cont.indexOf('CREATE TABLE'), cont.indexOf('-- the live row of an identity')));
  psql(mig('20261210100000_d10_c1207_19_guarded_publication_v1.sql'));
  psql(mig('20261210110000_d10_c1207_19_guard_fixes_v1.sql'));
  psql(mig('20261210120000_d10_c1207_21_naob_snapshot_history_v1.sql'));
  psql(mig('20261210130000_d10_c1207_21_gloss_ids_sha_v1.sql'));
  reset();
});

test('a read returns rows and fingerprint together; unchanged data -> the same fingerprint; the publication passes', { skip }, () => {
  reset();
  const a = manifest(), b = manifest();
  assert.deepEqual(a.map(x => x.fp), b.map(x => x.fp));
  const r = JSON.parse(psql(`SELECT public.d10_basis_read_v1('naob_glosses', ${q(reads[2][1])})::text`));
  assert.equal(r.rows.length, 1); assert.equal(r.rows[0].gloss_text, 'gå seg vill');
  const syn = JSON.parse(psql(`SELECT public.d10_basis_read_v1('synonym_hints', ${q({ lemma: 'fare feil' })})::text`));
  assert.equal(syn.rows.length, 1, 'ILIKE: Fare feil matches fare feil');
  const ok = publish(a);
  assert.equal(ok.err, ''); assert.equal(JSON.parse(ok.out).ok, true);
  assert.equal(psql(`SELECT string_agg(translation, ',' ORDER BY translation) FROM public.entity_translations WHERE expression_id = '${E1}'`), 'ny,ny-en');
});

const changes: Array<[string, string]> = [
  ['gloss text updated', `UPDATE public.naob_expression_glosses SET gloss_text = 'annen' WHERE naob_slug = 's1'`],
  ['gloss inserted for the lemma', `INSERT INTO public.naob_expression_glosses VALUES (gen_random_uuid(), 's9', 'a9', 'Fare feil', 'ny', 'direct', null, null, null, 0, null, null)`],
  ['gloss deleted', `DELETE FROM public.naob_expression_glosses WHERE naob_slug = 's1'`],
  ['publication of the address changed', `UPDATE private.naob_gloss_publications_v1 SET source_html_sha256 = 'h1b' WHERE slug = 's1'`],
  ['gloss inserted in a read address', `INSERT INTO public.naob_expression_glosses VALUES (gen_random_uuid(), 's2', 'a3', 'x', 'y', 'direct', null, null, null, 1, null, 'h2')`],
  ['synonym hint inserted', `INSERT INTO public.synonym_candidate_queue VALUES (gen_random_uuid(), gen_random_uuid(), 'g2', 'done', null, 'expression', 'lexeme', 'fare feil')`],
  ['root lexeme updated', `UPDATE public.lexemes SET lemma = 'villfare2' WHERE id = '${L1}'`],
  ['article cache updated', `UPDATE public.ordbokene_article_cache SET payload = '{"p":2}'`],
  ['candidate updated', `UPDATE public.ordbokene_expression_candidates SET definition_preview = 'def2'`],
  ['candidate inserted', `INSERT INTO public.ordbokene_expression_candidates VALUES (gen_random_uuid(), 'fare feil', 100, 'bm', 51, 'bm', 'd', '[]', now(), '${E1}', 'expression', 'duplicate')`],
  ['newer check inserted', `INSERT INTO public.lexeme_source_checks VALUES (gen_random_uuid(), '${I1}', 'Ordbokene', now(), 'done', false, 'q', null, null, false, false, false, false, '{}')`],
  ['card content changed', `UPDATE public.entity_translations SET translation = 'endret'`],
  ['expression row changed', `UPDATE public.expression_catalog SET raw_sources = '{"source":"x"}'`],
];
for (const [name, sql] of changes) {
  test(`changed before the recheck (${name}) -> AI_BASIS_CHANGED, nothing written`, { skip }, () => {
    reset();
    const m = manifest();
    psql(sql);
    const before = psql(`SELECT string_agg(translation, ',' ORDER BY translation) FROM public.entity_translations`);
    const r = publish(m);
    assert.match(r.err, /AI_BASIS_CHANGED/);
    assert.equal(psql(`SELECT string_agg(translation, ',' ORDER BY translation) FROM public.entity_translations`), before);
  });
}

const writers: Array<[string, string]> = [
  ['gloss update', `UPDATE public.naob_expression_glosses SET gloss_text = 'w' WHERE naob_slug = 's1'`],
  ['gloss insert for the lemma', `INSERT INTO public.naob_expression_glosses VALUES (gen_random_uuid(), 's8', 'a8', 'fare feil', 'w', 'direct', null, null, null, 0, null, null)`],
  ['synonym insert', `INSERT INTO public.synonym_candidate_queue VALUES (gen_random_uuid(), gen_random_uuid(), 'g', 'done', null, 'expression', 'lexeme', 'FARE FEIL')`],
  ['candidate delete', `DELETE FROM public.ordbokene_expression_candidates`],
  ['check insert', `INSERT INTO public.lexeme_source_checks VALUES (gen_random_uuid(), '${I1}', 'Ordbokene', now(), 'done', true, 'q', null, null, true, true, false, false, '{}')`],
  ['root update', `UPDATE public.lexemes SET pos = 'noun' WHERE id = '${L1}'`],
  ['cache update', `UPDATE public.ordbokene_article_cache SET payload = '{"w":1}'`],
  ['publication of the address', `UPDATE private.naob_gloss_publications_v1 SET source_html_sha256 = 'hx' WHERE slug = 's1'`],
  ['gloss insert in a read address', `INSERT INTO public.naob_expression_glosses VALUES (gen_random_uuid(), 's2', 'a7', 'y', 'w', 'direct', null, null, null, 2, null, 'h2')`],
  ['item moved away from the expression', `UPDATE public.lexeme_processing_items SET expression_id = NULL WHERE id = '${I1}'`],
  ['AI content of the card inserted', `INSERT INTO public.entity_translations VALUES (gen_random_uuid(), '${E1}', null, 'en', 'w', 'expression_primary', 1, 'manual')`],
  ['expression row update', `UPDATE public.expression_catalog SET raw_sources = '{"w":1}'`],
];
for (const [name, sql] of writers) {
  test(`a writer during the publication (${name}) waits for its commit`, { skip }, async () => {
    reset();
    const m = manifest();
    const pub = psqlAsync(`BEGIN; ${publishSql(m)} SELECT pg_sleep(1.5); COMMIT;`);
    await new Promise(r => setTimeout(r, 500));
    const w = await psqlAsync(`${sql};`);
    const p = await pub;
    assert.equal(p.err, '', p.err); assert.equal(w.err, '', w.err);
    assert.ok(w.ms >= 700, `the writer waited (${w.ms} ms)`);
  });
}

test('a running writer: the publication gives way at once (AI_BASIS_BUSY), the writer commits', { skip }, async () => {
  reset();
  const m = manifest();
  const w = psqlAsync(`BEGIN; UPDATE public.naob_expression_glosses SET gloss_text = 'w' WHERE naob_slug = 's1'; SELECT pg_sleep(1.5); COMMIT;`);
  await new Promise(r => setTimeout(r, 400));
  const p = await psqlAsync(publishSql(m));
  assert.match(p.err, /AI_BASIS_BUSY/);
  assert.ok(p.ms < 1000, `gave way before deadlock detection (${p.ms} ms)`);
  assert.equal((await w).err, '');
});

test('a bulk writer stays within 48 exact keys (then one key for the whole kind) and still holds the publication', { skip }, async () => {
  reset();
  const n = psql(`BEGIN; INSERT INTO public.naob_expression_glosses SELECT gen_random_uuid(), 's1', 'b' || i, 'lemma ' || i, 't', 'direct',
    null, null, null, i, null, 'h1' FROM generate_series(1, 120) i;
    SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid(); COMMIT;`);
  assert.ok(Number(n.split('\n').pop()) <= 50, `advisory locks of the bulk transaction: ${n}`);
  reset();
  const m = manifest();
  const w = psqlAsync(`BEGIN; INSERT INTO public.naob_expression_glosses SELECT gen_random_uuid(), 'z' || i, 'b', 'other ' || i, 't', 'direct',
    null, null, null, i, null, null FROM generate_series(1, 120) i; SELECT pg_sleep(1.5); COMMIT;`);
  await new Promise(r => setTimeout(r, 400));
  const p = await psqlAsync(publishSql(m));
  assert.match(p.err, /AI_BASIS_BUSY/, 'the key of the whole kind holds the publication');
  await w;
});

test('continuation: the owner publishes and the row closes in the same transaction; a stranger writes nothing', { skip }, () => {
  reset();
  const insertCont = (token: string) => psql(`DELETE FROM private.d10_ai_review_continuation_v1;
    INSERT INTO private.d10_ai_review_continuation_v1 (id, job_id, entity_kind, entity_id, path, prefix_key, continuation_key, context_sha,
      missing, policy_version, reviewer, proposal_sha, proposal, context, status, claim_token, claimed_until) VALUES
    ('${CONT}', gen_random_uuid(), 'expression', '${E1}', 'g7', 'p', 'k', 'CTX', '{translation_en,translation_ua}', 'pol', '{}', 's', '{}', '{}',
     'reviewed', '${token}', now() + interval '60 s');`);
  insertCont(TOK);
  const stranger = publish(manifest(), { id: CONT, token: '00000000-0000-0000-0000-0000000000c2', context_sha: 'CTX' });
  assert.match(stranger.err, /AI_CONTINUATION_NOT_OWNER/);
  assert.equal(psql(`SELECT status FROM private.d10_ai_review_continuation_v1`), 'reviewed');
  assert.equal(psql(`SELECT string_agg(translation, ',') FROM public.entity_translations`), 'гаммель');
  const otherBasis = publish(manifest(), { id: CONT, token: TOK, context_sha: 'OTHER' });
  assert.match(otherBasis.err, /AI_CONTINUATION_NOT_OWNER/);
  const owner = publish(manifest(), { id: CONT, token: TOK, context_sha: 'CTX', note: 'written (G7 kept)' });
  assert.equal(owner.err, '', owner.err);
  assert.equal(psql(`SELECT status || '|' || close_note || '|' || coalesce(claim_token::text, '-') FROM private.d10_ai_review_continuation_v1`),
    'closed|written (G7 kept)|-');
  // a basis change after the review: rolled back, the continuation stays reviewed for the caller to supersede
  reset(); insertCont(TOK);
  const m = manifest();
  psql(`UPDATE public.expression_catalog SET verification_evidence = '{"x":2}'`);
  assert.match(publish(m, { id: CONT, token: TOK, context_sha: 'CTX' }).err, /AI_BASIS_CHANGED/);
  assert.equal(psql(`SELECT status FROM private.d10_ai_review_continuation_v1`), 'reviewed');
});

test('no manifest (or no read of this expression) -> AI_BASIS_MANIFEST_REQUIRED', { skip }, () => {
  reset();
  assert.match(publish([]).err, /AI_BASIS_MANIFEST_REQUIRED/);
  assert.match(publish(manifest().filter(x => x.kind !== 'expression_row')).err, /AI_BASIS_MANIFEST_REQUIRED/);
});

// ---- fixes of 10.12 (review of 1097): the first insert of an article into the cache; the continuation of another card
const absentCache = reads.map(([k, a]) => (k === 'ordbokene_cache' ? [k, { article_id: 200, dictionary_code: 'bm' }] : [k, a]) as const);
test('an article not yet cached: its first insert before the recheck -> AI_BASIS_CHANGED', { skip }, () => {
  reset();
  const m = manifest(absentCache);
  assert.equal(JSON.parse(psql(`SELECT public.d10_basis_read_v1('ordbokene_cache', ${q({ article_id: 200, dictionary_code: 'bm' })})::text`)).rows.length, 0);
  psql(`INSERT INTO public.ordbokene_article_cache VALUES (200, 'bm', '{"definition":"ny"}', now())`);
  assert.match(publish(m).err, /AI_BASIS_CHANGED: ordbokene_cache/);
});
test('an article not yet cached: its first insert during the publication waits for its commit', { skip }, async () => {
  reset();
  const m = manifest(absentCache);
  const pub = psqlAsync(`BEGIN; ${publishSql(m)} SELECT pg_sleep(1.5); COMMIT;`);
  await new Promise(r => setTimeout(r, 500));
  const w = await psqlAsync(`INSERT INTO public.ordbokene_article_cache VALUES (200, 'bm', '{"definition":"ny"}', now());`);
  const p = await pub;
  assert.equal(p.err, '', p.err); assert.equal(w.err, '', w.err);
  assert.ok(w.ms >= 700, `the first insert waited (${w.ms} ms)`);
});
test('swapped continuations of two expressions: nothing written, both continuations unchanged', { skip }, () => {
  reset();
  const E2 = '00000000-0000-0000-0000-0000000000e2', TB = '00000000-0000-0000-0000-0000000000c3';
  const CONT2 = '00000000-0000-0000-0000-0000000000d2';
  psql(`INSERT INTO public.expression_catalog VALUES ('${E2}', 'ha godt av', '{}', '{}');
    INSERT INTO public.entity_translations VALUES (gen_random_uuid(), '${E2}', null, 'uk', 'стара', 'expression_primary', 1, 'ai_fallback');
    INSERT INTO private.d10_ai_review_continuation_v1 (id, job_id, entity_kind, entity_id, path, prefix_key, continuation_key, context_sha,
      missing, policy_version, reviewer, proposal_sha, proposal, context, status, claim_token, claimed_until) VALUES
    ('${CONT}', gen_random_uuid(), 'expression', '${E1}', 'g7', 'p1', 'k1', 'CTX1', '{translation_en,translation_ua}', 'pol', '{}', 's', '{}', '{}', 'reviewed', '${TOK}', now() + interval '60 s'),
    ('${CONT2}', gen_random_uuid(), 'expression', '${E2}', 'g7', 'p2', 'k2', 'CTX2', '{translation_en,translation_ua}', 'pol', '{}', 's', '{}', '{}', 'reviewed', '${TB}', now() + interval '60 s');`);
  const m2 = manifest([['expression_row', { id: E2 }], ['card_content', { expression_id: E2 }]]);
  const wrong = psqlTry(`SELECT public.d10_publish_expression_guarded_v1('${E2}', 'v2', ${q(tr('feil kort'))}, NULL, ${q(m2)},
    ${q({ id: CONT, token: TOK, context_sha: 'CTX1' })})::text;`);
  assert.match(wrong.err, /AI_CONTINUATION_NOT_OWNER: the continuation belongs to another card/);
  const m1 = manifest();
  const wrong1 = publish(m1, { id: CONT2, token: TB, context_sha: 'CTX2' }, 'feil kort');
  assert.match(wrong1.err, /AI_CONTINUATION_NOT_OWNER: the continuation belongs to another card/);
  assert.equal(psql(`SELECT string_agg(e.lemma || '=' || t.translation, ',' ORDER BY e.lemma) FROM public.entity_translations t
    JOIN public.expression_catalog e ON e.id = t.expression_id`), 'fare feil=гаммель,ha godt av=стара');
  assert.equal(psql(`SELECT string_agg(status, ',' ORDER BY id) FROM private.d10_ai_review_continuation_v1`), 'reviewed,reviewed');
});

// ---- C-1207-21: the identity at the approval = the snapshot the review saw (history / recorded sha)
const fact = (items: unknown[]) => JSON.parse(psql(`SELECT public.d10_naob_basis_identity_v1(${q(items)})::text`));
function identities() {
  psql(`TRUNCATE private.naob_article_identity_v1, private.naob_publication_history_v1;
    INSERT INTO private.naob_article_identity_v1 (slug, source_html_sha256, source_fetched_at, identity) VALUES
      ('lys_3', 'ADJ', '2026-12-08 13:43:07+00', '{"headword":"lys","pos_bases":["adjective"],"anchors":["1"]}'),
      ('lys_3', 'NOUN', '2026-12-10 12:25:11+00', '{"headword":"lys","pos_bases":["noun"],"anchors":["62078163"]}');`);
}
test('a re-publication appends to the history (nothing overwritten)', { skip }, () => {
  reset();
  psql(`TRUNCATE private.naob_publication_history_v1;
    UPDATE private.naob_gloss_publications_v1 SET source_fetched_at = now() WHERE slug = 's1';
    UPDATE private.naob_gloss_publications_v1 SET source_fetched_at = now() + interval '1 hour' WHERE slug = 's1';`);
  assert.equal(psql(`SELECT count(*) FROM private.naob_publication_history_v1 WHERE slug = 's1' AND source_html_sha256 = 'h1'`), '2');
});
test('som et tent lys: approved at 11:34 while lys_3 = NOUN (published 11:31), re-fetched 12:25 -> the history gives NOUN', { skip }, () => {
  identities();
  psql(`INSERT INTO private.naob_publication_history_v1 (slug, source_html_sha256, source_fetched_at, published_at) VALUES
    ('lys_3', 'ADJ', '2026-12-08 13:43:07+00', '2026-12-08 13:43:08+00'),
    ('lys_3', 'NOUN', '2026-12-10 11:31:20+00', '2026-12-10 11:31:29+00'),
    ('lys_3', 'NOUN', '2026-12-10 12:25:11+00', '2026-12-10 12:25:12+00');`);
  const f = fact([{ k: 'old', slug: 'lys_3', at: '2026-12-10T11:34:18.418Z' }]);
  assert.equal(f.old.from, 'history'); assert.equal(f.old.sha, 'NOUN'); assert.deepEqual(f.old.identity.pos_bases, ['noun']);
  psql(`TRUNCATE private.naob_publication_history_v1`);   // without the history: the old rule takes the adjective (the defect)
  const g = fact([{ k: 'old', slug: 'lys_3', at: '2026-12-10T11:34:18.418Z' }]);
  assert.equal(g.old.from, 'fetched_at'); assert.equal(g.old.sha, 'ADJ');
});
test('A -> B -> A on one address and a late record with an early fetch time: the publication current THEN', { skip }, () => {
  identities();
  psql(`INSERT INTO private.naob_publication_history_v1 (slug, source_html_sha256, source_fetched_at, published_at) VALUES
    ('lys_3', 'ADJ', '2026-12-01 10:00+00', '2026-12-01 10:00+00'),
    ('lys_3', 'NOUN', '2026-12-02 10:00+00', '2026-12-02 10:00+00'),
    ('lys_3', 'ADJ', '2026-12-03 10:00+00', '2026-12-03 10:00+00'),
    ('lys_3', 'NOUN', '2026-12-03 09:00+00', '2026-12-05 10:00+00');`);   // fetched early, written late
  const at = (t: string) => fact([{ k: 'x', slug: 'lys_3', at: t }]).x.sha;
  assert.equal(at('2026-12-02T12:00:00Z'), 'NOUN');
  assert.equal(at('2026-12-03T12:00:00Z'), 'ADJ', 'A again');
  assert.equal(at('2026-12-04T12:00:00Z'), 'ADJ', 'the late record was not in the database yet');
  assert.equal(at('2026-12-05T12:00:00Z'), 'NOUN');
});
test('a recorded snapshot sha wins over any time', { skip }, () => {
  identities();
  const f = fact([{ k: 's', slug: 'lys_3', at: '2026-12-09T00:00:00Z', sha: 'NOUN' }]);
  assert.equal(f.s.from, 'snapshot'); assert.deepEqual(f.s.identity.pos_bases, ['noun']);
});
test('the guarded publication writes the reviewed snapshot of each NAOB address into the evidence', { skip }, () => {
  reset();
  const m = manifest();
  const rows = [{ language_code: 'uk', translation: 'ny', enrichment_evidence: { source: { sources: [{ provider: 'NAOB', slug: 's1' }] } } },
    { language_code: 'en', translation: 'new', enrichment_evidence: { source: { sources: [{ provider: 'NAOB', slug: 's1' }] } } }];
  const r = psqlTry(`SELECT public.d10_publish_expression_guarded_v1('${E1}', 'v2', ${q(rows)}, NULL, ${q(m)}, NULL)::text;`);
  assert.equal(r.err, '', r.err);
  const sent = JSON.parse(psql(`SELECT payload::text FROM private.capture`));
  for (const t of sent) {
    assert.equal(t.enrichment_evidence.basis_snapshots.length, 1);
    assert.equal(t.enrichment_evidence.basis_snapshots[0].slug, 's1');
    assert.equal(t.enrichment_evidence.basis_snapshots[0].source_html_sha256, 'h1');
  }
});
test('a gloss read by id stays current while its address moves A -> B: the old manifest -> AI_BASIS_CHANGED, nothing written', { skip }, () => {
  reset();
  const m = manifest([['expression_row', { id: E1 }], ['naob_gloss_ids', { ids: ['00000000-0000-0000-0000-00000000aa01'] }]]);
  psql(`UPDATE public.naob_expression_glosses SET source_html_sha256 = 'h1B' WHERE id = '00000000-0000-0000-0000-00000000aa01';
    UPDATE private.naob_gloss_publications_v1 SET source_html_sha256 = 'h1B' WHERE slug = 's1';`);
  const still = JSON.parse(psql(`SELECT public.d10_basis_read_v1('naob_gloss_ids', ${q({ ids: ['00000000-0000-0000-0000-00000000aa01'] })})::text`));
  assert.equal(still.rows[0].current, true, 'the gloss is still current on B');
  const r = publish(m);
  assert.match(r.err, /AI_BASIS_CHANGED: naob_gloss_ids/);
  assert.equal(psql(`SELECT string_agg(translation, ',') FROM public.entity_translations`), 'гаммель');
});
