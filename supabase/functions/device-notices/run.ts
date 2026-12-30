/**
 * One run of the sender. What is due, how often it is tried and what an answer does to the queue are decided in SQL
 * (migration 20261230121500_device_notices); this only carries notices to Apple and answers back.
 */
import type { OutboundMode } from "../_shared/outbound.ts";
import { type Answer, deliver, type Env, keyFrom, keyVerdict, NO_KEY, type Notice, type Send, tryTheRoad, words } from "./apns.ts";

export type KeyState = "none" | "off" | "accepted" | "refused";
/** The queue, as the sender sees it: three functions in the database. */
export type Queue = {
  claim: (limit: number) => Promise<Notice[]>;
  answer: (id: string, said: Answer) => Promise<string>;
  ran: (key: KeyState | null, appleAnswered: boolean, said: string | null) => Promise<void>;
};
export type Io = { env: Env; mode: OutboundMode; send: Send; now: () => number; sleep: (ms: number) => Promise<void> };
export type Report = { key: KeyState | null; says: string; sent: number; refused: number; later: number; apple: string | null };

const BATCH = 50;
const AT_ONCE = 10;
const BUDGET_MS = 40_000;

const SAYS: Record<KeyState, string> = {
  none: NO_KEY,
  off: "OUTBOUND_MODE is off, so nothing was sent. Each phone collects its own notices.",
  accepted: "Apple takes the notices.",
  refused: "The Apple key does not work. Each phone collects its own notices until it does.",
};

/** Apple has the notice by now, so an answer that is not written down could show it twice: it is written again if the first try fails. */
async function record(queue: Queue, io: Io, id: string, said: Answer): Promise<string> {
  for (let attempt = 1;; attempt++) {
    try {
      return await queue.answer(id, said);
    } catch (e) {
      if (attempt === 4) throw e;
      await io.sleep(250 * 2 ** attempt);
    }
  }
}

export async function run(queue: Queue, io: Io, check: boolean): Promise<Report> {
  const report: Report = { key: null, says: "", sent: 0, refused: 0, later: 0, apple: null };
  let answered = false;
  let accepted = false;
  let refused = false;
  const done = async (key: KeyState | null): Promise<Report> => {
    await queue.ran(key, answered, report.apple);
    return { ...report, key, says: key ? SAYS[key] : "Nothing yet shows whether Apple takes the key." };
  };
  const heard = (a: Answer, environment: Notice["environment"]) => {
    if (a.status > 0) answered = true;
    if (a.status !== 200) report.apple = words(a);
    const verdict = keyVerdict(a, environment);
    if (verdict === "refused") refused = true;
    if (verdict === "accepted") accepted = true;
  };

  if (io.mode === "off") return done("off");
  const key = await keyFrom(io.env);
  if (key.state === "broken") {
    report.apple = key.said;
    return done("refused");
  }
  if (key.state === "none") {
    if (check) heard(await tryTheRoad(io.send, null), "production");
    return done("none");
  }

  const started = io.now();
  while (!refused && io.now() - started < BUDGET_MS) {
    const due = await queue.claim(BATCH);
    for (let i = 0; i < due.length && !refused; i += AT_ONCE) {
      const bearer = await key.bearer(io.now());
      await Promise.all(due.slice(i, i + AT_ONCE).map(async (notice) => {
        const said = await deliver(io.send, notice, bearer);
        heard(said, notice.environment);
        const outcome = await record(queue, io, notice.id, said);
        if (outcome === "sent" || outcome === "refused" || outcome === "later") report[outcome]++;
      }));
    }
    if (due.length < BATCH) break;
  }
  if (check && !accepted && !refused) {
    const said = await tryTheRoad(io.send, await key.bearer(io.now()));
    heard(said, "production");
    // The expected answer to a token nobody has. It is no complaint.
    if (said.status === 400 && said.reason === "BadDeviceToken") report.apple = null;
  }
  return done(refused ? "refused" : accepted ? "accepted" : null);
}
