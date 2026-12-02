// node --test scripts/thread-relay/lib.test.mjs — synthetic fixtures only (no real message, handle or person).
import test from 'node:test';
import assert from 'node:assert/strict';
import { decodeAttributedBody, messageText, handleKeys, appleDate, exifTakenAt, linkProposals, foreignVehicleMention,
  anchoredSessions, callRow } from './lib.mjs';

// Minimal NSArchiver writer for fixtures: the shape Messages stores (root NSAttributedString, NSString, then an
// attribute run whose dictionary key is an __kIM attribute name).
function int(n) {
  if (n >= 0 && n < 0x80) return Buffer.from([n]);
  if (n < 0x8000) { const b = Buffer.alloc(3); b[0] = 0x81; b.writeInt16LE(n, 1); return b; }
  const b = Buffer.alloc(5); b[0] = 0x82; b.writeInt32LE(n, 1); return b;
}
const str = (s) => Buffer.concat([Buffer.from([0x84]), int(Buffer.byteLength(s, 'latin1')), Buffer.from(s, 'latin1')]);
function body(text, { rootClass = 'NSAttributedString' } = {}) {
  const bytes = Buffer.from(text, 'utf8');
  return Buffer.concat([
    Buffer.from([0x04]), int(11), Buffer.from('streamtyped'), int(1000),
    str('@'), Buffer.from([0x84, 0x84]), str(rootClass), int(0), Buffer.from([0x84]), str('NSObject'), int(0), Buffer.from([0x85]),
    Buffer.from([0x92, 0x84, 0x84]), str('NSString'), int(1), Buffer.from([0x94]),
    str('+'), int(bytes.length), bytes, Buffer.from([0x86]),
    str('iI'), int(1), int(bytes.length), Buffer.from([0x92, 0x84, 0x84]), str('NSDictionary'), int(0), Buffer.from([0x94]),
    str('i'), int(1), Buffer.from([0x92, 0x84, 0x96, 0x96]), int(29), Buffer.from('__kIMMessagePartAttributeName'),
    Buffer.from([0x86, 0x86, 0x86]),
  ]);
}

test('typedstream: short text decodes and no attribute key leaks', () => {
  assert.equal(decodeAttributedBody(body('Yes I will ')), 'Yes I will ');
});
test('typedstream: over 127 bytes with multibyte characters (int16 length)', () => {
  const t = 'It’s the original clip — fenders and hood kept ✓ '.repeat(4);
  assert.ok(Buffer.byteLength(t) > 127);
  assert.equal(decodeAttributedBody(body(t)), t);
});
test('typedstream: mutable root class, attachment placeholders stripped by messageText', () => {
  const raw = '￼￼Motor & front end ';
  assert.equal(decodeAttributedBody(body(raw, { rootClass: 'NSMutableAttributedString' })), raw);
  assert.equal(messageText({ text: null, attributedBody: body(raw) }), 'Motor & front end');
});
test('typedstream: garbage, truncation and a foreign root give null, never key text', () => {
  assert.equal(decodeAttributedBody(Buffer.from('__kIMFileTransferGUIDAttributeName streamtyped')), null);
  const b = body('hello there');
  assert.equal(decodeAttributedBody(b.subarray(0, 60)), null);
  assert.equal(decodeAttributedBody(body('x', { rootClass: 'NSDictionary' })), null);
  assert.equal(messageText({ text: null, attributedBody: null }), '');
});

test('handles: phone forms agree, email is lower-cased, identity carries the 10-digit hash', () => {
  const a = handleKeys('+1 (555) 010-0000'), b = handleKeys('5550100000');
  assert.equal(a.sha256, b.sha256);
  assert.equal(a.identity.length, 2);
  assert.equal(handleKeys('Someone@Example.com').sha256, handleKeys('someone@example.com').sha256);
  assert.equal(handleKeys('12'), null);
});

test('clocks: chat.db nanoseconds and CallHistory seconds', () => {
  assert.equal(appleDate(0).toISOString(), '2001-01-01T00:00:00.000Z');
  assert.equal(appleDate(786386479.1).toISOString(), '2025-12-02T16:41:19.100Z');
  assert.equal(appleDate(786386479000000000n).toISOString(), '2025-12-02T16:41:19.000Z');
});
test('clocks: EXIF wall clock in Las Vegas is DST-aware; an explicit offset wins', () => {
  const tz = 'America/Los_Angeles';
  assert.equal(exifTakenAt('2026:12:02 09:55:00', null, tz).iso, '2026-12-02T17:55:00.000Z');   // PST -08:00
  assert.equal(exifTakenAt('2024:11:27 12:00:00', null, tz).iso, '2024-11-27T20:00:00.000Z');   // PST -08:00
  assert.equal(exifTakenAt('2025:10:01 12:00:00', null, tz).iso, '2025-10-01T19:00:00.000Z');   // PDT -07:00
  assert.equal(exifTakenAt('2024:08:23 12:00:00', null, tz).iso, '2024-08-23T19:00:00.000Z');   // PDT -07:00
  assert.equal(exifTakenAt('2025:10:01 12:00:00', '-05:00', tz).iso, '2025-10-01T17:00:00.000Z');
  assert.match(exifTakenAt('2025:10:01 12:00:00', null, tz).basis, /^exif_wall_clock:/);
  assert.equal(exifTakenAt(undefined, null, tz), null);
});

