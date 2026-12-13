// R2 (27.11.2026, agreed): what G7 (the re-check of a card's old AI translation) does with the old pairs, decided
// against the EXPECTED main sense of today's basis before the review. Pure (tests/r2-main-sense-plan.test.mts).
//   keep        - the first old pair renders the expected sense (or nothing to decide: no expected sense, one sense);
//   reorder     - the expected sense is the old SECOND pair, and both languages are bound to their senses (UK and EN
//                 rows name the same sense refs): the pairs swap, the review checks them again in the new order;
//   regenerate  - the expected sense is not among the old pairs, or the binding of a pair is not proven (an EN row
//                 without its sense, a row without a sense where the basis has several): no old text is kept, a new
//                 translation is made for the expected sense.
import { basisSenses, expectedMainSense, type ExpectedMainSense } from './pos-sense-guard.ts';

export type OldRow = { translation: string; sense: string | null };
export type KeptPlan = { action: 'keep' | 'reorder' | 'regenerate'; reason: string; expected: ExpectedMainSense;
  uk: string[]; en: string[]; senseRefs: string[] };

export function planKeptPairs(source: any, uk: OldRow[], en: OldRow[]): KeptPlan {
  // Older reviews used one address per gloss. Accept only unambiguous
  // aliases in this exact basis. Never mutate a stored proposal or its proof.
  if (source?.basis === 'expression' && Array.isArray(source.senses) &&
      source.senses.some((s: any) => Array.isArray(s?.legacy_refs))) {
    const current = (r: OldRow): OldRow => {
      if (!r.sense) return r;
      const owners = source.senses.filter((s: any) => s.ref === r.sense ||
        (s.source === 'Ordbokene' && Array.isArray(s.legacy_refs) && s.legacy_refs.includes(r.sense)));
      return owners.length === 1 ? { ...r, sense: owners[0].ref } : r;
    };
    uk = uk.map(current);
    en = en.map(current);
  }
  const expected = expectedMainSense(source);
  const ukT = uk.map((r) => r.translation.trim()), enT = en.map((r) => r.translation.trim());
  const ukRefs = uk.map((r) => r.sense), enRefs = en.map((r) => r.sense);
  const same = (reason: string): KeptPlan => ({ action: 'keep', reason, expected, uk: ukT, en: enT,
    senseRefs: ukRefs.filter((x): x is string => Boolean(x)) });
  // Two previously distinct gloss addresses can now resolve to the SAME section.
  if ([ukRefs, enRefs].some(refs => refs.length > 1 && refs[0] && refs[0] === refs[1]) &&
      source?.basis === 'expression' && source.senses?.some((s: any) => s?.legacy_refs?.length)) {
    return { action: 'regenerate', reason: 'duplicate_section', expected, uk: [], en: [], senseRefs: [] };
  }
  if (!expected.ref) return same(`no_expected_sense:${expected.reason ?? 'none'}`);
  if (basisSenses(source).senses.length < 2) return same('single_sense_basis');
  // both languages carry sense addresses: the pairs are built BY ADDRESS in every branch (external review 27.11: the
  // keep branch used the old EN order - UK [2, 4] with EN [4, 2] went to the review crossed)
  const enBound = enRefs.length > 0 && enRefs.every(Boolean);
  const boundBoth = uk.length === en.length && ukRefs.every(Boolean) && enBound &&
    new Set(ukRefs).size === ukRefs.length && new Set(enRefs).size === enRefs.length &&
    ukRefs.every((r) => enRefs.includes(r));
  if (ukRefs[0] === expected.ref) {
    if (boundBoth) return { action: 'keep', reason: 'first_pair_is_expected', expected, uk: ukT,
      en: ukRefs.map((r) => enT[enRefs.indexOf(r)]), senseRefs: ukRefs as string[] };
    // EN rows name senses, but not the same ones as UK: the pairing is not proven -> a new translation
    if (enRefs.some(Boolean)) return { action: 'regenerate', reason: 'pair_binding_unproven', expected, uk: [], en: [], senseRefs: [] };
    return same('first_pair_is_expected');
  }
  // an old single row written before rows carried a sense address (before C-1117-06, or an expression before R4): not
  // invalidated by the format change (agreed R8 condition) - it is put to the review AS the expected sense; the review
  // keeps it only if it renders that sense, otherwise a new translation is made
  if (uk.length === 1 && !ukRefs[0]) return { action: 'keep', reason: 'old_row_without_address', expected,
    uk: ukT, en: enT, senseRefs: [expected.ref] };
  const regenerate = (reason: string): KeptPlan => ({ action: 'regenerate', reason, expected, uk: [], en: [], senseRefs: [] });
  const i = ukRefs.indexOf(expected.ref);
  if (i < 0) return regenerate(ukRefs.some((r) => !r) ? 'old_pair_without_sense' : 'expected_sense_missing');
  // reorder only with both languages bound: every UK and EN row names a sense, the same set, one row per sense
  if (!boundBoth) return regenerate('pair_binding_unproven');
  const order = [i, ...ukRefs.map((_, k) => k).filter((k) => k !== i)];
  return { action: 'reorder', reason: 'expected_sense_was_second', expected,
    uk: order.map((k) => ukT[k]), en: order.map((k) => enT[enRefs.indexOf(ukRefs[k])]),
    senseRefs: order.map((k) => ukRefs[k] as string) };
}

