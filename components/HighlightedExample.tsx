import React from 'react';
import { Text, type TextProps } from 'react-native';
import { highlightEvidence, storedHighlightRanges } from '../supabase/functions/_shared/example-highlights';
import { variantWordRanges } from '../supabase/functions/_shared/expression-variants';
import { VARIANT_COLOR } from './VariantLemmaText';

function escapePattern(value: string): string { return value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
function legacyRange(text: string, phrase: string) {
  const normalized = phrase.replace(/^å\s+/i, '').trim();
  if (!normalized) return [];
  const pattern = normalized.split(/(\[[^\]]+\])/g).map(part =>
    part.startsWith('[') && part.endsWith(']')
      ? `(?:${part.slice(1, -1).split('|').map(escapePattern).join('|')})`
      : escapePattern(part).replace(/\s+/g, '\\s+')).join('')
    .replace(/^gripe(?=\\s|$)/i, '(?:gripe|griper|grep|grepet)')
    .replace(/\\s\+seg(?=\\s|$)/gi, '\\s+(?:seg|meg|deg|oss|dere)');
  try {
    const match = new RegExp(`(?<![\\p{L}\\p{N}])(?:${pattern})(?![\\p{L}\\p{N}])`, 'iu').exec(text);
    return match ? [{ start: match.index, end: match.index + match[0].length }] : [];
  } catch { return []; }
}
/** The highlighted ranges of an example: the stored (reviewed) fragments, else the lemma searched in the text. */
export function exampleHighlightRanges(text: string, phrase: string, evidence?: unknown, language: 'nb' | 'uk' = 'nb') {
  // C-1123-49: reviewed highlights of AI examples (top level) and of AI-translated Lexin sentences (ai_translation)
  return highlightEvidence(evidence)
    ? storedHighlightRanges(text, evidence, language) ?? [] : legacyRange(text, phrase);
}
const HIGHLIGHT = { color: '#8B4513', fontWeight: '700' } as const;
export function HighlightedExample({ text, phrase = '', compact = false, textStyle, evidence, language = 'nb', ...props }:
  { text: string; phrase?: string; compact?: boolean; textStyle?: TextProps['style']; evidence?: unknown; language?: 'nb' | 'uk' } & TextProps) {
  const ranges = exampleHighlightRanges(text, phrase, evidence, language);
  const parts: React.ReactNode[] = [];
  let cursor = 0;
  for (const range of ranges) {
    parts.push(text.slice(cursor, range.start));
    // C-1123-31 (agreed 25.11.2026): one entry with several spellings - inside the highlighted words, the
    // words of the spelling used here get the variant colour (as in the title)
    const variantWords = language === 'nb' ? variantWordRanges(text, range, phrase) : [];
    if (!variantWords.length) {
      parts.push(<Text key={range.start} style={HIGHLIGHT}>{text.slice(range.start, range.end)}</Text>);
    } else {
      let inner = range.start;
      const pieces: React.ReactNode[] = [];
      for (const w of variantWords) {
        if (w.start > inner) pieces.push(text.slice(inner, w.start));
        pieces.push(<Text key={`v-${w.start}`} style={{ color: VARIANT_COLOR }}>{text.slice(w.start, w.end)}</Text>);
        inner = w.end;
      }
      if (inner < range.end) pieces.push(text.slice(inner, range.end));
      parts.push(<Text key={range.start} style={HIGHLIGHT}>{pieces}</Text>);
    }
    cursor = range.end;
  }
  parts.push(text.slice(cursor));
  return <Text {...props} style={[compact && { fontSize: 14, lineHeight: 19 }, textStyle, props.style]}>{parts}</Text>;
}