const vocab = [
  { vehicle_id: 'v1', token: 'trans am', token_kind: 'trim', rep_lot: true },
  { vehicle_id: 'v1', token: 'firebird', token_kind: 'model', rep_lot: true },
  { vehicle_id: 'v1', token: '2s87d3n100001', token_kind: 'vin', rep_lot: true },
  { vehicle_id: 'v1', token: 'bringatrailer.com/listing/1973-pontiac-firebird-99', token_kind: 'listing_url', rep_lot: true },
  { vehicle_id: 'v2', token: 'k5 blazer', token_kind: 'model', rep_lot: false },
  { vehicle_id: 'v3', token: 'firebird', token_kind: 'model', rep_lot: false },
];
test('link: the operator opening a thread on the one rep lot; the same words mid-conversation go to review', () => {
  const t = 'Hey, do u have time to answer some questions on the trans am?';
  assert.deepEqual(linkProposals(t, vocab, true, true).map((x) => [x.vehicle_id, x.basis]), [['v1', 'operator_opened_thread_on_rep_lot']]);
  assert.deepEqual(linkProposals(t, vocab, true, false).map((x) => x.basis), ['operator_named_rep_lot']);
  assert.deepEqual(linkProposals(t, vocab, false, true).map((x) => x.basis), ['counterparty_named_rep_lot']);
});
test('link: a name shared by two candidates is ambiguous; a VIN is decisive; the counterparty is weaker', () => {
  assert.deepEqual(linkProposals('the firebird', vocab, true).map((x) => x.basis).sort(), ['ambiguous_name', 'ambiguous_name']);
  assert.equal(linkProposals('VIN 2S87D3N100001 ok', vocab, false)[0].basis, 'vin_mention');
  assert.equal(linkProposals('saw your k5 blazer', vocab, false)[0].basis, 'counterparty_named_vehicle');
  assert.equal(linkProposals('https://bringatrailer.com/listing/1973-pontiac-firebird-99/', vocab, false)[0].basis, 'listing_url_mention');
  assert.equal(linkProposals('transam fans', vocab, true).length, 0);
  assert.equal(linkProposals('happy birthday!', vocab, true).length, 0);
});
test('foreign vehicle: another model year with a name, or another candidate only', () => {
  const link = { vehicle_id: 'v1', vehicle_year: 1973 };
  assert.match(foreignVehicleMention('1969 Camaro rear shelf', link, vocab), /^names_year:1969/);
  assert.match(foreignVehicleMention("it's a '69 camaro part", link, vocab), /^names_year/);
  assert.equal(foreignVehicleMention('1973 firebird original clip', link, vocab), null);
  assert.equal(foreignVehicleMention('Nov-24', link, vocab), null);
  assert.equal(foreignVehicleMention('bought it in 1999 and drove it', link, vocab), null);
  assert.match(foreignVehicleMention('the k5 blazer needs brakes', link, vocab), /^names_other_candidate/);
});
test('sessions: an anchor carries its session, a long gap starts a new one', () => {
  const t0 = Date.UTC(2026, 11, 2, 16, 0);
  const msgs = [
    { rowid: 1, at: new Date(t0), anchor: true }, { rowid: 2, at: new Date(t0 + 60 * 60000) },
    { rowid: 3, at: new Date(t0 + 6 * 3600000) },
  ];
  const inSession = anchoredSessions(msgs, 120, (m) => !!m.anchor);
  assert.deepEqual([1, 2, 3].map(inSession), [true, true, false]);
});
test('calls: an outgoing call that ran is answered though the record says not', () => {
  const c = callRow({ ZDATE: 786386479.1, ZDURATION: 1347.10778903961, ZORIGINATED: 1, ZANSWERED: 0, ZCALLTYPE: 1,
    ZSERVICE_PROVIDER: 'com.apple.Telephony', ZUNIQUE_ID: 'ABCDEF01-0000-0000-0000-000000000001' });
  assert.deepEqual([c.direction, c.answered, c.duration_s, c.service], ['outgoing', true, 1347.1, 'telephony']);
  const missed = callRow({ ZDATE: 1, ZDURATION: 0, ZORIGINATED: 0, ZANSWERED: 0, ZCALLTYPE: 16, ZSERVICE_PROVIDER: 'com.apple.FaceTime', ZUNIQUE_ID: 'x' });
  assert.deepEqual([missed.direction, missed.answered, missed.service], ['incoming', false, 'facetime_audio']);
});
