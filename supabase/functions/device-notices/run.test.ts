/**
 * The sender against a made-up Apple and a made-up queue: no network, no clock, no real key (one is made for each test).
 *   deno test --node-modules-dir=none supabase/functions/device-notices/run.test.ts
 */
import { assert, assertEquals, assertMatch, assertStringIncludes } from "jsr:@std/assert@1";
import { type Answer, type Env, keyFrom, type Notice, pushRequest } from "./apns.ts";
import { type KeyState, type Queue, run } from "./run.ts";

const NOW = Date.parse("2026-12-30T12:47:11Z");
const TOKEN = "ab".repeat(32);
const notice = (n: number, more: Partial<Notice> = {}): Notice => ({
  id: `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`, app: "ag.nuke.lofficiel", token: TOKEN, environment: "production",
  title: "The house answered", body: "A table on 31 December", request_id: "aaaaaaaa-0000-4000-8000-000000000001", notification_id: null,
  expires_at: "2026-12-31T12:47:00+00:00", ...more,
});

const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
const body64 = btoa(String.fromCharCode(...der));
const P8 = `-----BEGIN PRIVATE KEY-----\n${body64.match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`;
const envOf = (values: Record<string, string>): Env => (name) => values[name];
const KEY = { APNS_KEY_P8: P8, APNS_KEY_ID: "ABC123DEFG" };

