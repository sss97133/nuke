/** What a person asked the marble for, as the filter feed_next reads. Plain words only: no model runs for a signed-out visitor. */
export type Filter = { make?: string; family?: string; q?: string[]; max?: number; min?: number; from?: number; to?: number; state?: string };
export type Under = { make: string; family: string; ask: number; model_year: number; state: string | null } | null;

const STATES: Record<string, string> = { arizona: 'AZ', california: 'CA', nevada: 'NV', utah: 'UT', 'new mexico': 'NM', texas: 'TX', colorado: 'CO', oregon: 'OR', washington: 'WA', idaho: 'ID', montana: 'MT', wyoming: 'WY', florida: 'FL', georgia: 'GA', ohio: 'OH', michigan: 'MI', 'new york': 'NY', pennsylvania: 'PA', tennessee: 'TN', 'north carolina': 'NC', oklahoma: 'OK', kansas: 'KS', missouri: 'MO', illinois: 'IL', indiana: 'IN', wisconsin: 'WI', minnesota: 'MN', iowa: 'IA', nebraska: 'NE' };
const SKIP = new Set('a an the me my i im want show find get give see some any more only just please with in from for of and or to that is are it its on near around good nice cool something stuff cars car truck trucks vehicles ones one like this these those than under over below above less max min about dollars bucks year years old older can you no not dont stop'.split(' '));

export function readAsk(said: string, under: Under): Filter {
  let t = ` ${said.toLowerCase().replace(/[$,]/g, '').replace(/[^a-z0-9.\- ]/g, ' ')} `; const f: Filter = {};
  if (/ (reset|anything|everything|surprise me|start over) /.test(t)) return {};
  const take = (re: RegExp) => { const m = t.match(re); if (m) t = t.replace(m[0], ' '); return m; };
  const cash = (n: string, k?: string) => Math.round(parseFloat(n) * (k ? 1000 : 1));
  let m = take(/ (?:under|below|less than|max) (\d+(?:\.\d+)?) ?(k)? /); if (m) f.max = cash(m[1], m[2]);
  m = take(/ (?:over|above|more than|min) (\d+(?:\.\d+)?) ?(k)? /); if (m) f.min = cash(m[1], m[2]);
  m = take(/ ((?:19|20)\d\d) ?(?:-|to) ?((?:19|20)\d\d) /); if (m) { f.from = +m[1]; f.to = +m[2]; }
  m = f.from ? null : take(/ (?:19)?([2-9]0)s /); if (m) { f.from = 1900 + +m[1]; f.to = f.from + 9; }
  m = f.from ? null : take(/ ((?:19|20)\d\d) /); if (m) f.from = f.to = +m[1];
  for (const s in STATES) if (t.includes(` ${s} `)) { f.state = STATES[s]; t = t.replace(` ${s} `, ' '); break; }
  if (under && take(/ (?:more like this|like this|more of these|same) /)) { f.make = under.make; f.family = under.family; }
  if (under && take(/ cheaper /) && !f.max) f.max = Math.round(under.ask * .7);
  if (under && take(/ older /) && !f.to) f.to = under.model_year - 1;
  const q: string[] = []; if (take(/ (?:no rust|rust free|rust-free) /)) q.push('no rust');
  for (const w of t.split(' ')) if (w.length > 1 && !SKIP.has(w)) q.push(w.length > 4 && w.endsWith('s') && !w.endsWith('ss') ? w.slice(0, -1) : w);
  if (q.length) f.q = q.slice(0, 5);
  return f;
}

/** "show me the broncos" needs no agent: the words are the filter. A question, or anything that asks for a judgement, does. */
export function plainAsk(said: string): Filter | null {
  const t = said.trim().toLowerCase();
  if (!/^(show|find|get|give|only|just|more|i want|no rust)\b/.test(t) || t.split(/\s+/).length > 12) return null;
  if (/\?|\b(how|why|what|when|which|who|average|median|compare|best|worst|cheapest|sold|sell|worth|my|mine|than last|trend)\b/.test(t)) return null;
  const f = readAsk(said, null); return f.q?.length || f.from ? f : null;
}
