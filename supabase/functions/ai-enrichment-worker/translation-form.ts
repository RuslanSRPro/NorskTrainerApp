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
