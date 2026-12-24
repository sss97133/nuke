import { strict as assert } from "node:assert";
import fixture from "./batLiveEvents.fixture.json" with { type: "json" };
import { BatLiveBuffer, BatLiveAdmissionError, prepareBatLiveFrame, type BatLiveFrame, type BatLiveTarget } from "./batLiveEvents.ts";
import { batStreamIO, collectBatLive } from "../extract-bat-core/liveStream.ts";

const target: BatLiveTarget = { id: "00000000-0000-0000-0000-000000000001", vehicle_id: "00000000-0000-0000-0000-000000000002",
  post_id: fixture.post_id, source_url: fixture.source_url, last_comment_id: 0 };
const frames = fixture.events.map(f => ({ ...f, monitored_auction_id: target.id, transport: "public_pusher" as const }));

import { withCollectorClock } from "./batLiveTestClock.ts";

Deno.test("captured native bid and final record retain source clocks, identities and result", async () => {
  const bid = await prepareBatLiveFrame(frames[0], target);
  assert.equal(bid.current_bid, 30750);
  assert.equal(bid.kind, "bid");
  assert.equal(bid.observed_at, "2026-10-04T18:00:16.000Z");
  assert.equal(bid.received_at, "2026-10-04T18:00:16.586Z");
  assert.equal(bid.native_comment_id, 22780538);
  assert.equal(bid.outcome, null);
  const sold = await prepareBatLiveFrame(frames[4], target);
  assert.equal(sold.outcome, "sold");
  assert.equal(sold.sale_amount, 33000);
  assert.equal(sold.sale_at, "2026-10-04T18:08:34.000Z");
  assert.equal(sold.buyer, "JuergenJanzen");
  assert.deepEqual(JSON.parse(sold.raw_frame_json).data, frames[4].data);
});

Deno.test("end extension is recorded independently; source notices and expired clocks cannot mint a sale", async () => {
  const end = await prepareBatLiveFrame(frames[1], target);
  assert.equal(end.end_at, new Date(Number(frames[1].data.end_timestamp) * 1000).toISOString());
  assert.equal(end.clock_basis, "collector_receipt_time_publication_unknown");
  assert.equal(end.outcome, null);
  const notice = await prepareBatLiveFrame(frames[5], target);
  assert.equal(notice.outcome, null);
  assert.equal(notice.sale_amount, null);
});

Deno.test("native replay dedupes; source mismatch fails; unclocked raw comments persist without invented clocks", async () => {
  const first = await prepareBatLiveFrame(frames[0], target);
  const retry = await prepareBatLiveFrame({ ...frames[0], received_at: "2026-10-04T18:10:00Z", transport: "missed_comments" }, target);
  assert.equal(first.content_hash, retry.content_hash);
  assert.equal(first.comment_row!.content_hash, retry.comment_row!.content_hash);
  await assert.rejects(() => prepareBatLiveFrame(frames[0], { ...target, post_id: target.post_id + 1 }), /post_mismatch/);
  const unclocked = await prepareBatLiveFrame({ ...frames[0], data: { ...frames[0].data, comment: { ...frames[0].data.comment, timestamp: null } } }, target);
  assert.equal(unclocked.comment_row, null);
  assert.equal(unclocked.outcome, null);
  assert.equal(unclocked.clock_basis, "collector_receipt_time_publication_unknown");
  assert.equal(unclocked.projection_error, "native_comment_identity_or_source_clock_unqualified");
  assert.equal(JSON.parse(unclocked.raw_frame_json).data.comment.timestamp, null);
});

Deno.test("current metadata supports withdrawn bids and never substitutes catch-up comment counts", async () => {
  const high = await prepareBatLiveFrame(frames[3], target);
  assert.equal(high.current_bid, 33000);
  assert.equal(high.bid_count, 16);
  const canceled = await prepareBatLiveFrame({ ...frames[3], data: { ...frames[3].data, current_numeric: 31000, count: 15 } }, target);
  assert.equal(canceled.current_bid, 31000);
  assert.equal(canceled.bid_count, 15);
  const empty = await prepareBatLiveFrame({ ...frames[3], data: { ...frames[3].data, current_numeric: 0, count: 0 } }, target);
  assert.equal(empty.current_bid, 0);
  assert.equal(empty.bid_count, 0);
});

