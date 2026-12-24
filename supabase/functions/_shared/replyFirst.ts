// Answer first, work after: a caller that sends {"background": true} gets 202 at once and the work runs on in
// EdgeRuntime.waitUntil. pg_net sends nothing new until the slowest request in its batch answers, so one 100 s answer
// held back every other scheduled call. Without the flag nothing changes: the caller waits for the real answer.
//
// After the 202 nobody reads the work's own answer, so a failed one (thrown, non-2xx, or success:false) is logged
// under one fixed marker. The run's extraction_runs row is opened by the caller of this and closed by the work.

declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void } | undefined;

export const BACKGROUND_FAILED = "[background-run] failed after 202";

/** Only the literal true opts in. */
export function wantsBackground(body: unknown): boolean {
  return typeof body === "object" && body !== null && (body as { background?: unknown }).background === true;
}

/** Why this answer counts as a failure, or null when it is a success. */
export async function answerFailure(answer: Response): Promise<string | null> {
  const said = await answer.json().catch(() => null) as { success?: unknown; error?: unknown } | null;
  if (answer.ok && said?.success !== false) return null;
  return `HTTP ${answer.status}: ${typeof said?.error === "string" ? said.error : JSON.stringify(said)}`.slice(0, 500);
}

/** 202 now, `work` after. Where the runtime cannot keep work alive after an answer, the caller gets the work's answer. */
export async function replyFirst(
  name: string,
  work: () => Promise<Response>,
  accepted: Record<string, unknown>,
  headers: Record<string, string>,
): Promise<Response> {
  if (typeof EdgeRuntime === "undefined" || !EdgeRuntime?.waitUntil) return await work();
  EdgeRuntime.waitUntil((async () => {
    try {
      const failure = await answerFailure(await work());
      if (failure) console.error(BACKGROUND_FAILED, name, failure);
    } catch (error) {
      console.error(BACKGROUND_FAILED, name, error instanceof Error ? error.message : String(error));
    }
  })());
  return new Response(JSON.stringify({ success: true, accepted: true, background: true, ...accepted }), {
    status: 202, headers: { ...headers, "Content-Type": "application/json" },
  });
}
