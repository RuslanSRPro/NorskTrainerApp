// components/VariantLemmaText.tsx
//
// D10 25.11.2026 (C-1123-31, agreed): a card for one dictionary entry with several spellings
// ("[være|bli] skilt") shows its title as "være / bli skilt"; the words that differ between the
// spellings get their own colour, the " / " and the common words stay in the title colour.
import React from 'react';
import { Text } from 'react-native';
import { hasSpellingVariants, variantSegments } from '../supabase/functions/_shared/expression-variants';

export const VARIANT_COLOR = '#2E86AB';

export type VariantTextSegment = { text: string; variant: boolean };

/** The shown title (already formatted, maybe with "å ") cut into common and differing parts; null: no variants. */
export function variantTitleSegments(display: string, rawLemma: string): VariantTextSegment[] | null {
  const raw = String(rawLemma ?? '');
  const shown = String(display ?? '');
  if (!shown || !hasSpellingVariants(raw)) return null;
  const groups = variantSegments(raw).filter((x) => x.variant).map((x) => x.text);
  const out: VariantTextSegment[] = [];
  let cursor = 0;
  for (const group of groups) {
    const at = shown.indexOf(group, cursor);
    if (at < 0) continue;
    if (at > cursor) out.push({ text: shown.slice(cursor, at), variant: false });
    for (const piece of group.split(/(\s\/\s)/)) {
      if (piece) out.push({ text: piece, variant: piece.trim() !== '/' });
    }
    cursor = at + group.length;
  }
  if (cursor < shown.length) out.push({ text: shown.slice(cursor), variant: false });
  return out.some((x) => x.variant) ? out : null;
}

/** Children for a <Text>: the title with the differing words coloured, or the plain title. */
export function variantTitleNodes(display: string, rawLemma: string, color = VARIANT_COLOR): React.ReactNode {
  const segments = variantTitleSegments(display, rawLemma);
  if (!segments) return display;
  return segments.map((segment, index) => segment.variant
    ? <Text key={`v-${index}`} style={{ color }}>{segment.text}</Text>
    : segment.text);
}