Deno.test("native member link supplies the current bidder alias while preserving the original frame", async () => {
  const data: Record<string, any> = { ...frames[3].data };
  delete data.high_bidder_username;
  const original = JSON.stringify(data);
  for (const link of [data.high_bidder_link, 'by <a href="https://bringatrailer.com/member/example_bidder/" target="_blank">Example_Bidder</a>']) {
    const frame = { ...frames[3], data: { ...data, high_bidder_link: link } };
    const projection = await prepareBatLiveFrame(frame, target);
    assert.equal(projection.high_bidder, link === data.high_bidder_link ? "JuergenJanzen" : "Example_Bidder");
    assert.deepEqual(JSON.parse(projection.raw_frame_json).data, frame.data);
    assert.equal(projection.clock_basis, "collector_receipt_time_publication_unknown");
    assert.equal(projection.observed_at, frame.received_at);
    assert.equal(projection.buyer, null);
    assert.equal(projection.outcome, null);
    assert.equal(projection.comment_row, null);
    assert.equal(projection.projection_error, null);
    assert.equal((await prepareBatLiveFrame(frame, target)).content_hash, projection.content_hash);
  }
  assert.equal(JSON.stringify(data), original);
});

Deno.test("member-link fallback refuses ambiguous, mismatched and nonnative aliases", async () => {
  const link = 'by <a href="https://bringatrailer.com/member/example_bidder/" target="_blank">Example_Bidder</a>';
  const data: Record<string, any> = { ...frames[3].data };
  delete data.high_bidder_username;
  for (const bad of [null, {}, "", link.replace("https:", "http:"), link.replace("bringatrailer.com/", "bringatrailer.com.evil/"),
    link.replace("example_bidder/", "different/"), link.replace("example_bidder/", "example_bidder/?x=1"),
    link.replace("example_bidder/", "example_bidder/#x"), link.replace("example_bidder/", "%65xample_bidder/"),
    link.replace("https://", "https://user@"), link + link, link + " trailing", link.replace("Example_Bidder</a>", "<b>Example_Bidder</b></a>"),
    link.replace("Example_Bidder</a>", "Example&amp;Bidder</a>"), link.replace("by ", "winner "), "x".repeat(1025)]) {
    const frame = { ...frames[3], data: { ...data, high_bidder_link: bad } };
    const projection = await prepareBatLiveFrame(frame, target);
    assert.equal(projection.high_bidder, null);
    assert.equal(projection.current_bid, 33000);
    assert.equal(projection.bid_count, 16);
    assert.deepEqual(JSON.parse(projection.raw_frame_json).data, frame.data);
  }
  assert.equal((await prepareBatLiveFrame({ ...frames[3], data: { ...data, high_bidder_link: link, high_bidder_username: "Native_Typed_Alias" } }, target)).high_bidder, "Native_Typed_Alias");
  assert.equal((await prepareBatLiveFrame({ ...frames[2], data: { ...frames[2].data, high_bidder_link: link } }, target)).high_bidder, null);
});

Deno.test("intake failure keeps every frame in order; bounded overflow is an error", async () => {
  let failed = true;
  const admitted: BatLiveFrame[] = [];
  const queue = new BatLiveBuffer(async f => { if (failed) throw new Error("database unavailable"); admitted.push(...f); }, 2);
  queue.push(frames[0]); queue.push(frames[1]);
  assert.throws(() => queue.push(frames[2]), /capacity_exceeded/);
  await assert.rejects(() => queue.flush(), /database unavailable/);
  assert.equal(queue.pending, 2);
  failed = false;
  await queue.flush();
  assert.deepEqual(admitted, [frames[0], frames[1]]);
  assert.equal(queue.pending, 0);
});

Deno.test("one rejected lot retains its ordered frames without blocking another lot", async () => {
  const badId = target.id;
  const goodId = "00000000-0000-0000-0000-000000000003";
  let rejected = true;
  const admitted: BatLiveFrame[] = [];
  const failedFrames = Array.from({ length: 60 }, (_, i) => ({ ...frames[0], data: { sequence: i } }));
  const goodFrames = [frames[1], frames[4]].map(f => ({ ...f, monitored_auction_id: goodId }));
  const queue = new BatLiveBuffer(async batch => {
    assert.equal(new Set(batch.map(f => f.monitored_auction_id)).size, 1);
    assert.ok(batch.length <= 50);
    if (rejected && batch[0].monitored_auction_id === badId) throw new Error("canonical vehicle auction event missing");
    admitted.push(...batch);
  });
  failedFrames.forEach(f => queue.push(f));
  goodFrames.forEach(f => queue.push(f));
  await assert.rejects(() => queue.flush(), /canonical vehicle auction event missing/);
  assert.deepEqual(admitted, goodFrames);
  assert.equal(queue.pending, failedFrames.length);
  assert.equal(queue.statusFor(badId).pending, failedFrames.length);
  assert.match(queue.statusFor(badId).error!, /canonical vehicle auction event missing/);
  assert.deepEqual(queue.statusFor(goodId), { pending: 0, oldestReceivedAt: null, error: null });
  rejected = false;
  await queue.flush();
  assert.deepEqual(admitted, [...goodFrames, ...failedFrames]);
  assert.equal(queue.pending, 0);
  assert.equal(queue.statusFor(badId).error, null);
});

