// One coordinate system: zero-based indices from analyze-text, inclusive end.
// Only the final display string keeps punctuation. Never key identity by spelling.
type Tokenize = (value: string) => string[];
type Card = { id: string };
export type ReadingOccurrence = {
  surface: string;
  start: number;
  end: number;
  components?: unknown;
  expression: boolean;
  strategy?: string;
  card: Card | null;
};

export function readingOccurrence(item: any, card: Card | null): ReadingOccurrence {
  return {
    surface: item.surface_form ?? item.raw_input ?? '',
    start: item.token_start, end: item.token_end,
    components: item.usage_context?.component_positions,
    expression: item.match_type === 'expression',
    strategy: item.match_strategy, card,
  };
}

function displayTokens(text: string, tokenize: Tokenize) {
  const result: { raw: string; key: string }[] = [];
  for (const raw of text.split(/\s+/)) {
    const tokens = tokenize(raw);
    let cursor = 0;
    for (let i = 0; i < tokens.length; i++) {
      const token = tokens[i];
      const end = i + 1 === tokens.length ? raw.length :
        raw.indexOf(tokens[i+1], raw.indexOf(token, cursor) + token.length);
      result.push({raw: raw.slice(cursor, end), key: token.toLowerCase()});
      cursor = end;
    }
  }
  return result;
}

export function readingOccurrences(text: string, items: ReadingOccurrence[], tokenize: Tokenize) {
  const tokens = displayTokens(text, tokenize);
  const cards: (Card | null)[] = tokens.map(() => null);
  const occupied = new Set<number>();
  const phrases: { positions: number[]; card: Card; generated: boolean }[] = [];
  for (const item of items) {
    const {start, end, card, components, strategy} = item;
    if (!card?.id || strategy === 'lexeme360_network_candidate' || strategy === 'surface_as_lemma_probe') continue;
    if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) ||
        start < 0 || end < start || end >= tokens.length) continue;
    const surface = tokenize(item.surface);
    if (surface.length !== end-start+1 ||
        surface.some((word, i) => word.toLowerCase() !== tokens[start+i].key)) continue;
    if (!item.expression) {
      // The server's first ranked reading wins, independent of study state.
      if (start === end && !cards[start]) cards[start] = card;
      continue;
    }
    if (start === end) continue;
    // Missing components means a continuous expression. Invalid explicit
    // coordinates must never silently broaden the span to include the object.
    const positions = components === undefined ? surface.map((_, i) => start+i) : components;
    if (!Array.isArray(positions) || positions.length < 2 || positions[0] !== start ||
        positions[positions.length-1] !== end ||
        !positions.every((v,i) => Number.isSafeInteger(v) && (!i || v > positions[i-1]))) continue;
    phrases.push({positions, card, generated: !!strategy?.startsWith('candidate_generator')});
  }
  // Direct parser matches precede optional generated candidates. Overlaps
  // are handled as a unit: never bind only half of a second expression.
  phrases.sort((a,b) => Number(a.generated)-Number(b.generated) || b.positions.length-a.positions.length);
  for (const {positions,card} of phrases) {
    if (positions.some(p => occupied.has(p))) continue;
    for (const p of positions) { occupied.add(p); cards[p] = card; }
  }
  return tokens.map(({raw},i) => ({raw,card:cards[i]}));
}
