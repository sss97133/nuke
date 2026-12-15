/**
 * What each AI agent used and made for the signed-in person. Own account only:
 *   my_agent_usage(p_days, p_tz)                   one entry per agent, in the server's order
 *   my_agent_outputs(p_agent, p_before, p_limit)   the reads it finished, newest first, and its cars
 *   disconnect_assistant(p_connection_id)          ends one sign-in, after the person confirms
 *
 * Two counts that look alike: `usage.reads` is reads in the chosen window (one photo can be read twice);
 * `outputs.photos_read` is distinct photos, all time. `usage` null means no usage row in the window: the words say
 * so, and no 0 is printed. The words are the iOS app's (MyAgents.swift, AgentWords): the two renderers say one thing.
 */
import { plural } from '../../kit';

export interface AgentDay { day: string; reads: number | null; reads_asked: number | null; calls: number | null; plan_limit: boolean | null }
export interface AgentPayer { paid_by: string | null; reads: number | null; calls: number | null; list_cost_usd: number | null }
/** `failed` is photos or calls that did not finish, leaving out those its plan's limit stopped. */
export interface AgentAction { action: string | null; reads: number | null; calls: number | null; failed: number | null }
export interface AgentUsage {
  reads: number | null;
  reads_asked: number | null;
  calls: number | null;
  /** Photos tried, those its plan's limit stopped left out; `priced` of them carried a list price. */
  attempts: number | null;
  priced: number | null;
  input_tokens: number | null;
  output_tokens: number | null;
  list_cost_usd: number | null;
  plan_limit_days: number | null;
  plan_limit_last_at: string | null;
  by_day: AgentDay[] | null;
  by_payer: AgentPayer[] | null;
  by_action: AgentAction[] | null;
}
export interface AgentConnection { id: string; client: string | null; returns_to: string | null; connected_at: string | null; last_seen_at: string | null }
export interface MyAgent {
  agent: string;
  name: string;
  connected: boolean | null;
  usage: AgentUsage | null;
  outputs: { photos_read: number | null; facts: number | null; cars: number | null; newest_at: string | null } | null;
  connect: { url: string | null; prefilled: boolean | null; steps: string[] | null } | null;
  connections: AgentConnection[] | null;
  last_active_at: string | null;
  plan_usage_url: string | null;
}
/** `from` and `to` are the window's first and last day in the zone the page asked for. */
export interface MyAgents { from: string; to: string; days: number; as_of: string | null; server_url: string | null; agents: MyAgent[] }

export interface AgentReading {
  id: number;
  at: string | null;
  model: string | null;
  image_id: string;
  vehicle_id: string | null;
  vehicle: string | null;
  said: string | null;
  answers: Record<string, string> | null;
}
export interface AgentCar { vehicle_id: string; vehicle: string | null; facts: number | null; newest_at: string | null }
/** `cars` comes on the first page only. */
export interface AgentOutputs { photos: AgentReading[]; cars?: AgentCar[] | null; next_before: number | null }
/** The same answer once one sign-in has ended, so the page never waits for another read to say so. */
export const withoutConnection = (read: MyAgents, id: string): MyAgents => ({ ...read, agents: read.agents.map(a => {
  const left = (a.connections ?? []).filter(c => c.id !== id);
  return left.length === (a.connections ?? []).length ? a : { ...a, connections: left, connected: left.length > 0 };
}) });

/** One photo and every read the agent finished on it, newest first: two reads of a photo are one tile. */
export interface AgentPhoto { id: string; readings: AgentReading[] }

export function foldPhotos(readings: AgentReading[], into: AgentPhoto[] = []): AgentPhoto[] {
  const photos = new Map(into.map(photo => [photo.id, photo]));
  for (const reading of readings) {
    const known = photos.get(reading.image_id);
    if (!known) photos.set(reading.image_id, { id: reading.image_id, readings: [reading] });
    else if (!known.readings.some(r => r.id === reading.id)) photos.set(known.id, { ...known, readings: [...known.readings, reading] });
  }
  return [...photos.values()];
}

const some = (n: number | null | undefined): number | null => (typeof n === 'number' && n > 0 ? n : null);
const joined = (parts: (string | 0 | false | null | undefined)[]): string | null => parts.filter(Boolean).join(' · ') || null;
const count = (n: number) => n.toLocaleString('en-US');

