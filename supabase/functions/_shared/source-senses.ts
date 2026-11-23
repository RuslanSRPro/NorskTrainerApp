// D10 16.11.2026 (C-1116-19, step 4 of the translation basis, agreed): Lexin and Wiktionary answers as separate
// sense records (contract analysis-matrix/translation-basis.md). Every record carries its source, part of speech,
// parent id and own definition; a record without its own definition is not given to the AI.
//   Lexin word entry   - one entry = one sense (Lexin splits polysemy into entries pol-1/pol-2): sense_id = entry id.
//   Lexin idiom (E-idi) - no id of its own: sense_id null; address = parent entry id + idiom text + its gloss
//                         (two idioms can sit in one parent entry); the position inside the entry is diagnostics only.
//   Wiktionary          - numbered senses of the Norwegian section; ids of the page change on every edit:
//                         sense_id null, sense_no = number under the part-of-speech heading.
// Pure functions, no imports except the shared part-of-speech table and the Lexin lemma comparison.
import { basePosAnyToken } from './part-of-speech.ts';
import { isLexinLemmaType, lexinLemmaKey } from './lexin-lemma.ts';

export type SourceSense = {
  source: 'Lexin' | 'Wiktionary';
  kind: 'entry' | 'idiom';
  entry_id: string;               // Lexin entry id / Wiktionary "<page>#<heading>"
  sense_id: string | null;
  sense_null_reason?: string;
  sense_no: string | null;        // Lexin pol-/hom- mark, Wiktionary number
  pos: string | null;             // base part of speech (shared table)
  pos_label: string | null;       // the source's own label
  lemma: string;                  // Lexin spelling as written (with "~"), idiom text for an idiom
  definition: string;
  definition_uk?: string | null;
  translation_uk?: string | null;
  examples: string[];
  address?: { parent_entry_id: string; idiom_text: string; gloss: string; position: number | null };
};

const clean = (t: unknown) => String(t ?? '').replace(/ /g, ' ').replace(/\^([^^]+)\^/g, '«$1»').replace(/\^/g, '')
  .replace(/\s+([,.;:!?)])/g, '$1').replace(/\s+/g, ' ').trim();

function flatten(x: unknown, out: any[]): any[] {
  if (Array.isArray(x)) for (const y of x) flatten(y, out);
  else if (x && typeof x === 'object' && typeof (x as any).type === 'string') out.push(x);
  return out;
}

// "ta vare på (ta hånd om, passe)" -> text + gloss; no parentheses -> no gloss
export function splitIdiom(text: string): { text: string; gloss: string } {
  const t = clean(text);
  const m = t.match(/^(.*?)\s*\(([^()]*)\)\s*$/);
  return m ? { text: m[1].trim(), gloss: m[2].trim() } : { text: t, gloss: '' };
}

// C-1117-18: Lexin returns its nodes in a different order on every request; the entries are put in Lexin's own order
// (resArray = the order of the site: pol-1, pol-2 ...), so the senses and the cut of the list are stable
function lexinOrder(data: any): Map<string, number> {
  const order = new Map<string, number>();
  for (const [key, value] of Object.entries(data?.resArray ?? {})) {
    const id = String((value as any)?.id ?? '');
    const idx = Number(key);
    if (id && Number.isFinite(idx) && (!order.has(id) || idx < order.get(id)!)) order.set(id, idx);
  }
  return order;
}

