// supabase/functions/ai-enrichment-worker/stress-marks.ts
// C-1217-03: a model sometimes writes a dictionary stress mark inside a Ukrainian word («покли́кали», budsende 16.12). It is not
// part of the spelling: such a word is not found by a search and not equal to itself. Removed from every answer of a generator
// before anything reads it, so the translation, the sentence and its highlights stay equal. Only after a Cyrillic letter:
// Norwegian «én», «idé» keep their accent.
export const withoutStressMarks = (text: string): string => text.replace(/([\u0400-\u04FF])[\u0300\u0301]/g, '$1');
// the same inside raw JSON, where the mark may be written as an escape
export const parseAnswerJson = (text: string): any => JSON.parse(text, (_key, value) => typeof value === 'string' ? withoutStressMarks(value) : value);