Deno.test("a collector reports admission lag and failure only on the rejected lot", () => withCollectorClock(async () => {
  const good = { ...target, id: "00000000-0000-0000-0000-000000000003", post_id: target.post_id + 1 };
  const heartbeats: any[] = [];
  const admitted: BatLiveFrame[] = [];
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
      event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
  } };
  await assert.rejects(() => collectBatLive([{ ...target }, good], {
    socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
    admit: async (batch, h) => {
      heartbeats.push(...h);
      if (batch.some(f => f.monitored_auction_id === target.id)) throw new Error("live_intake_http_500");
      admitted.push(...batch);
    },
    missed: async t => ({ comments: [], metadata: { post_id: t.post_id, current_numeric: 100, count: 1 } }),
  }, 2100), /live_intake_http_500/);
  assert.equal(admitted.filter(f => f.monitored_auction_id === good.id).length, 1);
  assert.ok(heartbeats.some(h => h.monitored_auction_id === target.id && h.pending > 0 && h.error?.includes("live_intake_http_500")));
  assert.ok(heartbeats.some(h => h.monitored_auction_id === good.id && h.connected && h.pending === 0 && h.error === null));
}));

Deno.test("arrivals during admission survive acknowledgement even when the same frame object is reused", async () => {
  let appended = false;
  const sizes: number[] = [];
  const queue = new BatLiveBuffer(async batch => {
    sizes.push(batch.length);
    if (!appended) { appended = true; queue.push(frames[0]); }
  });
  for (let i = 0; i < 50; i++) queue.push(frames[0]);
  await queue.flush();
  assert.deepEqual(sizes, [50, 1]);
  assert.equal(queue.pending, 0);
});

Deno.test("27 simultaneous lots use one bounded admission and keep arrivals during its acknowledgement", async () => {
  const lots = Array.from({ length: 27 }, (_, i) => ({ ...frames[0],
    monitored_auction_id: `00000000-0000-0000-0000-${String(i + 1).padStart(12, "0")}` }));
  const admitted: BatLiveFrame[][] = [];
  const queue = new BatLiveBuffer(async batch => {
    admitted.push([...batch]);
    if (admitted.length === 1) { queue.push(lots[0]); queue.push(lots[26]); }
  });
  lots.forEach(f => queue.push(f));
  await queue.flush();
  assert.deepEqual(admitted, [lots, [lots[0], lots[26]]]);
  assert.equal(queue.pending, 0);
});

Deno.test("a rejected mixed batch isolates its poison lot and preserves both ordered prefixes", async () => {
  const good = { ...frames[0], monitored_auction_id: "00000000-0000-0000-0000-000000000003" };
  let failed = true;
  const admitted: BatLiveFrame[] = [], requests: BatLiveFrame[][] = [];
  const queue = new BatLiveBuffer(async batch => {
    requests.push([...batch]);
    assert.ok(batch.length <= 50);
    if (failed && batch.some(f => f.monitored_auction_id === target.id)) throw new Error("poison lot");
    admitted.push(...batch);
  });
  [frames[0], good, frames[1], good].forEach(f => queue.push(f));
  await assert.rejects(() => queue.flush(), /poison lot/);
  assert.equal(new Set(requests[0].map(f => f.monitored_auction_id)).size, 2);
  assert.deepEqual(admitted, [good, good]);
  assert.equal(queue.statusFor(target.id).pending, 2);
  assert.equal(queue.statusFor(good.monitored_auction_id).error, null);
  failed = false;
  await queue.flush();
  assert.deepEqual(admitted, [good, good, frames[0], frames[1]]);
  assert.equal(queue.pending, 0);
});

Deno.test("multi-lot admissions retain the existing 50-frame ceiling", async () => {
  const inputs = Array.from({ length: 123 }, (_, i) => ({ ...frames[i % frames.length],
    monitored_auction_id: `00000000-0000-0000-0000-${String(i % 27 + 1).padStart(12, "0")}` }));
  const batches: BatLiveFrame[][] = [];
  const queue = new BatLiveBuffer(async batch => { batches.push([...batch]); });
  inputs.forEach(f => queue.push(f));
  await queue.flush();
  assert.deepEqual(batches.map(b => b.length), [50, 50, 23]);
  assert.deepEqual(batches.flat(), inputs);
});