export function parseLexinSenses(data: any, query: string): SourceSense[] {
  const nodes = flatten(data?.result ?? data, []);
  const byId = new Map<string, any[]>();
  for (const n of nodes) {
    const id = String(n.id ?? '');
    if (!id) continue;
    const list = byId.get(id) ?? [];
    list.push(n);
    byId.set(id, list);
  }
  const key = lexinLemmaKey(query);
  const texts = (list: any[], ...types: string[]) => list.filter((n) => types.includes(n.type)).map((n) => clean(n.text)).filter(Boolean);
  const out: SourceSense[] = [];
  for (const [id, list] of byId) {
    const lemmaNode = list.find((n) => isLexinLemmaType(n.type));
    const katLabel = texts(list, 'E-kat', 'N-kat')[0] ?? null;
    const pos = katLabel ? basePosAnyToken(katLabel) : null;
    if (lemmaNode && lexinLemmaKey(lemmaNode.text) === key) {
      const definition = texts(list, 'E-def', 'N-def').join('; ');
      const definitionUk = texts(list, 'Ukr-def').join('; ') || null;
      if (definition || definitionUk) {
        out.push({ source: 'Lexin', kind: 'entry', entry_id: id, sense_id: id,
          sense_no: texts(list, 'N-kom')[0] ?? null, pos, pos_label: katLabel, lemma: clean(lemmaNode.text),
          definition: definition || '', definition_uk: definitionUk, translation_uk: texts(list, 'Ukr-lem')[0] ?? null,
          examples: texts(list, 'E-eks', 'N-eks').slice(0, 3) });
      }
    }
    for (const idi of list.filter((n) => n.type === 'E-idi' || n.type === 'N-idi')) {
      const { text, gloss } = splitIdiom(idi.text);
      if (!gloss || lexinLemmaKey(text) !== key) continue;
      out.push({ source: 'Lexin', kind: 'idiom', entry_id: id, sense_id: null, sense_null_reason: 'lexin_idiom_has_no_id',
        sense_no: null, pos: 'expression', pos_label: 'idiom', lemma: text, definition: gloss, examples: [],
        address: { parent_entry_id: id, idiom_text: text, gloss,
          position: Number.isFinite(Number(idi.sub_id)) ? Number(idi.sub_id) : null } });
    }
  }
  // C-1117-18: Lexin's order (stable sort: entries outside resArray keep their place after the ordered ones)
  const order = lexinOrder(data);
  if (!order.size) return out;
  return out.map((s, i) => ({ s, i, o: order.get(s.entry_id) ?? Number.MAX_SAFE_INTEGER }))
    .sort((a, b) => a.o - b.o || a.i - b.i).map((x) => x.s);
}

const htmlText = (h: string) => clean(h.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/g, ' ').replace(/&amp;/g, '&')
  .replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>'));

// no.wiktionary: <h2 id="Norsk"> ... <h3 id="Verb"> ... <ol><li>definition <dl><dd><i>example</i></dd></dl></li></ol>
export function parseWiktionarySenses(html: string, page: string, isNoDomain = true): SourceSense[] {
  const headings = [...html.matchAll(/<h2\b[^>]*>([\s\S]*?)<\/h2>/gi)];
  const languages = isNoDomain ? ['norsk', 'bokmål', 'norsk bokmål'] : ['norwegian bokmål'];
  const language = headings.findIndex(h => languages.includes(htmlText(h[1]).replace(/\[.*?\]/g, '').trim().toLowerCase()));
  if (language < 0) return [];
  const start = headings[language].index! + headings[language][0].length;
  const section = html.slice(start, headings[language + 1]?.index ?? html.length);
  const out: SourceSense[] = [];
  const heads = [...section.matchAll(/<h3[^>]*id="([^"]+)"[^>]*>([\s\S]*?)<\/h3>/g)];
  heads.forEach((h, k) => {
    const label = htmlText(h[2]).replace(/\[.*?\]/g, '').trim();
    const pos = basePosAnyToken(label);
    if (!pos) return;                              // Uttale, Etymologi... are not parts of speech
    const body = section.slice(h.index! + h[0].length, k + 1 < heads.length ? heads[k + 1].index : section.length);
    const sub = body.search(/<h4/);
    const own = sub >= 0 ? body.slice(0, sub) : body;
    const ol = own.match(/<ol[^>]*>([\s\S]*?)<\/ol>/);
    if (!ol) return;
    const items = ol[1].split(/<li[^>]*>/).slice(1);
    items.forEach((li, i) => {
      const examples = [...li.matchAll(/<dd[^>]*>([\s\S]*?)<\/dd>/g)].map((m) => htmlText(m[1])).filter(Boolean).slice(0, 3);
      const definition = htmlText(li.replace(/<dl[\s\S]*?<\/dl>/g, '').replace(/<\/li>[\s\S]*$/, ''));
      // a bare label "(fysikk, utellelig)" heads a nested list; "bøyningsform av X" is an inflected form, not a sense
      if (!definition || /^\([^()]*\)$/.test(definition) || /^bøyningsform av\b/i.test(definition)) return;
      out.push({ source: 'Wiktionary', kind: 'entry', entry_id: `${page}#${label}`, sense_id: null,
        sense_null_reason: 'wiktionary_ids_change_on_edit', sense_no: String(i + 1), pos, pos_label: label,
        lemma: page, definition, examples });
    });
  });
  return out;
}