const bytes = (part: string) => Uint8Array.from(atob(part.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
const claims = (part: string) => JSON.parse(new TextDecoder().decode(bytes(part)));

type Asked = { url: string; headers: Record<string, string>; body: string };
type Reply = { status: number; body?: string } | Error;

function world(env: Record<string, string>, waiting: Notice[], reply: (asked: Asked) => Reply, more: { mode?: "off" | "internal_only"; badWrites?: number } = {}) {
  let clock = NOW;
  let badWrites = more.badWrites ?? 0;
  const asked: Asked[] = [];
  const claimed: number[] = [];
  const written: { id: string; said: Answer }[] = [];
  const reports: { key: KeyState | null; appleAnswered: boolean; said: string | null }[] = [];
  const queue: Queue = {
    claim: (limit) => { claimed.push(limit); return Promise.resolve(waiting.splice(0, limit)); },
    answer: (id, said) => {
      if (badWrites-- > 0) return Promise.reject(new Error("the database hung up"));
      written.push({ id, said });
      return Promise.resolve(said.status === 200 ? "sent" : said.status === 410 ? "refused" : "later");
    },
    ran: (key, appleAnswered, said) => { reports.push({ key, appleAnswered, said }); return Promise.resolve(); },
  };
  return {
    asked, claimed, written, reports,
    go: (check = false) => run(queue, {
      env: envOf(env), mode: more.mode ?? "internal_only", now: () => clock, sleep: (ms) => { clock += ms; return Promise.resolve(); },
      send: (url, init) => {
        const ask = { url, headers: init.headers as Record<string, string>, body: String(init.body) };
        asked.push(ask);
        clock += 40;
        const r = reply(ask);
        return r instanceof Error ? Promise.reject(r) : Promise.resolve(new Response(r.body ?? "", { status: r.status }));
      },
    }, check),
  };
}
const ok = () => ({ status: 200 });
const says = (status: number, reason: string) => () => ({ status, body: JSON.stringify({ reason }) });

Deno.test("without a key it takes nothing, sends nothing and says so", async () => {
  const w = world({}, [notice(1)], ok);
  const report = await w.go();
  assertEquals([w.claimed, w.asked, w.written], [[], [], []]);
  assertEquals(w.reports, [{ key: "none", appleAnswered: false, said: null }]);
  assertEquals([report.key, report.sent], ["none", 0]);
  assertStringIncludes(report.says, "No Apple key is set (APNS_KEY_P8, APNS_KEY_ID)");
});

Deno.test("the hourly check without a key only shows that Apple can be reached", async () => {
  const w = world({}, [notice(1)], says(403, "MissingProviderToken"));
  await w.go(true);
  assertEquals(w.claimed, []);
  assertEquals(w.asked.length, 1);
  assertMatch(w.asked[0].url, /^https:\/\/api\.push\.apple\.com\/3\/device\/0{64}$/);
  assertEquals(w.asked[0].headers.authorization, undefined);
  assertEquals(w.reports, [{ key: "none", appleAnswered: true, said: "403 MissingProviderToken" }]);
});

Deno.test("switched off, it does not even ask Apple", async () => {
  const w = world(KEY, [notice(1)], ok, { mode: "off" });
  assertEquals((await w.go(true)).key, "off");
  assertEquals([w.claimed, w.asked, w.reports], [[], [], [{ key: "off", appleAnswered: false, said: null }]]);
});

Deno.test("half a key or a damaged one is a fault, and is never printed", async () => {
  for (const [env, said] of [
    [{ APNS_KEY_P8: P8 }, "APNS_KEY_ID is not set"],
    [{ APNS_KEY_ID: "ABC123DEFG" }, "APNS_KEY_P8 is not set"],
    [{ ...KEY, APNS_KEY_P8: P8.slice(0, 90) }, "APNS_KEY_P8 is not the whole .p8 file"],
    [{ ...KEY, APNS_KEY_P8: "secret-looking nonsense!" }, "APNS_KEY_P8 is not the whole .p8 file"],
  ] as [Record<string, string>, string][]) {
    const w = world(env, [notice(1)], ok);
    const report = await w.go();
    assertEquals(w.reports, [{ key: "refused", appleAnswered: false, said }]);
    assertEquals([w.claimed, w.asked], [[], []]);
    assert(!JSON.stringify(report).includes("nonsense") && !JSON.stringify(report).includes(body64.slice(0, 20)));
  }
});

Deno.test("the token is signed ES256 for the team, by the key, dated on the half hour", async () => {
  for (const file of [P8, P8.replaceAll("\n", "\\n"), `"${P8.trim()}"`, body64]) {
    const key = await keyFrom(envOf({ ...KEY, APNS_KEY_P8: file }));
    assert(key.state === "ready");
    const token = await key.bearer(NOW);
    const [header, payload, signature] = token.split(".");
    assertEquals(claims(header), { alg: "ES256", kid: "ABC123DEFG" });
    assertEquals(claims(payload), { iss: "JZ28MFU3VB", iat: Date.parse("2026-12-30T12:30:00Z") / 1000 });
    assert(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, pair.publicKey, bytes(signature), new TextEncoder().encode(`${header}.${payload}`)));
    assertEquals(await key.bearer(NOW + 12 * 60_000), token, "one token for the half hour");
    assert(await key.bearer(NOW + 13 * 60_000) !== token, "a new one in the next");
  }
});

Deno.test("a notice reaches Apple under its own name, for its own app, and expires with the day", () => {
  const { url, init } = pushRequest(notice(7), "signed");
  assertEquals(url, `https://api.push.apple.com/3/device/${TOKEN}`);
  assertEquals(init.headers, {
    "authorization": "bearer signed", "apns-topic": "ag.nuke.lofficiel", "apns-push-type": "alert", "apns-priority": "10",
    "apns-expiration": String(Date.parse("2026-12-31T12:47:00Z") / 1000), "apns-collapse-id": notice(7).id,
  });
  assertEquals(JSON.parse(String(init.body)), {
    aps: { alert: { title: "The house answered", body: "A table on 31 December" }, sound: "default", "thread-id": "aaaaaaaa-0000-4000-8000-000000000001" },
    notice: { id: notice(7).id, request_id: "aaaaaaaa-0000-4000-8000-000000000001", notification_id: null },
  });
  const nuke = pushRequest(notice(8, { app: "ag.nuke.capture", environment: "sandbox", request_id: null, notification_id: "bbbbbbbb-0000-4000-8000-000000000001" }), "signed");
  assertMatch(nuke.url, /^https:\/\/api\.sandbox\.push\.apple\.com\//);
  assertEquals(JSON.parse(String(nuke.init.body)).aps["thread-id"], "bbbbbbbb-0000-4000-8000-000000000001");
  // The longest the queue allows, in the widest letters, is well under Apple's 4 KB, and the name under its 64 bytes.
  const widest = pushRequest(notice(9, { title: "🛥".repeat(100), body: "海".repeat(200) }), "signed");
  assert(new TextEncoder().encode(String(widest.init.body)).length < 4096);
  assert(notice(9).id.length <= 64);
});

Deno.test("with a key every waiting notice goes once and its answer is written down", async () => {
  const waiting = Array.from({ length: 73 }, (_, n) => notice(n));
  const w = world(KEY, waiting, ok);
  const report = await w.go(true);
  assertEquals(w.claimed, [50, 50]);
  assertEquals(new Set(w.asked.map((a) => a.headers["apns-collapse-id"])).size, 73);
  assertEquals([w.asked.length, w.written.length, report.sent], [73, 73, 73]);
  assertEquals(new Set(w.asked.map((a) => a.headers.authorization)).size, 1);
  assertEquals(w.reports, [{ key: "accepted", appleAnswered: true, said: null }]);
});

Deno.test("each answer is written as Apple gave it: a phone that is gone, a busy server, a proxy's page, silence", async () => {
  const replies: Reply[] = [{ status: 410, body: '{"reason":"Unregistered","timestamp":1798600000000}' }, { status: 503, body: '{"reason":"ServiceUnavailable"}' },
    { status: 502, body: "<html>Bad gateway</html>" }, new TypeError("connection closed"), { status: 200 }];
  const w = world(KEY, replies.map((_, n) => notice(n)), () => replies.shift()!);
  const report = await w.go();
  assertEquals(w.written.sort((a, b) => a.id.localeCompare(b.id)).map((x) => x.said), [{ status: 410, reason: "Unregistered" }, { status: 503, reason: "ServiceUnavailable" },
    { status: 502, reason: null }, { status: 0, reason: "no answer (TypeError)" }, { status: 200, reason: null }]);
  assertEquals([report.key, report.sent, report.refused, report.later], ["accepted", 1, 1, 3]);
});

Deno.test("a key Apple refuses stops the run and is reported in Apple's words", async () => {
  for (const [status, reason] of [[403, "InvalidProviderToken"], [403, "BadEnvironmentKeyIdInToken"], [400, "TopicDisallowed"]] as const) {
    const w = world(KEY, Array.from({ length: 120 }, (_, n) => notice(n)), says(status, reason));
    const report = await w.go();
    assertEquals([w.claimed.length, w.asked.length], [1, 10]);
    assertEquals([report.key, report.apple], ["refused", `${status} ${reason}`]);
    assertEquals(w.reports[0].key, "refused");
  }
});

Deno.test("a phone run from Xcode, which a Production key does not serve, says nothing about the key, and neither does a broken server", async () => {
  const phone = notice(1, { environment: "sandbox" });
  const apple = (a: Asked) => a.url.includes("sandbox") ? says(403, "BadEnvironmentKeyIdInToken")() : says(400, "BadDeviceToken")();
  assertEquals((await world(KEY, [phone], apple).go()).key, null);
  const w = world(KEY, [phone], apple);
  assertEquals((await w.go(true)).key, "accepted", "so the hourly check asks for the real app");
  assertEquals(w.asked.length, 2);
  assertEquals((await world(KEY, [notice(1)], says(503, "ServiceUnavailable")).go()).key, null);
});

Deno.test("with nothing to send, the hourly check tells whether the key works", async () => {
  const good = world(KEY, [], says(400, "BadDeviceToken"));
  assertEquals((await good.go(true)).key, "accepted");
  assertMatch(good.asked[0].headers.authorization, /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
  assertEquals(good.reports, [{ key: "accepted", appleAnswered: true, said: null }]);
  const bad = world(KEY, [], says(403, "InvalidProviderToken"));
  assertEquals((await bad.go(true)).key, "refused");
  const silent = world(KEY, [], () => new DOMException("too slow", "TimeoutError"));
  assertEquals((await silent.go(true)).key, null);
  assertEquals(silent.reports, [{ key: null, appleAnswered: false, said: "no answer (TimeoutError)" }]);
  const quiet = world(KEY, [], ok);
  assertEquals((await quiet.go()).key, null);
  assertEquals(quiet.asked, []);
});

Deno.test("an answer that cannot be written at first is written again, and a lasting failure is an error", async () => {
  const shaky = world(KEY, [notice(1)], ok, { badWrites: 3 });
  assertEquals((await shaky.go()).sent, 1);
  assertEquals([shaky.asked.length, shaky.written.length], [1, 1]);
  const broken = world(KEY, [notice(1)], ok, { badWrites: 9 });
  let failed = "";
  await broken.go().catch((e) => failed = e.message);
  assertEquals(failed, "the database hung up");
});

Deno.test("nothing it returns or reports carries a token, a text or the key", async () => {
  const w = world(KEY, [notice(1)], says(503, "ServiceUnavailable"));
  const all = JSON.stringify([await w.go(true), w.reports]);
  for (const secret of [TOKEN, "The house answered", "31 December", "bearer", body64.slice(0, 24)]) assert(!all.includes(secret), secret);
});
