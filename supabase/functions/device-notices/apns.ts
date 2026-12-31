/**
 * Apple's push service: the key, the signed token, one request and what the answer means. No database, and nothing kept but a signature.
 * The only file that may name Apple's push hosts (scripts/guardrails/check-outbound-gate.mjs).
 *
 *   Key      a team-scoped APNs key from the Apple developer account, for Production: it serves TestFlight and the App Store, for
 *            both apps. APNS_KEY_P8 is the whole file, APNS_KEY_ID its ten characters. APNS_TEAM_ID only if the team ever changes.
 *   Token    a JWT signed ES256. Apple wants a new one at most every 20 and at least every 60 minutes, so its time is the last half
 *            hour: every run inside that half hour states the same one, whichever worker it lands on.
 *   Name     apns-collapse-id is the notice's id. On the phone it is the notification's identifier, the same one the app gives the
 *            notice when it posts it itself, so the two layers cannot show one notice twice.
 *
 * https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns
 * https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns
 */
export type Env = (name: string) => string | undefined;
export type Send = (url: string, init: RequestInit) => Promise<Response>;

/** A row of device_notice_claim. */
export type Notice = {
  id: string; app: string; token: string; environment: "production" | "sandbox"; title: string; body: string;
  request_id: string | null; notification_id: string | null; expires_at: string;
};
/** What Apple said. Status 0: it did not answer, and reason says how. */
export type Answer = { status: number; reason: string | null };
export type Key = { state: "none" } | { state: "broken"; said: string } | { state: "ready"; bearer: (now: number) => Promise<string> };

const HOST = { production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com" };
/** The team both apps are signed by, as in their project files. */
const TEAM = "JZ28MFU3VB";
const HALF_HOUR = 1800;
export const NO_KEY = "No Apple key is set (APNS_KEY_P8, APNS_KEY_ID), so nothing was sent. Each phone collects its own notices.";

const base64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
const encoded = (value: unknown) => base64url(new TextEncoder().encode(JSON.stringify(value)));

/** The key as it was set. It never says what it holds, only what is wrong with it. */
export async function keyFrom(env: Env): Promise<Key> {
  const file = env("APNS_KEY_P8")?.trim();
  const id = env("APNS_KEY_ID")?.trim();
  if (!file && !id) return { state: "none" };
  if (!file || !id) return { state: "broken", said: `${file ? "APNS_KEY_ID" : "APNS_KEY_P8"} is not set` };
  let key: CryptoKey;
  try {
    // A secret pasted in one line arrives with its line breaks written out, or in quotes.
    const der = atob(file.replaceAll("\\n", "\n").replace(/-----[A-Z ]+-----/g, "").replace(/[\s"']/g, ""));
    key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(der, (c) => c.charCodeAt(0)), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  } catch {
    return { state: "broken", said: "APNS_KEY_P8 is not the whole .p8 file" };
  }
  const team = env("APNS_TEAM_ID")?.trim() || TEAM;
  let last: { iat: number; token: string } | undefined;
  return {
    state: "ready",
    bearer: async (now) => {
      const iat = Math.floor(now / 1000 / HALF_HOUR) * HALF_HOUR;
      if (last?.iat !== iat) {
        const said = `${encoded({ alg: "ES256", kid: id })}.${encoded({ iss: team, iat })}`;
        const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(said));
        last = { iat, token: `${said}.${base64url(new Uint8Array(signature))}` };
      }
      return last.token;
    },
  };
}

/** One notice as Apple wants it. The phone reads `notice` to open the right screen; `thread-id` keeps one conversation together. */
export function pushRequest(n: Notice, bearer: string): { url: string; init: RequestInit } {
  return {
    url: `${HOST[n.environment]}/3/device/${n.token}`,
    init: {
      method: "POST",
      headers: {
        "authorization": `bearer ${bearer}`,
        "apns-topic": n.app,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "apns-expiration": String(Math.floor(Date.parse(n.expires_at) / 1000)),
        "apns-collapse-id": n.id,
      },
      body: JSON.stringify({
        aps: { alert: { title: n.title, body: n.body }, sound: "default", "thread-id": n.request_id ?? n.notification_id },
        notice: { id: n.id, request_id: n.request_id, notification_id: n.notification_id },
      }),
    },
  };
}

async function ask(send: Send, url: string, init: RequestInit): Promise<Answer> {
  try {
    const answer = await send(url, { ...init, signal: AbortSignal.timeout(10_000) });
    const words = await answer.text();
    if (answer.status === 200) return { status: 200, reason: null };
    let reason: unknown;
    try {
      reason = JSON.parse(words)?.reason;
    } catch { /* a proxy's page, not Apple's answer: the status is all there is */ }
    return { status: answer.status, reason: typeof reason === "string" ? reason : null };
  } catch (e) {
    return { status: 0, reason: `no answer (${e instanceof Error ? e.name : "unknown"})` };
  }
}

export const deliver = (send: Send, n: Notice, bearer: string): Promise<Answer> => {
  const { url, init } = pushRequest(n, bearer);
  return ask(send, url, init);
};

/** Asks about a token no phone has, so nothing can be shown. 403 MissingProviderToken without a key, 400 BadDeviceToken with a good one. */
export const tryTheRoad = (send: Send, bearer: string | null): Promise<Answer> =>
  ask(send, `${HOST.production}/3/device/${"0".repeat(64)}`, {
    method: "POST",
    headers: { "apns-topic": "ag.nuke.capture", "apns-push-type": "alert", ...(bearer ? { "authorization": `bearer ${bearer}` } : {}) },
    body: "{}",
  });

/**
 * What an answer to a signed request says about the key. Apple reads the key before anything else, so any other complaint accepts it. A
 * broken or busy server says nothing about it, nor does a sandbox phone that a key for TestFlight and the App Store is right to refuse.
 */
export function keyVerdict(a: Answer, environment: Notice["environment"]): "accepted" | "refused" | null {
  if (a.status === 0 || a.status >= 500) return null;
  if (a.status === 403 && a.reason === "BadEnvironmentKeyIdInToken" && environment === "sandbox") return null;
  if (a.status === 403 || (a.status === 400 && (a.reason === "TopicDisallowed" || a.reason === "BadTopic"))) return "refused";
  return "accepted";
}

export const words = (a: Answer): string => [a.status || null, a.reason].filter(Boolean).join(" ");
