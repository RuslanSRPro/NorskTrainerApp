// Shared criteria for the independent word and expression reviewers.
export const TRANSLATION_QUALITY_RULE = `Assess these criteria separately before deciding whether a translation is supported.
uk_scope_supported and en_scope_supported: when own definitions are supplied (including definitions inside source records),
compare each requested equivalent with its selected source sense. The no_article label alone never waives those definitions.
When the permitted approximate context has no own explanation (no_definition, or a confirmed entry explicitly without an explanation),
use a reliably known ordinary meaning of the exact lemma and requested part of speech. Missing definitions alone
are not a failed scope check. Do not demand a dictionary quotation on this path. If no reliable meaning is known,
reject that meaning honestly. Whole-unit usage-only evidence remains limited to the supplied exact contexts.
Reject an added subtype, participant, cause, result, intensity or restriction unsupported by the applicable basis.
A conventional equivalent may use different grammar, but it must not replace a general category with one specific member.
The proposed other-language translation, example and previous AI notes do not establish the source meaning.
uk_well_formed: the requested Ukrainian equivalent is idiomatic, grammatical and usable as a learner-dictionary entry.
Check Ukrainian independently of how understandable the English is. Reject an understandable but unnatural calque.
For single words use the correct citation form; for expressions, an idiomatic phrase or complete speech act is valid.
same_selected_sense: the requested Ukrainian/English equivalents and any retained other-language equivalent refer to the
same chosen sense, with the same semantic scope and participants. Natural synonymous wording is allowed.
Set criteria for unrequested translations to true. If only one language is available, same_selected_sense is true.
Do not use a bad example or a highlight issue to reject an independently correct translation.
quality_reason names every failed criterion and the concrete unsupported detail, grammatical issue or sense conflict.
Leave quality_reason empty when these criteria pass. These checks supplement the existing semantic checks.`;

export function translationQualityProperties(provider: 'openai' | 'gemini') {
  const boolean = { type: provider === 'gemini' ? 'BOOLEAN' : 'boolean' };
  return {
    uk_scope_supported: boolean,
    en_scope_supported: boolean,
    uk_well_formed: boolean,
    same_selected_sense: boolean,
    quality_reason: { type: provider === 'gemini' ? 'STRING' : 'string' },
  };
}

export function translationQualityResult(input: { missing?: unknown }, verdict: any) {
  const requested = Array.isArray(input.missing) ? input.missing : ['translation_ua', 'translation_en'];
  const wantsUk = requested.includes('translation_ua');
  const wantsEn = requested.includes('translation_en');
  const failed: string[] = [];
  if (wantsUk && verdict?.uk_scope_supported !== true) failed.push('uk_scope_supported');
  if (wantsUk && verdict?.uk_well_formed !== true) failed.push('uk_well_formed');
  if (wantsEn && verdict?.en_scope_supported !== true) failed.push('en_scope_supported');
  const pairOk = !(wantsUk || wantsEn) || verdict?.same_selected_sense === true;
  if (!pairOk) failed.push('same_selected_sense');
  return {
    uk: !wantsUk || (verdict?.uk_scope_supported === true && verdict?.uk_well_formed === true && pairOk),
    en: !wantsEn || (verdict?.en_scope_supported === true && pairOk),
    pair: pairOk,
    reason: failed.length
      ? 'TRANSLATION_QUALITY_FAILED: ' + failed.join(', ') +
        (typeof verdict?.quality_reason === 'string' && verdict.quality_reason.trim() ? ' — ' + verdict.quality_reason.trim() : '')
      : '',
  };
}
