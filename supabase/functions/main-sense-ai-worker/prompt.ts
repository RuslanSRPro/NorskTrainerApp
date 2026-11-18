// C-1117-21: prompt and answer check of main-sense-ai-worker (kept apart so it can be tested without Deno)

export type Entry = { id: string; definition: string | null; uk: string[]; en: string[] };
export type Item = { id: string; lemma: string; pos: string; entries: Entry[] };
export type Answer = { ref: number; entry: string; confidence: string };
export type Result = { id: string; entry_id: string; confidence: string } | { id: string; error: string };

const CONFIDENCE = ['high', 'medium', 'low'] as const;

export function buildPrompt(items: Item[]): string {
  const lines = items.map((it, i) => {
    const entries = it.entries.map((e) => {
      const parts = [`[${e.id}]`];
      if (e.definition) parts.push(`definition: ${e.definition}`);
      if (e.uk?.length) parts.push(`Ukrainian: ${e.uk.join(', ')}`);
      if (e.en?.length) parts.push(`English: ${e.en.join(', ')}`);
      return `   ${parts.join(' | ')}`;
    });
    return `${i + 1}. "${it.lemma}" (${it.pos})\n${entries.join('\n')}`;
  });
  return `You help a vocabulary app for learners of Norwegian Bokmål. Each numbered word below is listed with the senses
(entries) of a learner's dictionary, each with an id in square brackets, its Norwegian definition and translations.
For each word choose the ONE entry whose sense is the MOST COMMON in everyday modern Norwegian: the meaning a learner
meets first and most often. Judge by how often the word is used in that sense, not by the order of the list. A
technical, narrow or specialised sense (printing, music, crafts, sports) is rarely the most common one.
Answer with the entry id exactly as written in the brackets. Confidence: high / medium / low (low when two senses
are about equally common or you are unsure).
Answer as JSON {"items":[{"ref":<number>,"entry":"<id>","confidence":"..."}]} with one entry per number, nothing else.

${lines.join('\n')}`;
}

// every item gets a result: an entry id that is one of ITS OWN entries, or an error (the record function retries)
export function parseAnswers(items: Item[], answers: Answer[]): Result[] {
  const byRef = new Map<number, Answer>();
  for (const a of Array.isArray(answers) ? answers : []) {
    const ref = Number(a?.ref);
    if (Number.isInteger(ref) && !byRef.has(ref)) byRef.set(ref, a);
  }
  return items.map((it, i) => {
    const a = byRef.get(i + 1);
    if (!a) return { id: it.id, error: 'no_answer' };
    const entry = String(a.entry ?? '').replace(/^\[|\]$/g, '').trim();
    if (!it.entries.some((e) => String(e.id) === entry)) return { id: it.id, error: `entry_not_in_list:${entry.slice(0, 40)}` };
    const confidence = (CONFIDENCE as readonly string[]).includes(String(a.confidence)) ? String(a.confidence) : 'low';
    return { id: it.id, entry_id: entry, confidence };
  });
}

export function geminiSchema() {
  return {
    type: 'OBJECT',
    properties: {
      items: {
        type: 'ARRAY',
        items: {
          type: 'OBJECT',
          properties: {
            ref: { type: 'INTEGER' },
            entry: { type: 'STRING' },
            confidence: { type: 'STRING', enum: [...CONFIDENCE] },
          },
          required: ['ref', 'entry', 'confidence'],
        },
      },
    },
    required: ['items'],
  };
}

export function openaiSchema() {
  return {
    type: 'object',
    properties: {
      items: {
        type: 'array',
        items: {
          type: 'object',
          properties: {
            ref: { type: 'integer' },
            entry: { type: 'string' },
            confidence: { type: 'string', enum: [...CONFIDENCE] },
          },
          required: ['ref', 'entry', 'confidence'],
          additionalProperties: false,
        },
      },
    },
    required: ['items'],
    additionalProperties: false,
  };
}