Deno.test("runtime backoff covers all fetches; a source HTTP limit preserves internal acknowledgement", async () => {
  const fetch = globalThis.fetch, now = Date.now;
  let time = now(), calls = 0;
  Date.now = () => time;
  globalThis.fetch = async () => {
    calls++;
    if (calls === 1) {
      const error = new Error("Rate limit exceeded. Retry after 4930ms.");
      error.name = "RateLimitError"; throw error;
    }
    if (calls === 2) return new Response("{}", { status: 429, headers: { "Retry-After": "3" } });
    return Response.json({ success: true, comments: [], metadata: {} });
  };
  try {
    const io = batStreamIO("https://db.test", "test-key");
    await assert.rejects(() => io.admit([frames[0]], []), /Rate limit/);
    assert.equal(io.recoveryReadyAt!(), time + 4930);
    time += 4929;
    await assert.rejects(() => io.missed(target), /transport_backoff/);
    await assert.rejects(() => io.admit([], [{ monitored_auction_id: target.id }]), /transport_backoff/);
    assert.equal(calls, 1);
    time++;
    await assert.rejects(() => io.missed(target), /missed_comments_http_429/);
    assert.equal(io.recoveryReadyAt!(), time + 3000);
    await io.admit([frames[0]], []);
    assert.equal(calls, 3, "source HTTP backoff must not block captured data admission");
    time += 2999;
    await assert.rejects(() => io.missed(target), /transport_backoff/);
    assert.equal(calls, 3);
    time++;
    await io.missed(target);
    assert.equal(calls, 4);
  } finally { globalThis.fetch = fetch; Date.now = now; }
});

Deno.test("slow recovery stays at two reads while every lot keeps its socket subscription and truthful coverage", () => withCollectorClock(async () => {
  const targets = Array.from({ length: 8 }, (_, i) => ({ ...target,
    id: `00000000-0000-0000-0000-${String(i + 1).padStart(12, "0")}`, post_id: target.post_id + i }));
  let active = 0, peak = 0, reads = 0, pings = 0;
  const subscriptions = new Set<string>(), heartbeats: any[] = [];
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") {
      subscriptions.add(f.data.channel);
      queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    }
    if (f.event === "pusher:ping") {
      pings++; queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
    }
  } };
  await collectBatLive(targets, {
    socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
    admit: async (_frames, h) => { heartbeats.push(...h); },
    missed: async t => {
      reads++; active++; peak = Math.max(peak, active);
      await new Promise(resolve => setTimeout(resolve, 3000));
      active--;
      return { comments: [], metadata: { post_id: t.post_id, current_numeric: 100, count: 1 } };
    },
  }, 5100);
  assert.equal(subscriptions.size, 24);
  assert.equal(peak, 2);
  assert.equal(reads, 4, "unstarted catch-up reads do not begin after collector shutdown");
  assert.ok(pings >= 5);
  assert.ok(heartbeats.some(h => h.connected && h.error === "recovery_pending"));
  assert.ok(heartbeats.some(h => h.connected && h.error === null));
  assert.ok(heartbeats.filter(h => h.connected && targets.slice(4).some(t => t.id === h.monitored_auction_id))
    .every(h => h.error === "recovery_pending"));
}));

Deno.test("periodic reconciliation preserves connected coverage but reports an actual recovery failure", async () => {
  for (const failPeriodic of [false, true]) await withCollectorClock(async () => {
    const start = Date.now(), heartbeats: { elapsed: number; heartbeat: any }[] = [];
    let reads = 0;
    const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
      const f = JSON.parse(raw);
      if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
        event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
      if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
    } };
    await collectBatLive([{ ...target }], {
      socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
      admit: async (_f, h) => { heartbeats.push(...h.map(heartbeat => ({ elapsed: Date.now() - start, heartbeat }))); },
      missed: async () => {
        reads++;
        await new Promise(resolve => setTimeout(resolve, 4000));
        if (reads > 1 && failPeriodic) throw new Error("source unavailable");
        return { comments: [], metadata: { post_id: target.post_id, current_numeric: 100, count: 1 } };
      },
    }, 53000);
    assert.equal(reads, 2, "same initial and periodic source reads; no expanded polling");
    assert.ok(heartbeats.some(({ elapsed, heartbeat: h }) => elapsed < 4000 && h.connected && h.error === "recovery_pending"),
      "initial reconciliation remains unqualified until it succeeds");
    const duringPeriodic = heartbeats.filter(({ elapsed, heartbeat: h }) => elapsed >= 47000 && elapsed < 49000 && h.connected);
    assert.ok(duringPeriodic.length > 0);
    assert.ok(duringPeriodic.every(({ heartbeat: h }) => h.error === null),
      "routine reconciliation does not invent a disconnected interval");
    const afterPeriodic = heartbeats.filter(({ elapsed, heartbeat: h }) => elapsed >= 51000 && h.connected);
    assert.ok(afterPeriodic.length > 0);
    assert.ok(afterPeriodic.every(({ heartbeat: h }) => failPeriodic ? h.error?.includes("source unavailable") : h.error === null),
      "an actual failed recovery still fails coverage");
  });
});

