import type { ComponentProps } from 'react';
import { useState } from 'react';
import { StyleSheet, Text, View, type StyleProp, type TextStyle } from 'react-native';

import { CompoundWordText } from '@/components/CompoundWordText';

type Props = Omit<ComponentProps<typeof CompoundWordText>, 'style'> & {
  style: StyleProp<TextStyle>;
};

const MIN_TITLE_SIZE = 18;

export function TrainingWordTitle({ value, style, ...wordProps }: Props) {
  const [availableWidth, setAvailableWidth] = useState(0);
  const [naturalWidth, setNaturalWidth] = useState(0);
  const { marginBottom, ...typography } = StyleSheet.flatten(style) ?? {};
  const preferredSize = typography.fontSize ?? 32;
  const fits = availableWidth > 0 && naturalWidth > availableWidth;
  // Leave a little room for rounding. Very long phrases wrap at a readable size.
  const fontSize = fits
    ? Math.min(preferredSize, Math.max(MIN_TITLE_SIZE, Math.floor(preferredSize * (availableWidth - 2) / naturalWidth)))
    : preferredSize;
  const ratio = fontSize / preferredSize;

  return (
    <View style={[styles.root, { marginBottom }]} onLayout={e => setAvailableWidth(e.nativeEvent.layout.width)}>
      <View pointerEvents="none" aria-hidden style={styles.measure}>
        <Text numberOfLines={1} style={typography} onLayout={e => setNaturalWidth(e.nativeEvent.layout.width)}>
          {value}
        </Text>
      </View>
      <CompoundWordText {...wordProps} value={value} style={[typography, {
        fontSize,
        lineHeight: typography.lineHeight === undefined ? undefined : typography.lineHeight * ratio,
        letterSpacing: typography.letterSpacing === undefined ? undefined : typography.letterSpacing * ratio,
      }]} />
    </View>
  );
}

const styles = StyleSheet.create({
  root: { alignSelf: 'stretch', minWidth: 0, overflow: 'hidden' },
  // A single line at the original size supplies the real width on native and web.
  measure: { position: 'absolute', left: 0, top: 0, width: 8192, height: 0, alignItems: 'flex-start', overflow: 'hidden' },
});
