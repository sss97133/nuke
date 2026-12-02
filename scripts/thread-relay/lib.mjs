// Thread evidence relay: pure functions (no I/O). Tested by lib.test.mjs with synthetic fixtures only.
import { createHash } from 'node:crypto';

// ─── typedstream (NSArchiver) decoder ────────────────────────────────────────────────────────────────────────────────
// message.attributedBody is an NSAttributedString archived with NSArchiver ("streamtyped"). The visible text is the root
// object's first value: an NSString whose bytes follow the type "+" with a length prefix. This reader walks the stream's
// grammar (shared strings, object and class tables, typed values) to that one string and returns it, or null. It never
// scans for printable runs, so attribute dictionary keys (__kIM...) cannot reach the output.
const TAG_INT16 = 0x81, TAG_INT32 = 0x82, TAG_FLOAT = 0x83, TAG_NEW = 0x84, TAG_NIL = 0x85, TAG_END = 0x86, TAG_REF = 0x92;
const ROOT_CLASSES = new Set(['NSAttributedString', 'NSMutableAttributedString']);
const STRING_CLASSES = new Set(['NSString', 'NSMutableString']);

class TypedStream {
  constructor(buf) { this.b = buf; this.p = 0; this.strings = []; this.objects = []; }
  byte() { if (this.p >= this.b.length) throw new Error('eof'); return this.b[this.p++]; }
  peek() { if (this.p >= this.b.length) throw new Error('eof'); return this.b[this.p]; }
  int(first = this.byte()) {
    if (first === TAG_INT16) { const v = this.b.readInt16LE(this.p); this.p += 2; return v; }
    if (first === TAG_INT32) { const v = this.b.readInt32LE(this.p); this.p += 4; return v; }
    if (first >= 0x80 && first < TAG_REF) throw new Error(`unexpected tag ${first}`);
    return first > 127 ? first - 256 : first;
  }
  bytes(n) { if (n < 0 || this.p + n > this.b.length) throw new Error('length'); const s = this.b.subarray(this.p, this.p + n); this.p += n; return s; }
  sharedString() {
    const t = this.byte();
    if (t === TAG_NIL) return null;
    if (t === TAG_NEW) { const s = this.bytes(this.int()).toString('latin1'); this.strings.push(s); return s; }
    if (t >= TAG_REF) { const s = this.strings[t - TAG_REF]; if (s === undefined) throw new Error('string ref'); return s; }
    throw new Error(`shared string tag ${t}`);
  }
  klass() {
    const t = this.byte();
    if (t === TAG_NIL) return null;
    if (t >= TAG_REF) { const c = this.objects[t - TAG_REF]; if (!c || c.kind !== 'class') throw new Error('class ref'); return c; }
    if (t !== TAG_NEW) throw new Error(`class tag ${t}`);
    const c = { kind: 'class', name: this.sharedString(), version: this.int() };
    this.objects.push(c);
    c.superclass = this.klass();
    return c;
  }
  // Reads a new object's header (class chain). Returns the object; its contents follow.
  objectHeader() {
    const t = this.byte();
    if (t !== TAG_NEW) throw new Error(`object tag ${t}`);
    const o = { kind: 'object' };
    this.objects.push(o);
    o.class = this.klass();
    return o;
  }
}

export function decodeAttributedBody(buf) {
  if (!buf || buf.length < 16) return null;
  try {
    const ts = new TypedStream(Buffer.from(buf));
    const version = ts.byte();
    const magic = ts.bytes(ts.int()).toString('latin1');
    if (version !== 4 || magic !== 'streamtyped') return null;
    ts.int(); // system version (1000)
    if (ts.sharedString() !== '@') return null;
    const root = ts.objectHeader();
    if (!ROOT_CLASSES.has(root.class?.name)) return null;
    if (ts.sharedString() !== '@') return null;
    const str = ts.objectHeader();
    if (!STRING_CLASSES.has(str.class?.name)) return null;
    if (ts.sharedString() !== '+') return null;
    const text = ts.bytes(ts.int()).toString('utf8');
    if (ts.byte() !== TAG_END) return null; // the NSString object ends right after its bytes
    return text;
  } catch {
    return null;
  }
}

