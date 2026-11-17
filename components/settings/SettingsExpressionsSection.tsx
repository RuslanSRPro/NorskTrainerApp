import { AppLanguage } from '@/services/i18n';
import { useSettingsStore } from '@/store/settingsStore';

import { GlassSettingsRow } from './GlassSettingsRow';
import { GlassSettingsSection } from './GlassSettingsSection';

type Props = {
  lang: AppLanguage;
};

// C-1117-12 (agreed 17.11.2026): proverbs are not members of a word's Lexeme 360 family; they stay in the catalog and
// in search. With this switch on they are shown in the family too, labelled "Прислів'я" (local to this device).
export function SettingsExpressionsSection({ lang }: Props) {
  const { show_proverbs, setShowProverbs } = useSettingsStore();

  const title = lang === 'ua' ? 'Вирази' : lang === 'no' ? 'Uttrykk' : 'Expressions';
  const proverbsTitle =
    lang === 'ua' ? "Показувати прислів'я" : lang === 'no' ? 'Vis ordtak' : 'Show proverbs';

  return (
    <GlassSettingsSection title={title}>
      <GlassSettingsRow
        icon="📜"
        title={proverbsTitle}
        switchValue={show_proverbs}
        onSwitchChange={(v) => setShowProverbs(v)}
        isLast
      />
    </GlassSettingsSection>
  );
}
