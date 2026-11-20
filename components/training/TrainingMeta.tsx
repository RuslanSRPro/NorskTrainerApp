import { Text, View } from 'react-native';

import { Lexeme360 } from '@/components/Lexeme360';
import { VerificationBadge } from '@/components/VerificationBadge';
import { HomonymsButton } from '@/components/HomonymsButton';
import { SynonymsBadge } from '@/components/SynonymsBadge';
import { GlassSurface } from '@/components/ui/glass/GlassSurface';
// C-1119-10: display level of the card (A1 ... C2) in training too
import { LevelBadge } from '@/components/LevelBadge';
import { AppLanguage } from '@/services/i18n';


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

export function TrainingMeta({
  current,
  isDark,
  s,
  appLanguage,
  taskTitle,
  getCategoryLabel,
  getMainWord,
  hasVerification,
  hasRelations,
}: Props) {
  return (
    <View style={s.metaRow}>
      <View style={s.metaLeft}>
        <GlassSurface
          variant="badge"
          dark={isDark}
          style={s.tagGlass}
          contentStyle={s.tagInner}
        >
          <Text style={s.tagText}>
            {getCategoryLabel(current.category || current.type || '', current)}
          </Text>
        </GlassSurface>

        <GlassSurface
          variant="badge"
          dark={isDark}
          style={s.tagGlass}
          contentStyle={s.tagInner}
        >
          <Text style={s.tagTextMuted}>{taskTitle}</Text>
        </GlassSurface>

        {current?.id ? <LevelBadge entityId={current.id} lang={appLanguage} /> : null}
      </View>

      <View style={s.tools}>
        {/* D10 16.10.2026 (agreed): right to left: help (always), 360, homonyms, (synonyms) */}
        {/* D10 stage E (R5): other cards with the same lemma; hidden when none */}
        <HomonymsButton
          cardCount={current.homonym_card_count}
          cards={current.homonyms}
          lexemeId={current.id}
          lemma={current.lemma || current.word}
          lang={appLanguage as any}
        />

        {/* D10 07.11.2026 (agreed): synonyms between homonyms and 360, the same
            badge as in the search card. Hidden when the card has no synonyms;
            hidden icons leave no gap (the row uses gap, empty badges render nothing). */}
        <SynonymsBadge
          synonyms={current.synonyms}
          lemma={current.lemma || current.word}
          size="sm"
          lang={appLanguage as any}
          lexemeId={current.id}
        />

        {hasRelations(current) ? (
          <Lexeme360
            lexemeId={current.id}
            lemma={getMainWord(current)}
            pos={current.pos || current.category || current.type}
            lang={appLanguage as any}
          />
        ) : null}

        {hasVerification(current) ? (
          <VerificationBadge
            tier={current.verification_tier}
            sourceVerified={current.source_verified}
            evidence={current.verification_evidence}
            lemma={current.lemma || current.word}
            size="sm"
            lang={appLanguage as any}
            entityId={current.id}
          />
        ) : null}
      </View>
    </View>
  );
}