// R8: the record saved with every AI translation row: what was expected, what was accepted, what G7 did, and why a
// row has no sense address when it has none. Additive: an old row without it stays valid.
export function mainSenseRecord(source: any, acceptedRef: string | null, g7: string | null): Record<string, unknown> {
  const e = expectedMainSense(source);
  return { version: 'r2_main_sense_v1', expected_ref: e.ref, expected_basis: e.basis, expected_reason: e.reason,
    basis_kind: e.kind, offered_refs: e.offered, accepted_ref: acceptedRef,
    basis_step: typeof source?.basis_step === 'string' ? source.basis_step : (source?.basis === 'expression' ? 'expression' : source?.article_id ? 'ordbokene_article' : null),
    basis_source: typeof source?.basis_source === 'string' ? source.basis_source : null,
    g7: g7 ?? 'new', ...(acceptedRef ? {} : { no_ref_reason: e.offered.length ? 'answer_named_no_sense' : 'source_gives_no_sense_address' }) };
}

// C-1127 (27.11.2026, agreed with the external review): which old AI rows G7 puts to the review. Bound as before: the
// same number per language (1 or 2), two rows only with a sense address on each Ukrainian row. Otherwise, when both
// languages are present (two rows without addresses - summer rows written before C-1117-06 - or unequal numbers), the
// RANK-1 row of each language is the old pair, reviewed against the one expected sense; the second, unproven pair
// leaves only with the successful write of the accepted one (the publish replaces all AI rows of the language). A UK and
// EN rank-1 addressed to different senses still regenerate (planKeptPairs). No English row: null (new translation).
export function selectOldPairs<T>(uk: T[], en: T[], ref: (r: T) => string | null):
  { uk: T[]; en: T[]; rank1Only: boolean } | null {
  if (!uk.length || !en.length) return null;
  const bound = uk.length === en.length && uk.length <= 2 && (uk.length === 1 || uk.every((r) => Boolean(ref(r))));
  if (bound) return { uk, en, rank1Only: false };
  return { uk: [uk[0]], en: [en[0]], rank1Only: true };
}

// M301. Select a candidate for review only. A rank or the first ref of a shared
// proposal is never proof of the second row's meaning.
export function singleReviewCandidate<T extends { translation_rank?: number | null; translation?: string;
    enrichment_evidence?: any }>(rows: T[], source: any): T | undefined {
  const [first, second] = rows;
  if (rows.length !== 2 || first.translation_rank !== 1 || second.translation_rank !== 2) return first;
  const a = first.enrichment_evidence, b = second.enrichment_evidence;
  if (a?.review?.status !== 'accepted' || b?.review?.status !== 'accepted' ||
      a.g7_unconfirmed || b.g7_unconfirmed) return first;
  if (typeof a.sense_ref !== 'string' || !a.sense_ref.trim() ||
      typeof b.sense_ref !== 'string' || !b.sense_ref.trim() || a.sense_ref === b.sense_ref) return first;
  const basis = basisSenses(source);
  const expected = expectedMainSense(source);
  if (basis.kind !== 'ordered' || basis.senses.filter(s => s.ref === a.sense_ref).length !== 1 ||
      basis.senses.filter(s => s.ref === b.sense_ref).length !== 1 ||
      !expected.offered.includes(a.sense_ref) || expected.ref !== b.sense_ref) return first;
  // Only the retained Lexin path has a stable entry identity checked again by the SQL writer.
  const held = source?.retained_language_basis;
  if (held?.source !== 'lexin' || !String(held.entry_id ?? '').trim()) return first;
  const partner = held.sense_ref;
  if ((partner != null && partner !== b.sense_ref) || first.translation?.trim().toLowerCase() === second.translation?.trim().toLowerCase()) return first;
  return second;
}
