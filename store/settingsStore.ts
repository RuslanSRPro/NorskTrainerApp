import AsyncStorage from '@react-native-async-storage/async-storage';
import { create } from 'zustand';

import {
  AppLanguage,
  CategoryFilter,
  DailyLimit,
  getUserSettings,
  saveUserSettings,
  StudySet,
  TrainingFlow,
  TrainingLayout,
  TranslationMode,
  UserSettings,
} from '@/services/settings';

import type { FontSizeName, ThemeName } from '@/services/theme';

import { getCurrentUserId } from '@/store/authStore';

const TRAINING_LAYOUT_KEY = 'norsk_trainer_training_layout';
// D10 05.11.2026: show contextual synonyms in the synonym window (local to this device, default off)
const CONTEXTUAL_SYNONYMS_KEY = 'norsk_trainer_show_contextual_synonyms';
// C-1117-12 (agreed 17.11.2026): show proverbs in the Lexeme 360 family (local to this device, default off)
const PROVERBS_KEY = 'norsk_trainer_show_proverbs';
const REFERENCE_TRAINING_KEY = 'norsk_trainer_train_reference_words';
// C-1119-10 (agreed 20.11.2026): "my level" - what the app offers (Lexeme 360, synonyms) is filtered by it; cards the
// user added are always trained (local to this device, default all = no filter)
const MY_LEVEL_KEY = 'norsk_trainer_my_level';
const MY_LEVEL_VALUES = ['A1', 'A2', 'B1', 'B2', 'C1', 'all'] as const;
export type MyLevelSetting = typeof MY_LEVEL_VALUES[number];
const AUTO_SAVE_DELAY_MS = 450;

let autoSaveTimer: ReturnType<typeof setTimeout> | null = null;

type SettingsState = UserSettings & {
  loading: boolean;
  saving: boolean;

  // D10 05.11.2026: clean synonyms are always shown; contextual ones only when this is on
  show_contextual_synonyms: boolean;
  setShowContextualSynonyms: (value: boolean) => void;

  // C-1117-12: proverbs are hidden in the Lexeme 360 family unless this is on
  show_proverbs: boolean;
  setShowProverbs: (value: boolean) => void;
  train_reference_words: boolean;
  setTrainReferenceWords: (value: boolean) => void;

  // C-1119-10: my level (A1 ... C1, all)
  my_level: MyLevelSetting;
  setMyLevel: (value: MyLevelSetting) => void;

  loadSettings: () => Promise<void>;
  updateSetting: <K extends keyof UserSettings>(key: K, value: UserSettings[K]) => void;
  saveSettings: () => Promise<void>;
};

const DEFAULT_SETTINGS: UserSettings = {
  preferred_user: '',
  display_name: '',

  app_language: 'ua',
  translation_mode: 'ua',

  category_filter: 'all',
  category_filters: ['all'],

  study_set: 'all',
  daily_limit: 50,

  training_modes: ['flashcards'],
  mix_modes: true,
  training_flow: 'reinforcement',
  training_layout: 'standard',

  auto_pronounce: false,
  pronounce_forms: false,
  pronounce_after_answer: false,
  speech_rate: 0.85,

  theme: 'light',
  font_size: 'medium',
};

function normalizeTheme(value: unknown): ThemeName {
  if (value === 'dark' || value === 'reading' || value === 'turquoise' || value === 'light') {
    return value;
  }
  return DEFAULT_SETTINGS.theme;
}

function normalizeFontSize(value: unknown): FontSizeName {
  if (value === 'small' || value === 'medium' || value === 'large') return value;
  return DEFAULT_SETTINGS.font_size;
}

function normalizeCategoryFilters(value: unknown, fallback?: CategoryFilter): CategoryFilter[] {
  if (Array.isArray(value) && value.length > 0) {
    const valid = value.filter((item): item is CategoryFilter =>
      ['all', 'verbs', 'nouns', 'adjectives', 'adverbs', 'expressions'].includes(item),
    );

    return valid.length ? valid : [fallback || 'all'];
  }

  return [fallback || 'all'];
}

function normalizeSettings(
  settings?: Partial<UserSettings> | null,
  userId?: string,
): UserSettings {
  const categoryFilter = settings?.category_filter || DEFAULT_SETTINGS.category_filter;

  return {
    ...DEFAULT_SETTINGS,
    ...(settings ?? {}),

    preferred_user: userId || DEFAULT_SETTINGS.preferred_user,

    display_name:
      typeof settings?.display_name === 'string'
        ? settings.display_name
        : DEFAULT_SETTINGS.display_name,

    category_filter: categoryFilter,
    category_filters: normalizeCategoryFilters(settings?.category_filters, categoryFilter),

    training_modes:
      settings?.training_modes && settings.training_modes.length > 0
        ? settings.training_modes
        : DEFAULT_SETTINGS.training_modes,

    mix_modes:
      typeof settings?.mix_modes === 'boolean'
        ? settings.mix_modes
        : DEFAULT_SETTINGS.mix_modes,

    training_flow:
      settings?.training_flow === 'one_per_word' ? 'one_per_word' : 'reinforcement',

    training_layout:
      settings?.training_layout === 'sentence_first' ? 'sentence_first' : 'standard',

    auto_pronounce:
      typeof settings?.auto_pronounce === 'boolean'
        ? settings.auto_pronounce
        : DEFAULT_SETTINGS.auto_pronounce,

    pronounce_forms:
      typeof settings?.pronounce_forms === 'boolean'
        ? settings.pronounce_forms
        : DEFAULT_SETTINGS.pronounce_forms,

    pronounce_after_answer:
      typeof settings?.pronounce_after_answer === 'boolean'
        ? settings.pronounce_after_answer
        : DEFAULT_SETTINGS.pronounce_after_answer,

    speech_rate:
      typeof settings?.speech_rate === 'number'
        ? settings.speech_rate
        : DEFAULT_SETTINGS.speech_rate,

    theme: normalizeTheme(settings?.theme),
    font_size: normalizeFontSize(settings?.font_size),
  };
}

