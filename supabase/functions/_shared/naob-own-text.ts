// C-1216-10: NAOB puts its cross-references into the text of the explanation («gjøre (allment) kjent; jf. bringe for dagens
// lys»). «jf.» (jamfør, compare) and «se også» name OTHER words: they are no part of the meaning and must reach neither the
// generator nor a reviewer. 1153 of 10640 current explanations have one; 97 are nothing but a reference («jf. kurs»).
// The parts of an explanation stand between ; or | (outside parentheses). A part that starts with «jf.» / «se også» is a
// reference; «se X» is one only right after such a part («jf. dyppe lys ; se dyppe») - elsewhere it may be the meaning
// itself («iaktta; betrakte; se på»). Stored texts and the card are not changed.
const REFERENCE = /^(?:jf\.?|jamfør|se\s+også)(?:\s|$)/iu;

function parts(text: string): Array<{ text: string; sep: string }> {
  const out: Array<{ text: string; sep: string }> = []; let depth = 0, from = 0, sep = '';
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c === '(') depth++;
    else if (c === ')') depth = Math.max(0, depth - 1);
    // an unclosed parenthesis («refse (noen; jf. tilrettevise») must not hide the reference
    else if ((c === ';' || c === '|') && (depth === 0 || text.indexOf(')', i) < 0)) { out.push({ text: text.slice(from, i), sep }); sep = c; from = i + 1; }
  }
  out.push({ text: text.slice(from), sep });
  return out;
}

/** The own explanation of a NAOB text without its cross-references; '' when the text is only a reference. */
export function naobOwnText(value: unknown): string {
  const text = String(value ?? '');
  if (!/(?:^|[^\p{L}])(?:jf|jamfør|se\s+også)(?:[^\p{L}]|$)/iu.test(text)) return text.trim();
  // a usage label before the text («[sjelden] jf. X») is kept apart
  const label = text.match(/^\s*\[[^\]]*\]\s*/u)?.[0] ?? '';
  let after = false; const kept: string[] = [];
  for (const part of parts(text.slice(label.length))) {
    const t = part.text.trim();
    if (REFERENCE.test(t) || (after && /^se\s/iu.test(t))) { after = true; continue; }
    if (!t) continue;
    after = false;
    kept.push((kept.length ? (part.sep === '|' ? ' | ' : '; ') : '') + t);
  }
  const own = kept.join('')
    // in parentheses: «(jf. inn )», «(…; jf. spille for døra)»
    .replace(/\s*\(\s*(?:jf\.?|se også)\s[^()]*\)/giu, '').replace(/\s*;\s*(?:jf\.?|se også)\s[^();]*\)/giu, ')')
    // at the end after a comma: «til forskjell fra vende for vinden , jf. for»
    .replace(/\s*,\s*jf\.\s[^;|()]*$/iu, '').trim();
  return own ? (label.trim() ? `${label.trim()} ${own}` : own) : '';
}