Deno.test("a control event during recovery requires a new reconciliation before coverage qualifies", () => withCollectorClock(async () => {
  const start = Date.now(), heartbeats: { elapsed: number; heartbeat: any }[] = [];
  let reads = 0;
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
      event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
  } };
  await collectBatLive([{ ...target }], {
    socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
    admit: async (_f, h) => { heartbeats.push(...h.map(heartbeat => ({ elapsed: Date.now() - start, heartbeat }))); },
    missed: async () => {
      reads++;
      if (reads === 1) setTimeout(() => socket.onmessage({ data: JSON.stringify({ event: "comment-deleted",
        channel: `post;single;${target.post_id}`, data: { post_id: target.post_id } }) }), 1000);
      await new Promise(resolve => setTimeout(resolve, 4000));
      return { comments: [], metadata: { post_id: target.post_id, current_numeric: 100, count: 1 } };
    },
  }, 10000);
  assert.equal(reads, 2);
  const between = heartbeats.filter(({ elapsed, heartbeat: h }) => elapsed >= 5000 && elapsed < 8000 && h.connected);
  assert.ok(between.length > 0);
  assert.ok(between.every(({ heartbeat: h }) => h.error === "recovery_pending"), "the first response predates the control event");
  assert.ok(heartbeats.some(({ elapsed, heartbeat: h }) => elapsed >= 8000 && h.connected && h.error === null));
}));

Deno.test("slow historical admission cannot stop socket pings or connected coverage heartbeats", () => withCollectorClock(async () => {
  let release!: () => void;
  const slowAdmission = new Promise<void>(resolve => { release = resolve; });
  let blocked = false, connections = 0, pings = 0;
  const heartbeatsDuringAdmission: any[] = [];
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
      event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    if (f.event === "pusher:ping") { pings++; queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) })); }
  } };
  const finishAdmission = setTimeout(() => release(), 3200);
  try {
    await collectBatLive([{ ...target }], {
      socket: () => { connections++; queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
      admit: async (f, h) => {
        if (f.length) { blocked = true; await slowAdmission; blocked = false; }
        if (blocked) heartbeatsDuringAdmission.push(...h);
      },
      missed: async () => ({ comments: [], metadata: { post_id: target.post_id, current_numeric: 100, count: 1 } }),
    }, 3500);
    assert.equal(connections, 1);
    assert.ok(pings >= 4, "one-second source control continues during the blocked admission");
    assert.ok(heartbeatsDuringAdmission.filter(h => h.connected).length >= 3);
    assert.ok(heartbeatsDuringAdmission.every(h => h.error === null && h.pending > 0));
  } finally { clearTimeout(finishAdmission); release(); }
}));

Deno.test("a stalled coverage acknowledgement cannot block source capture or spawn overlapping heartbeat requests", () => withCollectorClock(async () => {
  let release!: () => void;
  const stalledHeartbeat = new Promise<void>(resolve => { release = resolve; });
  let pings = 0, connections = 0, heartbeatCallsWhileStalled = 0, stalled = true;
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
      event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    if (f.event === "pusher:ping") { pings++; queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) })); }
  } };
  const unblock = setTimeout(() => { stalled = false; release(); }, 3200);
  try {
    await collectBatLive([{ ...target }], {
      socket: () => { connections++; queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
      admit: async (_f, h) => { if (h.length && stalled) { heartbeatCallsWhileStalled++; await stalledHeartbeat; } },
      missed: async () => ({ comments: [], metadata: { post_id: target.post_id, current_numeric: 100, count: 1 } }),
    }, 3500);
    assert.equal(heartbeatCallsWhileStalled, 1);
    assert.equal(connections, 1);
    assert.ok(pings >= 4);
  } finally { clearTimeout(unblock); release(); }
}));

Deno.test("public collector subscribes all 20 closings immediately while pacing their recovery", () => withCollectorClock(async () => {
  const targets = Array.from({ length: 20 }, (_, i) => ({ ...target,
    id: `00000000-0000-0000-0000-${String(i + 1).padStart(12,"0")}`, post_id: fixture.post_id + i }));
  const subscriptions: string[] = []; const recovered = new Set<number>(); const heartbeats: any[] = [];
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") { subscriptions.push(f.data.channel);
      queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) })); }
    if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
  } };
  await collectBatLive(targets, { socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
    admit: async (_frames, h) => { heartbeats.push(...h); },
    missed: async t => { recovered.add(t.post_id); return { comments: [], metadata: { post_id: t.post_id, current_numeric: 100, count: 1 } }; } }, 21000);
  assert.equal(subscriptions.length, 60);
  assert.equal(recovered.size, 20);
  assert.equal(new Set(heartbeats.map(h => h.monitored_auction_id)).size, 20);
}));