// ─── Text ────────────────────────────────────────────────────────────────────────────────────────────────────────────
export const OBJECT_REPLACEMENT = '￼';
export function messageText(row) {
  const raw = row.text ?? decodeAttributedBody(row.attributedBody);
  if (raw == null) return '';
  return raw.split(OBJECT_REPLACEMENT).join('').replace(/\s+/g, ' ').trim();
}
export function normalizeForMatch(s) {
  return ` ${String(s).toLowerCase().replace(/[‘’“”]/g, "'").replace(/[^a-z0-9'./ -]+/g, ' ').replace(/\s+/g, ' ')} `;
}
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&');
export function containsTerm(normText, term) {
  return new RegExp(`(^|[^a-z0-9])${escapeRe(term.toLowerCase())}($|[^a-z0-9])`).test(normText);
}
export const anyTerm = (normText, terms) => terms.find((t) => containsTerm(normText, t)) ?? null;

// ─── Handles ─────────────────────────────────────────────────────────────────────────────────────────────────────────
const sha256 = (s) => createHash('sha256').update(s, 'utf8').digest('hex');
// The canonical key: digits with the country code for a phone (US numbers given 10 digits get the leading 1), lower-case
// for an email. Identity hashes add the 10-digit form, the way create_contributor_invite hashed whatever digits were typed.
export function handleKeys(id) {
  const s = String(id ?? '').trim();
  if (!s) return null;
  if (s.includes('@')) { const e = s.toLowerCase(); return { kind: 'email', sha256: sha256(e), identity: [sha256(e)] }; }
  let d = s.replace(/\D/g, '');
  if (d.length < 7) return null;
  if (d.length === 10) d = `1${d}`;
  const ids = [sha256(d)];
  if (d.length === 11 && d.startsWith('1')) ids.push(sha256(d.slice(1)));
  return { kind: 'phone', sha256: ids[0], identity: ids };
}

// ─── Clocks ──────────────────────────────────────────────────────────────────────────────────────────────────────────
const APPLE_EPOCH_MS = Date.UTC(2001, 0, 1);
export function appleDate(v) {
  if (v == null) return null;
  const n = Number(v);
  const ms = Math.abs(n) > 1e12 ? n / 1e6 : n * 1000; // chat.db: nanoseconds; CallHistory: seconds
  return new Date(APPLE_EPOCH_MS + ms);
}
function tzOffsetMinutes(utcMs, timeZone) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-US', { timeZone, hourCycle: 'h23', year: 'numeric',
    month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit' })
    .formatToParts(new Date(utcMs)).map((p) => [p.type, p.value]));
  const asUtc = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour, +parts.minute, +parts.second);
  return Math.round((asUtc - utcMs) / 60000);
}
// EXIF DateTimeOriginal is wall-clock time with no zone. OffsetTimeOriginal, when present, fixes it; otherwise the wall
// clock is read in the given IANA zone, DST included (America/Los_Angeles: -08:00 in winter, -07:00 in summer).
export function exifTakenAt(dateTimeOriginal, offsetTimeOriginal, timeZone) {
  const m = /^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})/.exec(String(dateTimeOriginal ?? ''));
  if (!m) return null;
  const wall = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]);
  const off = /^([+-])(\d{2}):?(\d{2})$/.exec(String(offsetTimeOriginal ?? '').trim());
  if (off) {
    const mins = (off[1] === '-' ? -1 : 1) * (+off[2] * 60 + +off[3]);
    return { iso: new Date(wall - mins * 60000).toISOString(), basis: 'exif_offset' };
  }
  let guess = wall - tzOffsetMinutes(wall, timeZone) * 60000;
  guess = wall - tzOffsetMinutes(guess, timeZone) * 60000;
  return { iso: new Date(guess).toISOString(), basis: `exif_wall_clock:${timeZone}` };
}

// ─── Linking ─────────────────────────────────────────────────────────────────────────────────────────────────────────
// vocab rows: { vehicle_id, token, token_kind, rep_lot }. Returns the strongest basis per vehicle named in one message.
// opensThread: the message starts a one-to-one thread (nothing said in it for the quiet window). Only an operator's
// thread-opening message can earn an auto-link basis; a name dropped inside a running conversation goes to review.
export function linkProposals(text, vocab, fromOperator, opensThread = false) {
  const norm = normalizeForMatch(text);
  const raw = String(text).toLowerCase();
  const hits = new Map(); // vehicle_id -> { strong: basis|null, name: token|null, rep_lot }
  for (const v of vocab) {
    const hit = v.token_kind === 'listing_url' ? raw.includes(v.token) : containsTerm(norm, v.token);
    if (!hit) continue;
    const h = hits.get(v.vehicle_id) ?? { strong: null, token: null, kind: null, rep_lot: v.rep_lot };
    if (v.token_kind === 'vin') Object.assign(h, { strong: 'vin_mention', token: v.token, kind: 'vin' });
    else if (v.token_kind === 'listing_url' && h.strong !== 'vin_mention') Object.assign(h, { strong: 'listing_url_mention', token: v.token, kind: 'listing_url' });
    else if (!h.strong && !h.token) Object.assign(h, { token: v.token, kind: v.token_kind });
    hits.set(v.vehicle_id, h);
  }
  const out = [];
  const named = [...hits.entries()].filter(([, h]) => !h.strong);
  for (const [vehicle_id, h] of hits) {
    let basis = h.strong;
    if (!basis) {
      if (named.length > 1) basis = 'ambiguous_name';
      else if (fromOperator && opensThread) basis = h.rep_lot ? 'operator_opened_thread_on_rep_lot' : 'operator_opened_thread_on_vehicle';
      else if (fromOperator) basis = h.rep_lot ? 'operator_named_rep_lot' : 'operator_named_vehicle';
      else basis = h.rep_lot ? 'counterparty_named_rep_lot' : 'counterparty_named_vehicle';
    }
    out.push({ vehicle_id, basis, token: h.token, token_kind: h.kind });
  }
  return out;
}

