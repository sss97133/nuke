import { BAT_LIVE_MODE, BAT_PUBLIC_SOCKET, BatLiveBuffer, batUrl, type BatLiveFrame, type BatLiveTarget, BatLiveAdmissionError, isTransientBatLiveAdmission } from "../_shared/batLiveEvents.ts";

import type { BatLiveDiagnostics } from "./batLive.ts";

export { BAT_LIVE_COLLECT_MODE } from "../_shared/batLiveEvents.ts";

/** Existing minute cron hands off overlapping 115-second workers. A connection
 * multiplexes EVERY eligible closing lot; p_lots never caps live subscriptions.
 * No HTML polling, model calls, private channels, cookies or source writes.
 */
/** The closing window's lower bound, from the same row the minute puller reads (live_auction_sources bat,
 * scraping_config.live_pull.stream_window.lookback_minutes; its basis is stored beside it). A lot that ended earlier
 * than that is settled by HTML reads, not the stream. Absent or malformed: no lower bound, the rule before the row. */
export function streamLookbackMinutes(scrapingConfig: any): number | null {
  const raw = scrapingConfig?.live_pull?.stream_window?.lookback_minutes;
  const text = typeof raw === "number" || typeof raw === "string" ? String(raw) : "";
  return /^\d{1,5}$/.test(text) ? Number(text) : null;
}

export async function closingBatTargets(db: any): Promise<BatLiveTarget[]> {
  const source = await db.from("live_auction_sources").select("id,scraping_config").eq("slug", "bat").single();
  if (source.error) throw new Error("bat_source_unavailable");
  const lookback = streamLookbackMinutes(source.data.scraping_config);
  let selection = db.from("monitored_auctions")
    .select("id,vehicle_id,external_auction_url,stream_state")
    .eq("source_id", source.data.id)
    .or(`is_live.eq.true,stream_state->>terminal_received_at.gte.${new Date(Date.now() - 120000).toISOString()}`)
    .lte("auction_end_time", new Date(Date.now() + 15 * 60000).toISOString());
  if (lookback !== null) selection = selection.gte("auction_end_time", new Date(Date.now() - lookback * 60000).toISOString());
  const monitors = await selection.limit(201);
  if (monitors.error || monitors.data.length > 200) throw new Error("bat_closing_coverage_unavailable_or_over_capacity");
  if (!monitors.data.length) return [];
  const parents = await db.from("vehicles").select("id,listing_url,origin_metadata")
    .in("id", monitors.data.map((m: any) => m.vehicle_id)).is("deleted_at", null);
  if (parents.error) throw new Error("bat_closing_parent_unavailable");
  return monitors.data.flatMap((m: any) => {
    const v = parents.data.find((v: any) => v.id === m.vehicle_id);
    const post = Number(v?.origin_metadata?.external_id);
    try {
      if (!v || v.origin_metadata?.source !== "bat_auctions_page" || !Number.isSafeInteger(post) || post <= 0
        || batUrl(v.listing_url) !== batUrl(m.external_auction_url)) throw new Error("binding_missing");
      return [{ id: m.id, vehicle_id: m.vehicle_id, source_url: batUrl(m.external_auction_url),
        post_id: post,
        // stream_state.last_comment_id is the newest comment by any route; recovery reads on from what it proved itself.
        // The writer sets recovered_comment_id with the lot's first saved frame, so it is absent only before the
        // writer's own change is live or on a lot from before it.
        last_comment_id: Number(m.stream_state?.recovered_comment_id ?? m.stream_state?.last_comment_id ?? 0) }];
    } catch {
      // A bad locator cannot take every good lot offline. The coverage assay
      // includes this monitor and fails because it receives no heartbeat.
      console.error(`bat_closing_binding_missing:${m.id}`);
      return [];
    }
  });
}