export const useSettingsStore = create<SettingsState>((set, get) => ({
  ...DEFAULT_SETTINGS,
  loading: false,
  saving: false,
  show_contextual_synonyms: false,
  show_proverbs: false,
  train_reference_words: false,
  my_level: 'all',

  setMyLevel(value) {
    set({ my_level: value });
    void AsyncStorage.setItem(MY_LEVEL_KEY, value).catch(() => {});
  },

  setShowContextualSynonyms(value) {
    set({ show_contextual_synonyms: value });
    void AsyncStorage.setItem(CONTEXTUAL_SYNONYMS_KEY, value ? '1' : '0').catch(() => {});
  },

  setShowProverbs(value) {
    set({ show_proverbs: value });
    void AsyncStorage.setItem(PROVERBS_KEY, value ? '1' : '0').catch(() => {});
  },

  setTrainReferenceWords(value) {
    set({ train_reference_words: value });
    void AsyncStorage.setItem(REFERENCE_TRAINING_KEY, value ? '1' : '0').catch(() => {});
  },

  async loadSettings() {
    try {
      set({ loading: true });

      const userId = getCurrentUserId();

      if (!userId || userId === 'anonymous') {
        set({ ...DEFAULT_SETTINGS, loading: false });
        return;
      }

      let settings: Partial<UserSettings> | null = null;

      try {
        settings = await getUserSettings(userId);
      } catch {
        settings = null;
      }

      const normalizedSettings = normalizeSettings(settings, userId);
      const storedLayout = await AsyncStorage.getItem(TRAINING_LAYOUT_KEY);
      const storedContextual = await AsyncStorage.getItem(CONTEXTUAL_SYNONYMS_KEY).catch(() => null);
      const storedProverbs = await AsyncStorage.getItem(PROVERBS_KEY).catch(() => null);
      const storedReferenceTraining = await AsyncStorage.getItem(REFERENCE_TRAINING_KEY).catch(() => null);
      const storedLevel = await AsyncStorage.getItem(MY_LEVEL_KEY).catch(() => null);

      const trainingLayout: TrainingLayout =
        storedLayout === 'sentence_first'
          ? 'sentence_first'
          : normalizedSettings.training_layout;

      set({
        ...normalizedSettings,
        preferred_user: userId,
        training_layout: trainingLayout,
        show_contextual_synonyms: storedContextual === '1',
        show_proverbs: storedProverbs === '1',
        train_reference_words: storedReferenceTraining === '1',
        my_level: (MY_LEVEL_VALUES as readonly string[]).includes(storedLevel ?? '') ? storedLevel as MyLevelSetting : 'all',
        loading: false,
      });

      await AsyncStorage.setItem(TRAINING_LAYOUT_KEY, trainingLayout);
    } catch (error) {
      console.log('Settings store load error:', error);
      set({ ...DEFAULT_SETTINGS, loading: false });
    }
  },

  updateSetting(key, value) {
    set({ [key]: value } as Pick<SettingsState, typeof key>);

    if (autoSaveTimer) {
      clearTimeout(autoSaveTimer);
    }

    autoSaveTimer = setTimeout(() => {
      void get().saveSettings();
    }, AUTO_SAVE_DELAY_MS);
  },

  async saveSettings() {
    try {
      const state = get();

      if (!state.preferred_user) return;

      set({ saving: true });

      await saveUserSettings({
        preferred_user: state.preferred_user,
        display_name: state.display_name,

        app_language: state.app_language as AppLanguage,
        translation_mode: state.translation_mode as TranslationMode,

        category_filter: state.category_filter as CategoryFilter,
        category_filters: state.category_filters,

        study_set: state.study_set as StudySet,
        daily_limit: state.daily_limit as DailyLimit,

        training_modes: state.training_modes,
        mix_modes: state.mix_modes,
        training_flow: state.training_flow as TrainingFlow,
        training_layout: state.training_layout as TrainingLayout,

        auto_pronounce: state.auto_pronounce,
        pronounce_forms: state.pronounce_forms,
        pronounce_after_answer: state.pronounce_after_answer,
        speech_rate: state.speech_rate,

        theme: state.theme as ThemeName,
        font_size: state.font_size as FontSizeName,
      });

      await AsyncStorage.setItem(TRAINING_LAYOUT_KEY, state.training_layout);

      set({ saving: false });
    } catch (error) {
      console.log('Settings store save error:', error);
      set({ saving: false });
      throw error;
    }
  },
}));