/** A platform's own page, opened only when it is a web address. */
export const webUrl = (url: string | null | undefined): string | null => (url && /^https:\/\//.test(url) ? url : null);

export const isConnected = (a: MyAgent) => a.connected === true;
/** An agent there is no way to connect (the person's own code) is in the answer only because it was used. */
export const hasWorked = (a: MyAgent) => a.connect == null || a.usage != null || [a.outputs?.photos_read, a.outputs?.facts, a.outputs?.cars].some(n => some(n) !== null);
/** Connected, or has something to show for itself. An ended sign-in that did nothing is neither. */
export const agentRows = (read: MyAgents) => read.agents.filter(a => isConnected(a) || hasWorked(a));
/** Not connected, with nothing to show: offered in one row. */
export const connectable = (read: MyAgents) => read.agents.filter(a => !isConnected(a) && !hasWorked(a) && a.connect != null);

// ── The window in day squares ──

const DAY_MS = 86_400_000;
const epochDay = (day: string) => Math.round(Date.parse(`${day}T00:00:00Z`) / DAY_MS);
const isoDay = (at: number) => new Date(at * DAY_MS).toISOString().slice(0, 10);
/** Squares across: a shorter window leaves the rest blank, so a square keeps one size. */
export const SQUARE_COLUMNS = 30;

export interface AgentSquare { day: string; column: number; row: number; level: number; limit: boolean; title: string }

/** Steps at the quartiles of every agent's active days, so their strips compare (the garage card's rule). */
export function readSteps(agents: MyAgent[]): number[] {
  const active = agents.flatMap(a => a.usage?.by_day ?? []).map(d => d.reads ?? 0).filter(n => n > 0).sort((a, b) => a - b);
  return [0.25, 0.5, 0.75].map(q => (active.length ? active[Math.min(active.length - 1, Math.floor(q * active.length))] : 1));
}

/** The reader's days, oldest first: one row up to a month, else Monday-first week columns as on the garage card. */
export function squares(usage: AgentUsage, read: Pick<MyAgents, 'from' | 'to'>, steps: number[]): { rows: number; cells: AgentSquare[] } {
  const from = epochDay(read.from), to = epochDay(read.to);
  if (!Number.isFinite(from) || !Number.isFinite(to) || to < from || to - from > 366) return { rows: 1, cells: [] };
  const rows = to - from + 1 > SQUARE_COLUMNS ? 7 : 1;
  const first = rows === 1 ? 0 : (from + 3) % 7; // 1970-01-01 was a Thursday
  const byDay = new Map((usage.by_day ?? []).map(d => [d.day, d]));
  const cells: AgentSquare[] = [];
  for (let at = from; at <= to; at++) {
    const day = isoDay(at), index = at - from + first, reads = some(byDay.get(day)?.reads);
    cells.push({
      day, column: Math.floor(index / rows), row: index % rows,
      level: reads === null ? 0 : 1 + steps.filter(step => reads > step).length,
      limit: byDay.get(day)?.plan_limit === true, title: dayWords(day, usage),
    });
  }
  return { rows, cells };
}

/** The same squares, said: "210 of 230 photo reads finished on 18 days of the last 30. Plan limit hit on 3 days". */
export function squaresLabel(usage: AgentUsage, cells: AgentSquare[]): string {
  const hit = some(usage.plan_limit_days);
  return `${readWords(usage.reads, usage.reads_asked)} on ${plural(cells.filter(c => c.level > 0).length, 'day')} of the last ${cells.length}${hit ? `. Plan limit hit on ${plural(hit, 'day')}` : ''}`;
}

// ── Words ──

/** "5 photos read · 3 facts on 1 car", all time. Null when nothing is counted yet: no zero is printed. */
export function did(a: MyAgent): string | null {
  const photos = some(a.outputs?.photos_read), facts = some(a.outputs?.facts), cars = some(a.outputs?.cars);
  return joined([photos && `${plural(photos, 'photo')} read`, facts && plural(facts, 'fact') + (cars ? ` on ${plural(cars, 'car')}` : '')]);
}

export const clientName = (c: AgentConnection, a: MyAgent) => joined([c.client ?? a.name, a.agent === 'other' && c.returns_to]) ?? a.name;

/** What stands where the squares would, when there are none to draw. It speaks for the reads Nuke recorded and nothing
 *  else: an agent can file facts, or use its sign-in, without one. */
export function noReads(a: MyAgent, days: number): string | null {
  if (some(a.usage?.reads_asked)) return null;
  const calls = some(a.usage?.calls);
  return `${calls ? plural(calls, 'call') : 'No photo reads recorded'} in ${days} days`;
}

/** The row's second line, and what stands under it when there are no squares to draw. Nothing is said twice. An agent
 *  Nuke does not know by name is told apart by its client and where it signs in. One with no counts says what the window
 *  holds, never that it made nothing: the server counts facts a few cars at a time. */
export function lines(a: MyAgent, days: number): { what: string; under: string | null } {
  const none = noReads(a, days), done = did(a), [first, ...more] = a.connections ?? [];
  if (done) return { what: done, under: none };
  if (a.agent === 'other' && first) return { what: clientName(first, a) + (more.length ? ` and ${more.length} more` : ''), under: none };
  if (!none) return { what: `${readWords(a.usage?.reads, a.usage?.reads_asked)} in ${days} days`, under: null };
  // Its sign-in was used, so "nothing yet" would contradict the age beside it.
  return { what: a.last_active_at || some(a.usage?.calls) ? none : 'Nothing recorded yet', under: null };
}

export const hitLimitOn = (a: MyAgent, day: string) => (a.usage?.by_day ?? []).some(d => d.day === day && d.plan_limit === true);

/** "1,284 photo reads", or "5 of 11 photo reads finished" when some were asked for and not finished. */
export function readWords(reads: number | null | undefined, asked: number | null | undefined): string {
  const done = reads ?? 0;
  return asked && asked > done ? `${count(done)} of ${plural(asked, 'photo read')} finished` : plural(done, 'photo read');
}

/** "Dec 12". A calendar day has no clock, so it is never moved into the viewer's zone. */
export const dayName = (day: string) => new Date(`${day}T00:00:00Z`).toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' });

/** One day: "Dec 12: 1 of 2 photo reads finished, plan limit hit". A call can hit the limit on a day without reads. */
export function dayWords(day: string, usage: AgentUsage): string {
  const d = usage.by_day?.find(x => x.day === day);
  return `${dayName(day)}: ${some(d?.reads_asked) ? readWords(d?.reads, d?.reads_asked) : 'no photo reads'}${d?.plan_limit ? ', plan limit hit' : ''}`;
}

/** "rust_severity" → "Rust severity". */
export function plain(code: string): string {
  const words = code.replace(/_/g, ' ').trim();
  return words.charAt(0).toUpperCase() + words.slice(1);
}

const PAYERS: Record<string, string> = { own_plan: 'On your plan', nuke_plan: 'In your Nuke plan', on_demand: 'On demand', api: 'API', nuke: 'Paid by Nuke' };

/** "4 reads · 12 calls · $1.84 list". No price beside the person's own plan, which is never billed for a read, nor for a
 *  lone payer, whose price is the total below. */
function paid(p: AgentPayer, among: number): string {
  const cost = among > 1 && p.paid_by !== 'own_plan' ? price(p.list_cost_usd) : null;
  const reads = some(p.reads), calls = some(p.calls);
  return joined([reads && plural(reads, 'read'), calls && plural(calls, 'call'), cost && `${cost} list`]) ?? 'No finished reads';
}

/** Who paid for what. Use with no known payer comes last and names none. Alone, its reads are already the line under the
 *  squares, so only its calls are left to say. */
export function payers(u: AgentUsage): [string, string][] {
  const all = u.by_payer ?? [];
  const named = all.filter(p => p.paid_by), rest = all.filter(p => !p.paid_by && (some(p.reads) ?? some(p.calls)) !== null);
  if (!named.length) return rest.filter(p => some(p.calls)).map(p => ['Calls', count(p.calls!)]);
  return [...named.map((p): [string, string] => [PAYERS[p.paid_by!] ?? plain(p.paid_by!), paid(p, all.length)]),
    ...rest.map((p): [string, string] => ['The rest', paid(p, all.length)])];
}

const ACTIONS: Record<string, string> = { classifier: 'First reads', deep_reading: 'Deep reads', receipt_ocr: 'Receipt reads' };
/** "First reads", "Deep reads", or its own name in words: "Submit observation", "Vision batch". */
export const action = (a: AgentAction): string => (a.action ? ACTIONS[a.action] ?? plain(a.action) : 'Action not recorded');
/** "3 · 2 failed" beside the name of a read; "2 calls · 1 failed" beside a tool's. */
export function asked(a: AgentAction): string {
  const reads = some(a.reads), calls = some(a.calls), failed = some(a.failed);
  return joined([reads && count(reads), calls && plural(calls, 'call'), failed && `${count(failed)} failed`]) ?? 'None finished';
}

export function price(usd: number | null | undefined): string | null {
  if (typeof usd !== 'number' || !Number.isFinite(usd) || usd <= 0) return null;
  return usd < 0.01 ? 'under $0.01' : `$${usd.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

/** "2,108 in · 114 out". Shown with the price: an unpriced read reports no tokens, so alone it reads as a total. */
export function tokens(u: AgentUsage): string | null {
  if (!some(u.priced)) return null;
  const into = some(u.input_tokens), out = some(u.output_tokens);
  return joined([into && `${count(into)} in`, out && `${count(out)} out`]);
}

/** How much of the work the list price covers: "207 of 212 attempts priced". */
export function priced(u: AgentUsage): string | null {
  const n = some(u.priced);
  if (!n || !price(u.list_cost_usd)) return null;
  return `${u.attempts && u.attempts >= n ? `${count(n)} of ${plural(u.attempts, 'attempt')}` : plural(n, 'attempt')} priced`;
}

/** A list price is not a bill: the person's own plan covers its reads. */
export function unbilled(u: AgentUsage): string | null {
  const payers = u.by_payer ?? [];
  if (!priced(u) || !payers.some(p => p.paid_by === 'own_plan')) return null;
  return payers.length === 1 ? 'Nothing was billed.' : 'Nothing was billed for reads on your plan.';
}

/** "just now", "5m ago", "9d ago". Null when the clock is missing. */
export function age(iso: string | null | undefined, now = Date.now()): string | null {
  const at = iso ? Date.parse(iso) : NaN;
  const s = Math.floor((now - at) / 1000);
  if (!Number.isFinite(s) || s < -60) return null;
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)}m ago`;
  if (s < 86_400) return `${Math.floor(s / 3600)}h ago`;
  const days = Math.floor(s / 86_400);
  return days < 30 ? `${days}d ago` : days < 365 ? `${Math.floor(days / 30)}mo ago` : `${Math.floor(days / 365)}y ago`;
}

/** "last 3d ago", or "just now". */
export const last = (iso: string | null | undefined, now = Date.now()): string | null => {
  const said = age(iso, now);
  return said?.endsWith('ago') ? `last ${said}` : said;
};

/** What the rows count and what their squares are, once for the whole section. The opened agent draws its own squares, for
 *  its own range, and says so itself. With neither on screen, what connecting does. */
export function footer(read: MyAgents, opened: string | null = null): string {
  const rows = agentRows(read), drawn = rows.filter(a => a.agent !== opened && some(a.usage?.reads_asked));
  const parts = [rows.some(a => did(a)) && 'counts are all time', drawn.length > 0 && `squares are photo reads a day for ${read.days} days`].filter(Boolean);
  if (!parts.length) return 'A connected agent files what it finds about your cars, on your own plan.';
  return `${plain(parts.join('; '))}.${drawn.some(a => some(a.usage?.plan_limit_days)) ? ' Orange means its plan ran out.' : ''}`;
}

/** The closed questions a photo was read for, in the phone's order and words (AnalyzedPhotosView.swift, PhotoReadingField). */
const FIELDS: [string, string, Record<string, string>][] = [
  ['scene_type', 'Scene', { body_interior: 'Vehicle interior', receipt_document: 'Receipt or document', hand_drawn_diagram: 'Hand-drawn diagram',
    shop_context: 'Workshop', off_property: 'Off-site', cross_reference: 'Reference material' }],
  ['build_phase', 'Build phase', { paint_prep: 'Paint preparation', paint_application: 'Painting', interior: 'Interior work' }],
  ['intent', 'Inferred purpose', { labor: 'Work on the vehicle', parts_sourcing: 'Finding parts' }],
  ['paint_state', 'Paint', { base: 'Base coat', clear: 'Clear coat', aged: 'Aged finish' }],
  ['rust_severity', 'Rust', { none: 'None observed', surface: 'Surface rust' }],
  ['completeness', 'Assembly', { partial: 'Partially assembled' }],
];

/** A tile's name: what the read said or first answered, the car, and when. */
export function tileName(photo: AgentPhoto): string {
  const car = photo.readings.find(r => r.vehicle_id), said = photo.readings.map(r => r.said ?? answerValues(r)[0]?.[1]).find(Boolean);
  return [said?.replace(/\.$/, '') ?? 'Photo', car ? car.vehicle : 'not on a car yet', age(photo.readings[0].at)].filter(Boolean).join(', ');
}

/** What its closed questions were answered with; a key or code this page does not know reads as plain words, never dropped. */
export function answerValues(reading: AgentReading): [string, string][] {
  const answers = Object.entries(reading.answers ?? {}).filter(([, value]) => typeof value === 'string' && value.trim());
  const order = (key: string) => { const i = FIELDS.findIndex(([field]) => field === key); return i < 0 ? FIELDS.length : i; };
  return answers.sort(([a], [b]) => order(a) - order(b) || a.localeCompare(b)).map(([key, value]) => {
    const field = FIELDS[order(key)];
    return [field?.[1] ?? plain(key), value === 'unknown' ? 'Undetermined' : field?.[2][value] ?? plain(value)];
  });
}
