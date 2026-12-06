import { useCallback, useLayoutEffect, useState } from 'react';
import { StyleSheet, Text, TouchableOpacity, View } from 'react-native';
import type { TextStyle } from 'react-native';

import { Lexeme360 } from '@/components/Lexeme360';
import { VerificationBadge } from '@/components/VerificationBadge';
import { HomonymsButton } from '@/components/HomonymsButton';
import { SynonymsBadge } from '@/components/SynonymsBadge';
import { LevelBadge } from '@/components/LevelBadge';
import { useTheme } from '@/contexts/ThemeContext';
import { AppLanguage, t } from '@/services/i18n';

type Props = {
  current: any;
  isDark: boolean;
  s: any;
  appLanguage: AppLanguage;
  taskTitle: string;
  getCategoryLabel: (cat: string, word?: any) => string;
  getMainWord: (w: any) => string;
  hasVerification: (w: any) => boolean;
  hasRelations: (w: any) => boolean;
};

// Measure at the preferred size, independent of the row's current width or fitted size.
function LabelMeasure({ text, fontSize, fontWeight, onWidth }: {
  text: string; fontSize: number; fontWeight: TextStyle['fontWeight']; onWidth: (width: number) => void;
}) {
  return (
    <View pointerEvents="none" aria-hidden style={styles.measure}>
      <Text numberOfLines={1} style={{ fontSize, fontWeight }}
        onLayout={e => onWidth(e.nativeEvent.layout.width)}>{text}</Text>
    </View>
  );
}

type RelationButtonProps = {
  label: string;
  onPress: () => void;
  fillRow: boolean;
  preferredSize: number;
  fontSize: number;
  paddingHorizontal: number;
  tint: { backgroundColor: string; color: string };
  reportWidth: (label: string, width: number) => void;
};

function RelationButton({ label, onPress, fillRow, preferredSize, fontSize, paddingHorizontal, tint, reportWidth }: RelationButtonProps) {
  // A relation can disappear when the card, language or synonym filter changes.
  useLayoutEffect(() => () => reportWidth(label, 0), [label, reportWidth]);
  return (
    <TouchableOpacity onPress={onPress} accessibilityRole="button" accessibilityLabel={label}
      activeOpacity={0.7} hitSlop={{ top: 4, bottom: 4 }}
      style={[styles.button, { backgroundColor: tint.backgroundColor, paddingHorizontal, flexGrow: fillRow ? 1 : 0 }]}>
      <LabelMeasure text={label} fontSize={preferredSize} fontWeight="500" onWidth={w => reportWidth(label, w)} />
      <Text numberOfLines={1} style={{ color: tint.color, fontSize, fontWeight: '500' }}>{label}</Text>
    </TouchableOpacity>
  );
}

export function TrainingMeta({
  current, isDark, s, appLanguage, taskTitle, getCategoryLabel, getMainWord, hasVerification, hasRelations,
}: Props) {
  const { fonts } = useTheme();
  const caption = [getCategoryLabel(current.category || current.type || '', current), taskTitle].filter(Boolean).join(' · ');
  const [captionSpace, setCaptionSpace] = useState(0);
  const [captionWidth, setCaptionWidth] = useState(0);
  const [rowWidth, setRowWidth] = useState(0);
  const [labelWidths, setLabelWidths] = useState<Record<string, number>>({});
  const reportWidth = useCallback((label: string, width: number) => {
    setLabelWidths(previous => {
      if ((previous[label] ?? 0) === width) return previous;
      const next = { ...previous };
      if (width) next[label] = width;
      else delete next[label];
      return next;
    });
  }, []);

  const preferredSize = fonts.meta + 1;
  const widths = Object.values(labelWidths);
  const textWidth = widths.reduce((sum, width) => sum + width, 0);
  const count = widths.length;
  const freeWidth = rowWidth - Math.max(0, count - 1) * BUTTON_GAP;
  // Reduce padding first. All visible labels then share one scale, including at large system font sizes.
  const padding = count && rowWidth ? Math.max(3, Math.min(10, (freeWidth - textWidth - count * 2) / (2 * count))) : 10;
  const scale = textWidth && rowWidth ? Math.min(1, Math.max(0, freeWidth - count * (2 * padding + 2)) / textWidth) : 1;
  const captionScale = captionSpace && captionWidth ? Math.min(1, (captionSpace - 1) / captionWidth) : 1;

  function trigger(key: 'homonyms' | 'synonyms' | 'expressions') {
    const warm = key === 'homonyms';
    const tint = warm
      ? { color: isDark ? '#FFDEB6' : '#683F1F', backgroundColor: isDark ? '#BA874033' : '#E8D6BE66' }
      : { color: isDark ? '#E7DDFF' : '#503576', backgroundColor: isDark ? '#9A7ACD38' : '#D8CBF080' };
    return (onPress: () => void) => (
      <RelationButton label={t(key, appLanguage)} onPress={onPress} fillRow={count === 3} preferredSize={preferredSize}
        fontSize={Math.max(1, preferredSize * scale)} paddingHorizontal={padding} tint={tint} reportWidth={reportWidth} />
    );
  }

  return (
    <View style={s.metaRow}>
      <View style={s.metaTop}>
        <View style={styles.caption} onLayout={e => setCaptionSpace(e.nativeEvent.layout.width)}>
          <LabelMeasure text={caption} fontSize={fonts.meta} fontWeight="400" onWidth={setCaptionWidth} />
          <Text numberOfLines={1} adjustsFontSizeToFit style={[s.metaCaption, { fontSize: Math.max(1, fonts.meta * captionScale) }]}>
            {caption}
          </Text>
        </View>
        {current?.id ? <LevelBadge entityId={current.id} lang={appLanguage} /> : null}
        {hasVerification(current) ? (
          <VerificationBadge tier={current.verification_tier} sourceVerified={current.source_verified}
            evidence={current.verification_evidence} lemma={current.lemma || current.word}
            size="sm" lang={appLanguage} entityId={current.id} />
        ) : null}
      </View>

      <View style={styles.actions} onLayout={e => setRowWidth(e.nativeEvent.layout.width)}>
        <HomonymsButton cardCount={current.homonym_card_count} cards={current.homonyms}
          lexemeId={current.id} lemma={current.lemma || current.word}
          lang={appLanguage} renderTrigger={trigger('homonyms')} />
        <SynonymsBadge synonyms={current.synonyms} lemma={current.lemma || current.word}
          size="sm" lang={appLanguage} lexemeId={current.id} renderTrigger={trigger('synonyms')} />
        {hasRelations(current) ? (
          <Lexeme360 lexemeId={current.id} lemma={getMainWord(current)}
            pos={current.pos || current.category || current.type} lang={appLanguage} renderTrigger={trigger('expressions')} />
        ) : null}
      </View>
    </View>
  );
}

const BUTTON_GAP = 6;
const styles = StyleSheet.create({
  caption: { flex: 1, minWidth: 0, overflow: 'hidden' },
  actions: { flexDirection: 'row', alignItems: 'center', justifyContent: 'flex-end', gap: BUTTON_GAP },
  button: {
    flexShrink: 1, minWidth: 0, alignItems: 'center', justifyContent: 'center',
    minHeight: 34, marginTop: 6, paddingVertical: 5, borderRadius: 18, overflow: 'hidden',
  },
  measure: {
    position: 'absolute', left: 0, top: 0, width: 2000, height: 0,
    alignItems: 'flex-start', overflow: 'hidden',
  },
});