export interface BatStreamIO {
  admit(frames: BatLiveFrame[], heartbeats: unknown[]): Promise<void>;
  missed(target: BatLiveTarget): Promise<any>;
  recoveryReadyAt?(): number;
  started?(id: string, targets: number): void;
  finished?(state: { pendingFrames: number; queuedRecoveryAtShutdown: number; recoveryReportedErrors: number }): void;
  socket?: (url: string) => WebSocket;
}

export async function collectBatLive(targets: BatLiveTarget[], io: BatStreamIO, durationMs = 115000, sessionId = crypto.randomUUID()) {
  if (!targets.length) return;
  io.started?.(sessionId, targets.length);
  const channels = new Map<string, BatLiveTarget>();
  const acknowledged = new Set<string>();
  for (const target of targets) for (const type of ["single", "stats", "list"]) channels.set(`post;${type};${target.post_id}`, target);
  const recovery = new Set<string>();
  const recoveryQueue = new Map<string, BatLiveTarget>();
  const recoveryErrors = new Map<string,string>();
  const recoveryGeneration = new Map<string, number>();
  const tasks = new Set<Promise<void>>();
  const expiresAt = Date.now() + durationMs;
  let stopped = false, socket: WebSocket | null = null, lastServerAt = 0, lastPingAt = 0;
  let lastHeartbeatAt = 0, lastRecoveryAt = 0, lastError: string | null = null;
  let lastRecoveryStartedAt = -Infinity;
  let reconnectAt = 0;
  let admissionTask: Promise<void> | null = null;
  let heartbeatTask: Promise<void> | null = null;
  const buffer = new BatLiveBuffer(async frames => {
    await io.admit(frames, []);
    for (const f of frames) {
      const target = targets.find(t => t.id === f.monitored_auction_id)!;
      // Only recovery reads on from the last proven comment. A live one says nothing about those missed before it,
      // and one saved after a refused comment must not hide the refused one.
      if (f.event === "comment-added" && f.transport === "missed_comments" && !f.after_refused) target.last_comment_id = Math.max(target.last_comment_id, Number(f.data.comment?.id || 0));
    }
  });
  const enqueue = (target: BatLiveTarget, event: string, data: Record<string, any>, received: string, transport: BatLiveFrame["transport"]) => {
    buffer.push({ monitored_auction_id: target.id, event, data, received_at: received, transport });
  };
  const recover = async (target: BatLiveTarget) => {
    if (recovery.has(target.id) || stopped) return;
    recovery.add(target.id);
    // Snapshot request-start time prevents a late recovery response overwriting
    // newer live metadata. Native comments retain their own source timestamps.
    const requestedAt = new Date().toISOString();
    const generation = recoveryGeneration.get(target.id) ?? 0;
    try {
      const data = await io.missed(target);
      if (!Array.isArray(data.comments) || data.comments.length > 5000 || !data.metadata) throw new Error("bat_recovery_invalid_or_capped");
      for (const c of data.comments.sort((a: any, b: any) => a.id - b.id)) {
        enqueue(target, "comment-added", { post_id: target.post_id, comment: c }, new Date().toISOString(), "missed_comments");
      }
      enqueue(target, "metadata-updated", data.metadata, requestedAt, "missed_comments");
      if ((recoveryGeneration.get(target.id) ?? 0) === generation) recoveryErrors.delete(target.id);
      else if (!stopped) recoveryQueue.set(target.id, target);
    } catch (error) {
      recoveryErrors.set(target.id, `recovery:${String(error)}`.slice(0, 500));
      // Keep rate-deferred work in this bounded queue. It has not become a
      // semantic failure and need not wait for the next45-second catch-up pass.
      if (!stopped && Date.now() < expiresAt && (io.recoveryReadyAt?.() ?? 0) > Date.now())
        recoveryQueue.set(target.id, target);
    }
    finally { recovery.delete(target.id); }
  };
  const pumpRecovery = () => {
    // Subscription acknowledgements can arrive for 200 lots at once. Keep
    // catch-up reads bounded while the independent socket/admission lanes run.
    while (!stopped && Date.now() < expiresAt && Date.now() >= (io.recoveryReadyAt?.() ?? 0)
      && Date.now() - lastRecoveryStartedAt >= 1000 && recovery.size < 2 && recoveryQueue.size) {
      const target = recoveryQueue.values().next().value!;
      recoveryQueue.delete(target.id);
      lastRecoveryStartedAt = Date.now();
      const task = recover(target);
      tasks.add(task);
      void task.finally(() => { tasks.delete(task); pumpRecovery(); });
    }
  };
  const scheduleRecovery = (target: BatLiveTarget, continuityRequired = true) => {
    if (stopped || Date.now() >= expiresAt) return;
    // Initial subscription, reconnect and control events need reconciliation
    // before coverage is qualified. A periodic audit on an uninterrupted
    // subscription does not itself establish a capture gap. Preserve any real
    // recovery failure until a successful response clears it.
    if (continuityRequired) {
      recoveryErrors.set(target.id, "recovery_pending");
      recoveryGeneration.set(target.id, (recoveryGeneration.get(target.id) ?? 0) + 1);
    }
    // A read started before a reconnect/control event cannot qualify its gap.
    // The in-flight recovery queues a fresh read when its generation changed.
    if (recovery.has(target.id) || recoveryQueue.has(target.id)) return;
    recoveryQueue.set(target.id, target);
    pumpRecovery();
  };
  const connect = () => {
    acknowledged.clear();
    const connection = io.socket?.(BAT_PUBLIC_SOCKET) ?? new WebSocket(BAT_PUBLIC_SOCKET);
    socket = connection;
    lastServerAt = Date.now();
    connection.onmessage = message => {
      if (socket !== connection) return;
      try {
        lastServerAt = Date.now();
        const frame = JSON.parse(String(message.data));
        const data = typeof frame.data === "string" ? JSON.parse(frame.data) : frame.data ?? {};
        if (frame.event === "pusher:connection_established") {
          if (lastError === "public_socket_error" || lastError === "public_socket_heartbeat_missing") lastError = null;
          for (const channel of channels.keys()) connection.send(JSON.stringify({ event: "pusher:subscribe", data: { channel } }));
        } else if (frame.event === "pusher_internal:subscription_succeeded") {
          acknowledged.add(frame.channel);
          const target = channels.get(frame.channel);
          if (target && frame.channel.startsWith("post;single;")) scheduleRecovery(target);
        } else if (frame.event === "pusher:ping") connection.send(JSON.stringify({ event: "pusher:pong", data: {} }));
        else if (frame.event === "pusher:error") throw new Error(`pusher:${JSON.stringify(data)}`);
        else if (!frame.event.startsWith("pusher")) {
          const target = channels.get(frame.channel);
          if (!target) throw new Error("bat_unbound_public_channel");
          enqueue(target, frame.event, data, new Date().toISOString(), "public_pusher");
          if (["update-auction-results", "listing-ended", "comment-deleted", "listing-reactivated"].includes(frame.event)) scheduleRecovery(target);
        }
      } catch (error) {
        lastError = String(error).slice(0, 500);
        // Stop source delivery if unacknowledged capacity is exhausted; health
        // reports the gap and existing workers/recovery retain native comments.
        if (lastError.includes("capacity")) socket?.close();
      }
    };
    connection.onclose = () => { if (socket === connection) { acknowledged.clear(); reconnectAt = Date.now() + 1000; } };
    connection.onerror = () => { if (socket === connection) { lastError = "public_socket_error"; connection.close(); } };
    reconnectAt = Date.now() + 15000;
  };
  connect();
  const currentSocket = (): WebSocket | null => socket;
  try {
    while (Date.now() < expiresAt) {
      const tickStartedAt = Date.now();
      const activeSocket = currentSocket();
      if ((!activeSocket || activeSocket.readyState > 1) && Date.now() >= reconnectAt) connect();
      if (activeSocket?.readyState === 0 && Date.now() >= reconnectAt) activeSocket.close();
      if (activeSocket?.readyState === 1 && Date.now() - lastPingAt >= 1000) {
        activeSocket.send(JSON.stringify({ event: "pusher:ping", data: {} })); lastPingAt = Date.now();
      }
      if (activeSocket?.readyState === 1 && lastServerAt && Date.now() - lastServerAt > 3000) {
        lastError = "public_socket_heartbeat_missing"; activeSocket.close();
      }
      // Admission can drain thousands of historical comments. Keep the source
      // connection and coverage clock running while that independent task waits
      // for acknowledgements, preserving the existing receipt/recovery order.
      if (!admissionTask) admissionTask = buffer.flush()
        // Admission failures are retained and reported by lot in the buffer.
        .catch(() => {})
        .finally(() => { admissionTask = null; });
      if (Date.now() - lastRecoveryAt > 45000) {
        for (const target of targets) if (acknowledged.has(`post;single;${target.post_id}`)) scheduleRecovery(target, false);
        lastRecoveryAt = Date.now();
      }
      if (!heartbeatTask && Date.now() - lastHeartbeatAt >= 1000) {
        const at = new Date().toISOString();
        heartbeatTask = io.admit([], targets.map(t => {
          const status = buffer.statusFor(t.id);
          return { monitored_auction_id: t.id, session_id: sessionId, at,
            connected: ["single", "stats", "list"].every(type => acknowledged.has(`post;${type};${t.post_id}`)),
            pending: status.pending, oldest_received_at: status.oldestReceivedAt,
            error: recoveryErrors.get(t.id) || status.error || lastError };
        }))
          .then(() => { if (lastError?.startsWith("coverage:")) lastError = null; })
          .catch(error => { lastError = `coverage:${String(error)}`.slice(0, 500); })
          .finally(() => { heartbeatTask = null; });
        lastHeartbeatAt = Date.now();
      }
      pumpRecovery();
      await new Promise(resolve => setTimeout(resolve, Math.max(0, 1000 - (Date.now() - tickStartedAt))));
    }
  } finally {
    stopped = true;
    const queuedRecoveryAtShutdown = recoveryQueue.size;
    recoveryQueue.clear();
    try {
      currentSocket()?.close();
      await Promise.allSettled([...tasks]);
      if (heartbeatTask) await heartbeatTask;
      if (admissionTask) await admissionTask;
      try { await buffer.flush(); }
      finally {
        // Leave the other overlapping worker's session intact, even when this
        // worker ends with a rejected lot still waiting for admission.
        await io.admit([], targets.map(t => {
          const status = buffer.statusFor(t.id);
          return { monitored_auction_id: t.id, session_id: sessionId, at: new Date().toISOString(),
            connected: false, pending: status.pending, oldest_received_at: status.oldestReceivedAt,
            error: recoveryErrors.get(t.id) || status.error || lastError };
        }));
      }
    } finally {
      io.finished?.({ pendingFrames: buffer.pending, queuedRecoveryAtShutdown,
        recoveryReportedErrors: recoveryErrors.size });
    }
  }
}

