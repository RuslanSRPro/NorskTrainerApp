// supabase/functions/ai-enrichment-worker/translation-form.ts
// C-1216-22 (D115): one translation is ONE equivalent. A line that lists several («вішалка, причіп», «здійснювати, виконувати»)
// is refused by the code before the paid review, as a line with ";" already was (C-1117-31): the reviewer accepted 138 such
// lines on 88 cards, some of them two meanings. Only what the form itself proves is refused here; every other comma
// («місце, звідки видно», «просте, але геніальне рішення») is left to the reviewer.

const CONNECTOR = new Set(('що щоб чи як який яка яке які якого якому де звідки куди коли перш поки доки якщо хоч хоча але а бо ніби немов мов ні не і й та або тобто зокрема ' +
  'особливо наприклад включно крім без who which that where when while before after but or and not than if as especially including without what so then').split(' '));
const words = (s: string) => s.toLowerCase().split(/\s+/).filter(Boolean);
const ukInfinitive = (w: string) => /[а-яіїєґ'’ʼ]{2,}(?:ти|тися|тись)$/u.test(w);

/** The equivalents a translation lists in one line, or null when its form does not prove a list. */
export function listedEquivalents(text: unknown, lemma: unknown, pos?: string | null): string[] | null {
  const line = String(text ?? '').replace(/\s*\([^)]*\)/g, '').trim();
  // an interjection («Oh, right!») and a Norwegian unit that itself lists or joins («øye for øye, tann for tann», «gård og grunn»)
  if (pos === 'interjection' || /[!?]/.test(line) || /,|(?:^|\s)(?:og|eller|men)(?:\s|$)/iu.test(String(lemma ?? ''))) return null;
  const parts = line.split(',').map((x) => x.trim());
  if (parts.length < 2 || parts.some((x) => !x || CONNECTOR.has(words(x)[0]))) return null;
  const split = parts.map(words);
  const single = split.every((x) => x.length === 1);
  const verbs = split.every((x) => ukInfinitive(x[0])) || split.every((x) => x[0] === 'to' && x.length > 1);
  return single || verbs ? parts : null;
}

/** The refusal in words for the next generation and the problem list; null when no requested line is a list. */
export function listedEquivalentsReason(answer: any, missing: readonly string[], lemma: unknown, pos?: string | null): string | null {
  for (const field of ['translation_ua', 'translation_en'] as const) {
    if (!missing.includes(field) || !Array.isArray(answer?.[field])) continue;
    for (const value of answer[field]) {
      const list = listedEquivalents(value, lemma, pos);
      if (list) return `ONE_EQUIVALENT_REQUIRED: «${String(value).slice(0, 160)}» lists ${list.length} equivalents in one line. Return exactly ONE, ` +
        'the one that renders the selected sense; do not join synonyms or other meanings with a comma.';
    }
  }
  return null;
}