Deno.test("cooldown retains unattempted recovery and retries the deferred lot after transport availability", () => withCollectorClock(async () => {
  const targets = Array.from({ length: 3 }, (_, i) => ({ ...target,
    id: `00000000-0000-0000-0000-${String(i + 1).padStart(12, "0")}`, post_id: target.post_id + i }));
  const calls: { id: string; at: number }[] = [], heartbeats: any[] = [];
  let readyAt = 0;
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
      event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
  } };
  await collectBatLive(targets, {
    socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
    recoveryReadyAt: () => readyAt,
    admit: async (_frames, h) => { heartbeats.push(...h); },
    missed: async t => {
      calls.push({ id: t.id, at: Date.now() });
      if (calls.length === 1) { readyAt = Date.now() + 5000; throw new Error("source HTTP429"); }
      return { comments: [], metadata: { post_id: t.post_id, current_numeric: 100, count: 1 } };
    },
  }, 8100);
  assert.equal(calls.length, 4, "three lots and exactly one rate-deferred retry");
  assert.ok(calls.slice(1).every(c => c.at >= readyAt));
  assert.ok(calls.slice(1).every((c, i) => c.at - calls[i].at >= 1000));
  assert.equal(calls[3].id, calls[0].id, "deferred lot keeps its queue entry");
  assert.ok(heartbeats.some(h => h.connected && h.monitored_auction_id === targets[1].id && h.error === "recovery_pending"));
  assert.ok(heartbeats.filter(h => h.connected).every(h => !h.error?.includes("transport_backoff")));
  assert.ok(heartbeats.some(h => h.connected && h.monitored_auction_id === targets[0].id && h.error === null));
}));

Deno.test("simultaneous captured frames and coverage share one canonical acknowledgement", async () => {
  const original = globalThis.fetch;
  const bodies: any[] = [];
  let fail = false;
  globalThis.fetch = async (_url, init) => {
    bodies.push(JSON.parse(String(init?.body)));
    return Response.json({ success: !fail });
  };
  try {
    const io = batStreamIO("https://db.test", "test-key");
    const heartbeat = { monitored_auction_id: target.id, connected: true };
    await Promise.all([io.admit([frames[0]], []), io.admit([], [heartbeat])]);
    assert.equal(bodies.length, 1);
    assert.deepEqual(bodies[0].frames, [frames[0]]);
    assert.deepEqual(bodies[0].heartbeats, [heartbeat]);
    fail = true;
    const results = await Promise.allSettled([io.admit([frames[1]], []), io.admit([], [heartbeat])]);
    assert.equal(bodies.length, 2);
    assert.ok(results.every(r => r.status === "rejected"), "neither side gets a false acknowledgement");
    fail = false;
    await io.admit([frames[1]], [heartbeat]);
    assert.equal(bodies.length, 3);
  } finally { globalThis.fetch = original; }
});

Deno.test("coalescing preserves canonical ceilings and serializes overflow without dropping requests", async () => {
  const original = globalThis.fetch;
  const bodies: any[] = [];
  let active = 0, peak = 0;
  globalThis.fetch = async (_url, init) => {
    active++; peak = Math.max(peak, active);
    bodies.push(JSON.parse(String(init?.body)));
    await Promise.resolve();
    active--;
    return Response.json({ success: true });
  };
  try {
    const io = batStreamIO("https://db.test", "test-key");
    await Promise.all([io.admit(Array(50).fill(frames[0]), []), io.admit(Array(50).fill(frames[1]), []),
      io.admit([], Array(200).fill({ monitored_auction_id: target.id }))]);
    assert.deepEqual(bodies.map(b => [b.frames.length, b.heartbeats.length]), [[50, 200], [50, 0]]);
    assert.equal(peak, 1);
    await assert.rejects(() => io.admit(Array(51).fill(frames[0]), []), /invalid_bat_live_batch/);
    await assert.rejects(() => io.admit([], Array(201).fill({})), /invalid_bat_live_batch/);
    await assert.rejects(() => io.admit([], []), /invalid_bat_live_batch/);
    assert.equal(bodies.length, 2);
  } finally { globalThis.fetch = original; }
});

Deno.test("an already stalled request cannot hold the independent admission lane", async () => {
  const original = globalThis.fetch;
  try {
    for (const firstIsCoverage of [true, false]) {
      let release!: () => void, started!: () => void, secondAcknowledged = false;
      const held = new Promise<Response>(resolve => { release = () => resolve(Response.json({ success: true })); });
      const requested = new Promise<void>(resolve => { started = resolve; });
      globalThis.fetch = async (_url, init) => {
        const body = JSON.parse(String(init?.body));
        if (Boolean(body.heartbeats.length) === firstIsCoverage) { started(); return await held; }
        return Response.json({ success: true });
      };
      const io = batStreamIO("https://db.test", "test-key");
      const first = firstIsCoverage ? io.admit([], [{}]) : io.admit([frames[0]], []);
      await requested;
      const second = (firstIsCoverage ? io.admit([frames[0]], []) : io.admit([], [{}]))
        .then(() => { secondAcknowledged = true; });
      try {
        for (let i = 0; i < 50; i++) await Promise.resolve();
        assert.equal(secondAcknowledged, true, "opposite lane acknowledges before the stalled request resolves");
      } finally { release(); await Promise.all([first, second]); }
    }
  } finally { globalThis.fetch = original; }
});

