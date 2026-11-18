// C-1117-34 (agreed 18.11.2026): which translation belongs to which expression inside a Lexin entry.
// Lexin gives the expressions of an entry as E-idi / N-idi nodes and their translations as separate nodes:
//   - B-idi (English) comes right after its expression: its sub_id lies between that expression and the next one
//     (ta: «ta del i» 366 -> «participate» 368; vare: «ta vare på» 89 -> «take care of» 92);
//   - Ukr-idi (Ukrainian) carries index = the place of its expression among the entry's expressions in sub_id order
//     (vare: index 0 -> «піклуватися про», 1 -> «зберігати», 2 -> «бути обережним»).
// Before, the expression was paired by its "index" field, which expressions do not have (null): null === null took the
// FIRST B-idi of the entry - «lyse opp» got «be conspicuous by one's absence» of «lyse med sitt fravær».
// The node order in Lexin's answer changes per request, so everything is ordered by sub_id here.

export type LexinIdiomNode = { type: string; text?: string | null; sub_id?: number | string | null; index?: number | string | null };

const num = (v: unknown): number | null => {
  const n = typeof v === 'number' ? v : typeof v === 'string' && v.trim() !== '' ? Number(v) : NaN;
  return Number.isFinite(n) ? n : null;
};

export function pairLexinIdioms<T extends LexinIdiomNode>(bucket: T[]):
  Array<{ idiom: T; position: number; uk: T | null; en: T | null }> {
  const idioms = bucket.filter((n) => (n.type === 'E-idi' || n.type === 'N-idi') && num(n.sub_id) !== null)
    .sort((a, b) => num(a.sub_id)! - num(b.sub_id)!);
  const uks = bucket.filter((n) => n.type === 'Ukr-idi');
  const ens = bucket.filter((n) => n.type === 'B-idi' && num(n.sub_id) !== null)
    .sort((a, b) => num(a.sub_id)! - num(b.sub_id)!);
  return idioms.map((idiom, position) => {
    const from = num(idiom.sub_id)!;
    const to = position + 1 < idioms.length ? num(idioms[position + 1].sub_id)! : Number.POSITIVE_INFINITY;
    return {
      idiom, position,
      uk: uks.find((u) => num(u.index) === position) ?? null,
      en: ens.find((b) => num(b.sub_id)! > from && num(b.sub_id)! < to) ?? null,
    };
  });
}