export function batStreamIO(url: string, key: string,
  context: { requestAt?: string; authMs?: number; selectionMs?: number } = {},
  admitBatch?: (frames: BatLiveFrame[], heartbeats: unknown[], diagnostics?: BatLiveDiagnostics) => Promise<{ success: boolean }>,
): BatStreamIO {
  let retryAt = 0;
  let collectorRunId: string | undefined, nativeSequence = 0, traceIssued = 0;
  const counts: Record<string, number> = { intake_http_attempts: 0, recovery_http_attempts: 0,
    canonical_local_attempts: 0, intake_backoff_skips: 0, recovery_backoff_skips: 0, runtime_rejections: 0, http429: 0,
    failed_admission_groups: 0, ack_frame_attempts: 0, ack_heartbeat_attempts: 0 };
  const originRetryAt = new Map<string, number>();
  const recoveryUrl = "https://bringatrailer.com/wp-admin/admin-ajax.php";
  const request = async (url: string, options: RequestInit) => {
    const origin = new URL(url).origin;
    const kind = origin === new URL(recoveryUrl).origin ? "recovery" : "intake";
    if (Date.now() < Math.max(retryAt, originRetryAt.get(origin) ?? 0)) {
      counts[`${kind}_backoff_skips`]++;
      throw new Error("bat_live_transport_backoff");
    }
    counts[`${kind}_http_attempts`]++;
    let response: Response;
    // Existing JSON recovery API and canonical intake; neither is an HTML page.
    try { response = await fetch(url, options); } // guardrail-allow: raw-fetch (JSON APIs)
    catch (error) {
      // The runtime can refuse fetch before an HTTP response exists. Honor its
      // explicit delay across recovery, admission and coverage, without retries
      // inside this transport. Unacknowledged frames stay in the existing buffer.
      if (error instanceof Error && error.name === "RateLimitError") {
        counts.runtime_rejections++;
        const delay = /Retry after (\d+)ms\b/i.exec(error.message);
        retryAt = Date.now() + (delay ? Math.max(1000, Number(delay[1])) : 5000);
      }
      throw error;
    }
    if (response.status === 429) {
      counts.http429++;
      const value = response.headers.get("Retry-After");
      const until = value && /^\d+(?:\.\d+)?$/.test(value) ? Date.now() + Number(value) * 1000 : Date.parse(value ?? "");
      // A source HTTP limit must not stop acknowledgement of already captured
      // data at our own intake. Runtime fetch limits, above, cover both origins.
      originRetryAt.set(origin, Number.isFinite(until) ? Math.max(Date.now() + 1000, until) : Date.now() + 5000);
    }
    return response;
  };
  type Admission = { frames: BatLiveFrame[]; heartbeats: unknown[]; resolve: () => void; reject: (error: unknown) => void };
  const admissions: Admission[] = [];
  let admissionScheduled = false, framesSending = false, coverageSending = false, combineAdmissions = true;
  const scheduleAdmission = () => {
    if (admissionScheduled || !admissions.length) return;
    admissionScheduled = true;
    queueMicrotask(async () => {
      admissionScheduled = false;
      const group: Admission[] = [], frames: BatLiveFrame[] = [], heartbeats: unknown[] = [];
      let framesBlocked = false, coverageBlocked = false;
      for (let i = 0; i < admissions.length;) {
        const item = admissions[i];
        if ((item.frames.length > 0 && (framesSending || framesBlocked || frames.length + item.frames.length > 50))
          || (item.heartbeats.length > 0 && (coverageSending || coverageBlocked || heartbeats.length + item.heartbeats.length > 200))) {
          framesBlocked ||= item.frames.length > 0;
          coverageBlocked ||= item.heartbeats.length > 0;
          i++; continue;
        }
        admissions.splice(i, 1);
        group.push(item); frames.push(...item.frames); heartbeats.push(...item.heartbeats);
        if (!combineAdmissions) break;
      }
      if (!group.length) return;
      if (frames.length) framesSending = true;
      if (heartbeats.length) coverageSending = true;
      // Preserve the original independent in-flight lanes. A request already
      // waiting on coverage cannot hold later captured frames, or vice versa.
      scheduleAdmission();
      try {
        // Capture and coverage queued in the same turn share the existing
        // atomic RPC and acknowledgement, instead of competing HTTP requests.
        const endpoint = new URL(`${url}/functions/v1/ingest-observation`);
        endpoint.searchParams.set("native_collector", "1");
        const sequence = ++nativeSequence;
        let diagnostics: BatLiveDiagnostics | undefined;
        if (collectorRunId) {
          endpoint.searchParams.set("collector_run_id", collectorRunId);
          endpoint.searchParams.set("collector_seq", String(sequence));
          // At most12 sampled intake records per worker; gateway timings retain
          // the native-only query label for the other existing requests.
          if (traceIssued < 12 && (sequence <= 4 || sequence % 16 === 0)) {
            traceIssued++; endpoint.searchParams.set("trace_native", "1");
            diagnostics = { trace: true, collectorRunId, sequence, transport: admitBatch ? "canonical_in_process" : "edge_http" };
          }
        }
        if (admitBatch) {
          counts.canonical_local_attempts++;
          if ((await admitBatch(frames, heartbeats, diagnostics)).success !== true)
            throw new BatLiveAdmissionError("semantic", "bat_live_admission_not_acknowledged");
        } else {
          // Rollout compatibility only: core keeps its existing HTTP path until
          // the separately reviewed one-handoff change reaches production.
          const result = await request(endpoint.href, { method: "POST",
            headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
            body: JSON.stringify({ mode: BAT_LIVE_MODE, frames, heartbeats }), signal: AbortSignal.timeout(10000) });
          if (!result.ok || (await result.json()).success !== true) throw new Error(`live_intake_http_${result.status}`);
        }
        counts.ack_frame_attempts += frames.length;
        counts.ack_heartbeat_attempts += heartbeats.length;
        for (const item of group) item.resolve();
      } catch (error) {
        counts.failed_admission_groups++;
        // An invalid coverage packet must not repeatedly contaminate otherwise
        // valid source admission. After an explicit combined semantic refusal,
        // later callers retain the original independent acknowledgement paths.
        if (group.length > 1 && frames.length && heartbeats.length && error instanceof Error
          && !isTransientBatLiveAdmission(error) && (admitBatch || /^live_intake_http_(200|400|409|422|500)$/.test(error.message)))
          combineAdmissions = false;
        for (const item of group) item.reject(error);
      }
      finally {
        if (frames.length) framesSending = false;
        if (heartbeats.length) coverageSending = false;
        scheduleAdmission();
      }
    });
  };
  return {
    started: (id, targets) => {
      collectorRunId = /^[0-9a-f-]{36}$/i.test(id) ? id : undefined;
      console.info(JSON.stringify({ event: "bat_live_collector_start_v1", collector_run_id: collectorRunId,
        at: new Date().toISOString(), request_at: context.requestAt, auth_ms: context.authMs,
        target_selection_ms: context.selectionMs, targets }));
    },
    finished: state => {
      console.info(JSON.stringify({ event: "bat_live_collector_end_v1", collector_run_id: collectorRunId,
        at: new Date().toISOString(), admission_transport: admitBatch ? "canonical_in_process" : "edge_http",
        transport: counts, sampled_intakes: traceIssued,
        pending_frames: state.pendingFrames, queued_recoveries_at_shutdown: state.queuedRecoveryAtShutdown,
        recovery_reported_errors: state.recoveryReportedErrors }));
    },
    admit: async (frames, heartbeats) => {
      if ((!frames.length && !heartbeats.length) || frames.length > 50 || heartbeats.length > 200)
        throw new Error("invalid_bat_live_batch");
      await new Promise<void>((resolve, reject) => {
        admissions.push({ frames: [...frames], heartbeats: [...heartbeats], resolve, reject });
        scheduleAdmission();
      });
    },
    recoveryReadyAt: () => Math.max(retryAt, originRetryAt.get(new URL(recoveryUrl).origin) ?? 0),
    missed: async target => {
      // Public JSON read endpoint used by BaT's own reconnect handler. No HTML.
      const result = await request(recoveryUrl, { method: "POST",
        body: new URLSearchParams({ action: "bat_listing_missed_comments", listing_id: String(target.post_id), last_comment: String(target.last_comment_id) }),
        signal: AbortSignal.timeout(10000) });
      if (!result.ok) throw new Error(`missed_comments_http_${result.status}`);
      return await result.json();
    },
  };
}