Deno.test("rejected coverage cannot keep contaminating independent captured-frame admission", async () => {
  const original = globalThis.fetch;
  const bodies: any[] = [];
  globalThis.fetch = async (_url, init) => {
    const body = JSON.parse(String(init?.body)); bodies.push(body);
    return Response.json({ success: !body.heartbeats.length }, { status: body.heartbeats.length ? 500 : 200 });
  };
  try {
    const io = batStreamIO("https://db.test", "test-key");
    const submit = () => Promise.allSettled([io.admit([frames[0]], []), io.admit([], [{ monitored_auction_id: target.id }])]);
    assert.ok((await submit()).every(r => r.status === "rejected"));
    const retry = await submit();
    assert.equal(retry[0].status, "fulfilled");
    assert.equal(retry[1].status, "rejected");
    assert.deepEqual(bodies.map(b => [b.frames.length, b.heartbeats.length]), [[1, 1], [1, 0], [0, 1]]);
  } finally { globalThis.fetch = original; }
});

Deno.test("one bid arriving by three transports with differently shaped frames is one observation key", async () => {
  const pusher = await prepareBatLiveFrame({ ...frames[0], transport: "public_pusher" }, target);
  const missed = await prepareBatLiveFrame({ ...frames[0], transport: "missed_comments", received_at: "2026-10-04T18:01:30Z",
    data: { ...frames[0].data, extra_transport_field: "x", comment: { ...frames[0].data.comment, likes: 3 } } }, target);
  const html = await prepareBatLiveFrame({ ...frames[0], transport: "direct_html", received_at: "2026-10-04T18:05:00Z",
    data: { post_id: frames[0].data.post_id, comment: frames[0].data.comment } }, target);
  assert.equal(pusher.kind, "bid");
  assert.equal(pusher.content_hash, missed.content_hash);
  assert.equal(pusher.content_hash, html.content_hash);
  assert.equal(pusher.source_identifier, missed.source_identifier);
  assert.equal(pusher.source_identifier, html.source_identifier);
  // a different bid (different comment id) still gets its own key
  const other = await prepareBatLiveFrame(frames[1], target);
  assert.notEqual(other.source_identifier, pusher.source_identifier);
});

Deno.test("transient mixed admission preserves one batch without poison fanout or later forced isolation", async () => {
  const inputs = [frames[0], { ...frames[1], monitored_auction_id: "00000000-0000-0000-0000-000000000099" }];
  let unavailable = true;
  const calls: BatLiveFrame[][] = [];
  const queue = new BatLiveBuffer(async batch => {
    calls.push([...batch]);
    if (unavailable) throw new BatLiveAdmissionError("transient", "database unavailable");
  });
  inputs.forEach(f => queue.push(f));
  await assert.rejects(() => queue.flush(), /database unavailable/);
  assert.deepEqual(calls, [inputs]);
  assert.equal(queue.pending, 2);
  unavailable = false;
  await queue.flush();
  assert.deepEqual(calls, [inputs, inputs], "a prior transient status cannot force per-lot admission");
  assert.equal(queue.pending, 0);
});

Deno.test("a live comment saved before recovery runs does not hide the older comment missed before it", () => withCollectorClock(async () => {
  const cursor = { ...target, last_comment_id: 99 }, asked: number[] = [], saved = new Set<number>();
  let reads = 0;
  const comment = (id: number) => ({ id, type: "comment", content: `c${id}`, timestamp: 1791136816 + id });
  const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
    const f = JSON.parse(raw);
    if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
      event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
    if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
  } };
  await collectBatLive([cursor], {
    socket: () => { queueMicrotask(() => {
      socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) });
      socket.onmessage({ data: JSON.stringify({ event: "comment-added", channel: `post;single;${target.post_id}`,
        data: { post_id: target.post_id, comment: comment(101) } }) });
    }); return socket; },
    admit: async frames => { for (const f of frames) if (f.event === "comment-added") saved.add(Number(f.data.comment.id)); },
    missed: async t => {
      // The first read fails, as in an outage; the next one runs after 101 is saved.
      if (++reads === 1) { await new Promise(resolve => setTimeout(resolve, 2000)); throw new Error("source unavailable"); }
      asked.push(t.last_comment_id);
      return { comments: [comment(100), comment(101)].filter(c => c.id > t.last_comment_id),
        metadata: { post_id: target.post_id, current_numeric: 100, count: 1 } };
    },
  }, 100000);
  assert.equal(asked[0], 99, "recovery asks after the last recovered comment, not the last live one");
  assert.ok(saved.has(100), "the missed comment is saved");
  assert.equal(cursor.last_comment_id, 101, "recovered comments move the cursor");
}));