// C-1218-02 (audit C1218_01): the part of speech of a Ukrainian translation, where its form alone proves it wrong. Measured on
// every AI word translation of the database on 17.12.2026: adjective 4 of 200 («несхильно», «погано», «сухе», «слабке світло»),
// verb 2 («виняток», «пилосос»). C-1218-03: the same rule on the 3000 translations of Lexin (independent of the audit) caught right
// ones too: gratis «безкоштовно», gøy «весело», burde «повинен». Proof is now only: ONE word, and for an adjective a card whose source
// declines it. A phrase («на підпитку», «поза законом», «слабке світло») and the rest go to the reviewer with a question.
const ADJECTIVE_WITHOUT_ENDING = new Set('багато небагато мало чимало кілька декілька досить забагато замало інакше обидва обоє троє двоє бордо індиго екстра'.split(' '));
const VERB_WITHOUT_INFINITIVE = new Set('слід треба варто можна потрібно необхідно належить годиться доводиться хочеться здається щастить повинен мусить може має'.split(' '));
/** forms: the source forms of the card (context.example_morphology.forms); an adjective without other forms is not judged by code. */
export function translationPosReason(answer: any, missing: readonly string[], pos?: string | null, lemma?: unknown, forms?: any): string | null {
  const line = oddForm(answer, missing, pos);
  if (!line || line.words > 1) return null;
  // C-1218-05 (motvillig «несхильно» accepted again: a translation reviewed alone has no table of forms): these endings always decline
  if (pos === 'adjective' && !/(?:ig|som|sk|full|løs|bar|iv|ell|al|ent|ant)$/.test(String(lemma ?? '')) && !(Array.isArray(forms) && forms.some((f: any) => /^positive_(?:plural|singular_definite)$/.test(String(f?.form_key)) &&
    String(f?.value ?? '').toLowerCase() !== String(lemma ?? '').toLowerCase()))) return null;
  return `TRANSLATION_QUALITY_FAILED: uk_well_formed — «${line.value.slice(0, 120)}» is not ${pos === 'adjective'
    ? 'an adjective in its dictionary form (masculine nominative singular, -ий / -ій)' : 'a verb (its dictionary form is the infinitive, -ти / -тися)'}; ` +
    `the card is ${pos === 'adjective' ? 'an adjective' : 'a verb'}. Return an equivalent of that part of speech.`;
}
/** A translation whose form does not show the part of speech of the card: a question for the reviewer, never a refusal. */
export const posToCheck = (answer: any, missing: readonly string[], pos?: string | null): { translation: string; card_pos: string } | null => {
  const line = oddForm(answer, missing, pos);
  return line ? { translation: line.value, card_pos: String(pos) } : null;
};
function oddForm(answer: any, missing: readonly string[], pos?: string | null): { value: string; words: number } | null {
  if (!missing.includes('translation_ua') || !Array.isArray(answer?.translation_ua) || !['adjective', 'verb'].includes(String(pos))) return null;
  for (const value of answer.translation_ua) {
    const w = words(String(value ?? '').replace(/\s*\([^)]*\)/g, '').replace(/[«»"„“”,.;:!?]/g, ' ').replace(/\u0301/g, ''));
    if (!w.length || w.some((x) => !/^[а-яіїєґ'’ʼ-]+$/u.test(x))) continue;
    const bad = pos === 'adjective'
      ? !ADJECTIVE_WITHOUT_ENDING.has(w[0]) && !w.some((x) => /(?:ий|ій|їй)$/u.test(x)) && /[оеєая]$/u.test(w[0])
      : !w.some((x) => ukInfinitive(x) || VERB_WITHOUT_INFINITIVE.has(x));
    if (bad) return { value: String(value), words: w.length };
  }
  return null;
}

// C-1218-02: the card translation and the Ukrainian word highlighted in its example. Different words are only a reason to LOOK
// (an inflected form, an aspect pair, a phrase around the same word are the same word); nothing is refused by this comparison.
const stemWords = (s: string) => (s.toLowerCase().replace(/\([^)]*\)/g, ' ').replace(/\u0301/g, '').match(/[а-яіїєґ'’ʼ-]+/gu) ?? [])
  .filter((x) => x.length > 2 && !CONNECTOR.has(x) && !/^(?:хтось|щось|когось|чогось|комусь|чомусь|кимсь|чимось|себе|собі|собою|бути|був|була|було|були)$/u.test(x));
const consonants = (x: string) => x.replace(/[аеєиіїоуюяьй'’ʼ-]/gu, '');   // називати / назвати, посилати / послати
const common = (a: string, b: string) => { let i = 0; while (i < a.length && i < b.length && a[i] === b[i]) i++; return i; };
const sameWord = (a: string, b: string) => {
  if (a === b) return true;
  const i = common(a, b);
  return i >= 4 || i >= Math.min(a.length, b.length) - 1 && i >= 2 || i >= 2 && common(consonants(a), consonants(b)) >= 3;
};
export function exampleWording(answer: any, translation: unknown): { card_translation: string; word_in_example: string[] } | null {
  const card = String(Array.isArray(translation) ? translation[0] ?? '' : translation ?? '').trim();
  const shown = (Array.isArray(answer?.example_highlights_uk) ? answer.example_highlights_uk : []).map(String);
  const a = stemWords(card), b = stemWords(shown.join(' '));
  if (!a.length || !b.length || a.some((x) => b.some((y) => sameWord(x, y)))) return null;
  return { card_translation: card, word_in_example: shown };
}
