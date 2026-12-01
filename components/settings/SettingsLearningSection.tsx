import { useMemo, useState } from 'react';

import { AppLanguage } from '@/services/i18n';
import { CategoryFilter, DailyLimit, StudySet } from '@/services/settings';
import { useSettingsStore } from '@/store/settingsStore';

import { GlassBottomSheet } from './GlassBottomSheet';
import { GlassSettingsRow } from './GlassSettingsRow';
import { GlassSettingsSection } from './GlassSettingsSection';

type SheetType = 'studySet' | 'category' | 'dailyLimit' | 'myLevel' | null;

type Props = {
  lang: AppLanguage;
};

export function SettingsLearningSection({ lang }: Props) {
  const {
    study_set,
    category_filters,
    daily_limit,
    updateSetting,
    my_level,
    setMyLevel,
    train_reference_words,
    setTrainReferenceWords,
  } = useSettingsStore();

  const [sheet, setSheet] = useState<SheetType>(null);

  const title = lang === 'ua' ? 'Навчання' : lang === 'no' ? 'Læring' : 'Learning';

  const studyTitle = lang === 'ua' ? 'Набір слів' : lang === 'no' ? 'Studiesett' : 'Study set';
  const categoryTitle = lang === 'ua' ? 'Категорії' : lang === 'no' ? 'Kategorier' : 'Categories';
  const dailyTitle = lang === 'ua' ? 'Денна ціль' : lang === 'no' ? 'Dagsmål' : 'Daily goal';
  // C-1119-10 (agreed 20.11.2026): my level filters what the app offers (Lexeme 360, synonyms); added cards stay
  const levelTitle = lang === 'ua' ? 'Мій рівень' : lang === 'no' ? 'Mitt nivå' : 'My level';
  const levelOptions = useMemo(
    () => [
      { id: 'A1', title: 'A1' },
      { id: 'A2', title: lang === 'ua' ? 'A2 (A1–A2)' : 'A2 (A1–A2)' },
      { id: 'B1', title: 'B1 (A1–B1)' },
      { id: 'B2', title: 'B2 (A1–B2)' },
      { id: 'C1', title: 'C1 (A1–C1)' },
      { id: 'all', title: lang === 'ua' ? 'Усі рівні' : lang === 'no' ? 'Alle nivåer' : 'All levels' },
    ],
    [lang],
  );

  const studyOptions = useMemo(
    () => [
      { id: 'all', title: lang === 'ua' ? 'Усі слова' : lang === 'no' ? 'Alle ord' : 'All words' },
      { id: 'new', title: lang === 'ua' ? 'Нові' : lang === 'no' ? 'Nye' : 'New' },
      { id: 'weak', title: lang === 'ua' ? 'Слабкі' : lang === 'no' ? 'Svake' : 'Weak' },
      { id: 'due', title: 'Due' },
    ],
    [lang],
  );

  const categoryOptions = useMemo(
    () => [
      { id: 'all', title: lang === 'ua' ? 'Усі' : lang === 'no' ? 'Alle' : 'All' },
      { id: 'verbs', title: lang === 'ua' ? 'Дієслова' : lang === 'no' ? 'Verb' : 'Verbs' },
      { id: 'nouns', title: lang === 'ua' ? 'Іменники' : lang === 'no' ? 'Substantiv' : 'Nouns' },
      { id: 'adjectives', title: lang === 'ua' ? 'Прикметники' : lang === 'no' ? 'Adjektiv' : 'Adjectives' },
      { id: 'adverbs', title: lang === 'ua' ? 'Прислівники' : lang === 'no' ? 'Adverb' : 'Adverbs' },
      { id: 'expressions', title: lang === 'ua' ? 'Вирази' : lang === 'no' ? 'Uttrykk' : 'Expressions' },
    ],
    [lang],
  );

  const dailyOptions = useMemo(
    () => [
      { id: '20', title: '20' },
      { id: '50', title: '50' },
      { id: '100', title: '100' },
      { id: '200', title: '200' },
    ],
    [],
  );

  function toggleCategory(id: string) {
    const value = id as CategoryFilter;

    if (value === 'all') {
      updateSetting('category_filters', ['all']);
      updateSetting('category_filter', 'all');
      return;
    }

    const current = category_filters.filter((item) => item !== 'all');

    const next = current.includes(value)
      ? current.filter((item) => item !== value)
      : [...current, value];

    const finalNext: CategoryFilter[] = next.length ? next : ['all'];

    updateSetting('category_filters', finalNext);
    updateSetting('category_filter', finalNext[0]);
  }

  function categoryLabel() {
    if (!category_filters || category_filters.includes('all')) {
      return lang === 'ua' ? 'Усі' : lang === 'no' ? 'Alle' : 'All';
    }

    if (category_filters.length === 1) {
      return categoryOptions.find((o) => o.id === category_filters[0])?.title || '';
    }

    return String(category_filters.length);
  }

  const label = (options: { id: string; title: string }[], value: string) =>
    options.find((o) => o.id === value)?.title || value;

  return (
    <>
      <GlassSettingsSection title={title}>
        <GlassSettingsRow
          icon="📚"
          title={studyTitle}
          value={label(studyOptions, study_set)}
          onPress={() => setSheet('studySet')}
        />

        <GlassSettingsRow
          icon="🧩"
          title={categoryTitle}
          value={categoryLabel()}
          onPress={() => setSheet('category')}
        />

        <GlassSettingsRow
          icon="🎯"
          title={dailyTitle}
          value={String(daily_limit)}
          onPress={() => setSheet('dailyLimit')}
        />

        <GlassSettingsRow
          icon="📶"
          title={levelTitle}
          value={label(levelOptions, my_level)}
          onPress={() => setSheet('myLevel')}
        />
        <GlassSettingsRow
          icon="📖"
          title={lang === 'ua' ? 'Службові слова у навчанні' : lang === 'no' ? 'Funksjonsord i læring' : 'Train function words'}
          hint={lang === 'ua' ? 'Сполучники, прийменники, визначники, займенники та числівники' : lang === 'no' ? 'Konjunksjoner, subjunksjoner, preposisjoner, determinativer, pronomen og tallord' : 'Conjunctions, prepositions, determiners, pronouns and numerals'}
          switchValue={train_reference_words}
          onSwitchChange={setTrainReferenceWords}
          isLast
        />
      </GlassSettingsSection>

      <GlassBottomSheet
        visible={sheet === 'studySet'}
        title={studyTitle}
        selected={study_set}
        options={studyOptions}
        onClose={() => setSheet(null)}
        onSelect={(id) => updateSetting('study_set', id as StudySet)}
      />

      <GlassBottomSheet
        visible={sheet === 'category'}
        title={categoryTitle}
        selected={category_filters}
        multi
        options={categoryOptions}
        onClose={() => setSheet(null)}
        onSelect={toggleCategory}
      />

      <GlassBottomSheet
        visible={sheet === 'dailyLimit'}
        title={dailyTitle}
        selected={String(daily_limit)}
        options={dailyOptions}
        onClose={() => setSheet(null)}
        onSelect={(id) => updateSetting('daily_limit', Number(id) as DailyLimit)}
      />

      <GlassBottomSheet
        visible={sheet === 'myLevel'}
        title={levelTitle}
        selected={my_level}
        options={levelOptions}
        onClose={() => setSheet(null)}
        onSelect={(id) => setMyLevel(id as typeof my_level)}
      />
    </>
  );
}