// One lot whose comment 100 the intake refuses while `refuses()` holds. Workers share the stored cursor as the writer keeps it.
async function runRefusedComment(refuses: () => boolean, workers: number) {
  const asked: number[] = [], saved: number[] = [], errors = new Set<string>();
  let stored = 99, refusals = 0, requests = 0;
  const comment = (id: number) => ({ id, type: "comment", content: `c${id}`, timestamp: 1791136816 + id });
  for (let worker = 0; worker < workers; worker++) {
    const socket: any = { readyState: 1, close() { this.readyState = 3; this.onclose?.(); }, send(raw: string) {
      const f = JSON.parse(raw);
      if (f.event === "pusher:subscribe") queueMicrotask(() => this.onmessage({ data: JSON.stringify({
        event: "pusher_internal:subscription_succeeded", channel: f.data.channel, data: {} }) }));
      if (f.event === "pusher:ping") queueMicrotask(() => this.onmessage({ data: JSON.stringify({ event: "pusher:pong", data: {} }) }));
    } };
    await collectBatLive([{ ...target, last_comment_id: stored }], {
      socket: () => { queueMicrotask(() => socket.onmessage({ data: JSON.stringify({ event: "pusher:connection_established", data: {} }) })); return socket; },
      admit: async (batch, heartbeats: any[]) => {
        for (const h of heartbeats) if (h.error) errors.add(h.error);
        if (!batch.length) return;
        requests++;
        if (refuses() && batch.some(f => f.data.comment?.id === 100)) { refusals++; throw new BatLiveAdmissionError("semantic", "refused"); }
        for (const f of batch) {
          const id = Number(f.data.comment?.id || 0);
          if (id) saved.push(id);
          if (id && f.transport === "missed_comments" && !f.after_refused) stored = Math.max(stored, id);
        }
      },
      missed: async t => {
        asked.push(t.last_comment_id);
        return { comments: Array.from({ length: 70 }, (_, i) => comment(100 + i)).filter(c => c.id > t.last_comment_id),
          metadata: { post_id: target.post_id, current_numeric: 100, count: 1 } };
      },
    }, 60000);
  }
  return { asked, saved, errors, stored, refusals, requests };
}

Deno.test("a failed older comment is asked for again after newer ones commit", () => withCollectorClock(async () => {
  let refusing = true;
  const first = await runRefusedComment(() => refusing, 1);
  assert.ok(first.saved.includes(101) && first.saved.includes(169), "the newer comments commit");
  assert.ok(!first.saved.includes(100));
  assert.equal(first.stored, 99, "the stored cursor waits before the failed comment");
  assert.ok(first.asked.length > 1 && first.asked.every(id => id === 99), "each recovery asks for it again");
  assert.ok([...first.errors].some(e => e.startsWith("refused_comment:100:")), "coverage names the refused comment");
  refusing = false;
  const next = await runRefusedComment(() => refusing, 1);
  assert.equal(next.saved[0], 100, "the next recovery returns and saves the older one");
  assert.equal(next.stored, 169, "then the cursor moves past it");
}));

Deno.test("a permanently refused comment costs a bounded number of requests and never holds its lot", () => withCollectorClock(async () => {
  const run = await runRefusedComment(() => true, 3);
  assert.equal(run.stored, 99);
  assert.equal(new Set(run.saved).size, 69, "every other comment of the lot is saved");
  assert.ok(run.refusals <= run.asked.length * 7, `${run.refusals} refusals in ${run.asked.length} recoveries`);
  assert.ok(run.requests <= run.asked.length * 16, `${run.requests} requests in ${run.asked.length} recoveries`);
}));

Deno.test("a lot refused as a whole sets nothing aside and stops narrowing", async () => {
  let refusing = true, requests = 0;
  const admitted: BatLiveFrame[] = [];
  const inputs = Array.from({ length: 60 }, (_, i) => ({ ...frames[0], transport: "missed_comments" as const,
    data: { ...frames[0].data, comment: { id: 100 + i } } }));
  const queue = new BatLiveBuffer(async batch => {
    requests++;
    if (refusing) throw new BatLiveAdmissionError("semantic", "binding mismatch");
    admitted.push(...batch);
  });
  inputs.forEach(f => queue.push(f));
  await assert.rejects(() => queue.flush(), /binding mismatch/);
  requests = 0;
  await assert.rejects(() => queue.flush(), /binding mismatch/);
  assert.equal(requests, 3);
  assert.equal(queue.pending, 60);
  refusing = false;
  await queue.flush();
  assert.deepEqual(admitted, inputs, "in order, unmarked");
});

Deno.test("only a frame saved past a refused comment carries the mark to the writer", async () => {
  assert.equal((await prepareBatLiveFrame({ ...frames[0], after_refused: true }, target) as any).after_refused, true);
  assert.equal("after_refused" in await prepareBatLiveFrame(frames[0], target), false);
});
