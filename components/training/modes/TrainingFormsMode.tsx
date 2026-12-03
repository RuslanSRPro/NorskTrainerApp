import { Text, TextInput } from 'react-native';

import { isIrregularMorphology } from '@/services/formPresentation';

import { TrainingWordTitle } from '../TrainingWordTitle';
import { TrainingFormsList } from '../TrainingFormsList';
import { TrainingGlassButton } from '../TrainingGlassButton';

type Props = {
  current: any;
  prompt?: string;
  formLabel?: string;
  isDark: boolean;
  s: any;
  fonts: any;
  textColor: string;
  mutedColor: string;
  answerVisible: boolean;
  typedAnswer: string;
  savingReview: boolean;
  reviewSaved: boolean;
  ui: (key: any) => string;
  getAllForms: (w: any) => { label: string; value: string }[];
  speakCurrentTask: () => void;
  setTypedAnswer: (value: string) => void;
  checkTyped: () => void;
};

export function TrainingFormsMode({
  current,
  prompt,
  formLabel,
  isDark,
  s,
  fonts,
  textColor,
  mutedColor,
  answerVisible,
  typedAnswer,
  savingReview,
  reviewSaved,
  ui,
  getAllForms,
  speakCurrentTask,
  setTypedAnswer,
  checkTyped,
}: Props) {
  return (
    <>
      <Text style={s.formLabel2}>{formLabel}</Text>

      <TrainingWordTitle
        value={prompt ?? ''}
        style={s.word}
        mainColor={isIrregularMorphology(current) ? (isDark ? '#FF7373' : '#C62828') : textColor}
        onPress={speakCurrentTask}
      />

      <TextInput
        style={s.input}
        value={typedAnswer}
        onChangeText={setTypedAnswer}
        placeholder={ui('type_form')}
        placeholderTextColor={mutedColor}
        autoCapitalize="none"
        autoCorrect={false}
        editable={!reviewSaved && !savingReview}
      />

      <TrainingGlassButton
        label={ui('check')}
        onPress={checkTyped}
        disabled={savingReview || reviewSaved}
        isDark={isDark}
        primary
      />

      {answerVisible ? (
        <TrainingFormsList
          forms={getAllForms(current)}
          word={current}
          title={ui('all_forms')}
          alternativeLabel={ui('alternative_forms')}
          isDark={isDark}
          textColor={isIrregularMorphology(current) && !(current?.isCompound || current?.is_compound) ? (isDark ? '#FF6B6B' : '#D92D20') : textColor}
          mutedColor={mutedColor}
          fonts={fonts}
        />
      ) : null}
    </>
  );
}