// A message that names a vehicle other than the linked one is not testimony about the linked one: a model year that is
// not the linked year followed by a name ("1969 Camaro"), or another candidate's name without the linked vehicle's.
const NOT_A_NAME = new Set(['and', 'i', 'we', 'when', 'was', 'in', 'to', 'the', 'it', 'he', 'she', 'they', 'or', 'for',
  'so', 'with', 'at', 'on', 'by', 'then', 'is', 'are', 'a', 'an', 'til', 'until', 'thru', 'through', 'miles', 'dollars']);
export function foreignVehicleMention(text, link, vocab) {
  const norm = normalizeForMatch(text);
  for (const m of norm.matchAll(/(?:^|[^a-z0-9])(19\d{2}|20[0-3]\d)\s+([a-z][a-z-]+)/g)) {
    if (Number(m[1]) !== Number(link.vehicle_year) && !NOT_A_NAME.has(m[2])) return `names_year:${m[1]}`;
  }
  for (const m of norm.matchAll(/(?:^|[^a-z0-9'])'(\d{2})\s+([a-z][a-z-]+)/g)) {
    if (Number(m[1]) !== Number(link.vehicle_year) % 100 && !NOT_A_NAME.has(m[2])) return `names_year:'${m[1]}`;
  }
  const own = vocab.filter((v) => v.vehicle_id === link.vehicle_id && v.token_kind !== 'listing_url').some((v) => containsTerm(norm, v.token));
  if (!own) {
    const other = vocab.find((v) => v.vehicle_id !== link.vehicle_id && ['model', 'make_model', 'year_model', 'vin'].includes(v.token_kind)
      && containsTerm(norm, v.token));
    if (other) return `names_other_candidate:${other.token_kind}`;
  }
  return null;
}

// ─── Sessions ────────────────────────────────────────────────────────────────────────────────────────────────────────
// Messages closer than gapMinutes form one session; a session is about the car when any message in it is an anchor.
export function anchoredSessions(messages, gapMinutes, isAnchor) {
  const sorted = [...messages].sort((a, b) => a.at - b.at);
  const sessionOf = new Map();
  let cur = null;
  for (const m of sorted) {
    if (!cur || m.at - cur.last > gapMinutes * 60000) { cur = { anchored: false, last: m.at }; }
    cur.last = m.at;
    if (isAnchor(m)) cur.anchored = true;
    sessionOf.set(m.rowid, cur);
  }
  return (rowid) => sessionOf.get(rowid)?.anchored === true;
}

// ─── Calls ───────────────────────────────────────────────────────────────────────────────────────────────────────────
export function callRow(r) {
  const outgoing = Number(r.ZORIGINATED) === 1;
  const duration = Math.max(0, Number(r.ZDURATION) || 0);
  const provider = String(r.ZSERVICE_PROVIDER ?? '');
  const type = Number(r.ZCALLTYPE);
  const service = /Telephony/i.test(provider) ? 'telephony'
    : /FaceTime/i.test(provider) ? (type === 8 ? 'facetime_video' : 'facetime_audio') : 'other';
  return {
    call_uid: String(r.ZUNIQUE_ID ?? ''),
    started_at: appleDate(r.ZDATE).toISOString(),
    duration_s: Math.round(duration * 10) / 10,
    direction: outgoing ? 'outgoing' : 'incoming',
    answered: Number(r.ZANSWERED) === 1 || (outgoing && duration > 0),
    service,
  };
}

export const safeFileName = (s) => String(s ?? 'file').replace(/[^A-Za-z0-9._ -]/g, '_').slice(-120) || 'file';
export const safeKey = (s) => String(s ?? '').replace(/[^A-Za-z0-9:_-]/g, '_').slice(0, 120);
