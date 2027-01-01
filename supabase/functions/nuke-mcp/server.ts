// The MCP server behind https://nuke.ag/mcp: one JSON-RPC request in, one answer out (Streamable HTTP, no stream kept open).
//
// Everyone is shown the same list. A tool that needs a login answers 401 with the address of the sign-in, which is what
// makes an assistant offer it; the public tools answer without one. No tool here answers administrators only, and a
// login that is an administrator's gets what any person's gets.
import { handleAdvisorJsonRpc } from "../mcp-connector/advisor/protocol.ts";
import { checkAdvisorRateLimit } from "../mcp-connector/advisor/mod.ts";
import { ADVISOR_TOOL_NAMES } from "../mcp-connector/advisor/tools.ts";
import { ADD_MY_CAR, callMyCars, MY_GARAGE } from "../mcp-connector/myCars.ts";
import type { CallerContext } from "../mcp-connector/ownerStatements.ts";
import { scopeAllowsWriteTier } from "../_shared/scopeGrammar.ts";
import { type CarDeps, callOwnCar, fail } from "./ownCars.ts";
import { INSTRUCTIONS, SERVER_INFO, SIGN_IN, TOOLS, WRITES } from "./tools.ts";

export interface Login {
  ok: boolean;
  status?: number;
  error?: string;
  caller?: CallerContext;
}
export interface ServerDeps extends CarDeps {
  /** Checks the credential the request carries. `asked` names the call on its usage row. */
  login: (req: Request, asked: string) => Promise<Login>;
  /** How the call ended, for the usage row the login opened. */
  note: (req: Request, outcome: "done" | "failed") => void;
}

const PROTOCOLS = ["2025-06-18", "2025-03-26"];
const SIGN_IN_AT = 'Bearer realm="nuke", resource_metadata="https://nuke.ag/.well-known/oauth-protected-resource/mcp"';
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-api-key, content-type, mcp-session-id, mcp-protocol-version",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "www-authenticate",
};
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

type Id = string | number | null;
interface Ask { jsonrpc?: unknown; id?: Id; method?: unknown; params?: { name?: unknown; arguments?: unknown; protocolVersion?: unknown } }

export function createServer(deps: ServerDeps): (req: Request) => Promise<Response> {
  return async (req) => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    // This server sends nothing on its own, so there is no stream to open: the transport's answer for that is 405.
    if (req.method !== "POST") return new Response(null, { status: 405, headers: { ...CORS, Allow: "POST, OPTIONS" } });
    let ask: Ask;
    try {
      ask = await req.json();
    } catch {
      return answer(req, 400, { jsonrpc: "2.0", id: null, error: { code: -32700, message: "The request is not JSON" } });
    }
    if (!ask || typeof ask !== "object" || Array.isArray(ask) || typeof ask.method !== "string") {
      return answer(req, 400, { jsonrpc: "2.0", id: null, error: { code: -32600, message: "Send one JSON-RPC request per POST" } });
    }
    const id = ask.id ?? null;
    const result = (r: unknown) => answer(req, 200, { jsonrpc: "2.0", id, result: r });
    const error = (status: number, code: number, message: string, headers: Record<string, string> = {}) =>
      answer(req, status, { jsonrpc: "2.0", id, error: { code, message } }, headers);

    const rate = checkAdvisorRateLimit(req);
    if (!rate.ok) return error(429, -32000, "Too many requests. Wait a minute and try again.", { "Retry-After": String(rate.retryAfterSec) });

    const name = ask.params?.name;
    const tool = ask.method === "tools/call" ? TOOLS.find((t) => t.name === name) : undefined;

    // A login that was sent is always checked, so an ended one is renewed now and not at the first private call.
    let caller: CallerContext | undefined;
    if (req.headers.get("Authorization") || req.headers.get("X-API-Key")) {
      const login = await deps.login(req, tool ? tool.name : ask.method === "tools/call" ? "unknown_tool" : ask.method);
      if (!login.ok) {
        const status = login.status ?? 401;
        return error(status, -32000, login.error ?? "Sign in again", status === 401 ? { "WWW-Authenticate": `${SIGN_IN_AT}, error="invalid_token"` } : {});
      }
      caller = login.caller;
    }

    if (ask.id === undefined) return new Response(null, { status: 202, headers: CORS }); // a notification
    switch (ask.method) {
      case "initialize": {
        const wanted = String(ask.params?.protocolVersion ?? "");
        return result({
          protocolVersion: PROTOCOLS.includes(wanted) ? wanted : PROTOCOLS[0],
          capabilities: { tools: { listChanged: false } },
          serverInfo: SERVER_INFO,
          instructions: INSTRUCTIONS,
        });
      }
      case "ping":
        return result({});
      case "tools/list":
        return result({ tools: TOOLS });
      case "tools/call":
        break;
      default:
        return error(200, -32601, `Nuke does not answer ${ask.method}`);
    }

    if (!tool) return error(200, -32602, `There is no tool "${String(name)}". The tools are ${TOOLS.map((t) => t.name).join(", ")}.`);
    const given = ask.params?.arguments ?? {};
    if (typeof given !== "object" || given === null || Array.isArray(given)) return error(200, -32602, "arguments must be an object");
    const args = given as Record<string, unknown>;

    if (ADVISOR_TOOL_NAMES.has(tool.name)) {
      // Always the public scope: what a visitor may read, whoever asks.
      // The person's own private car is not in it, so its year, make and model are asked about instead of the car.
      const mine = tool.name === "value_asset" || tool.name === "get_comps" ? await ownPrivateCar(args.asset_id, caller, deps) : null;
      const call = mine ? { name: "get_comps", arguments: { year: mine.year, make: mine.make, model: mine.model, limit: args.limit ?? 15 } } : { name: tool.name, arguments: args };
      const said = await handleAdvisorJsonRpc({ jsonrpc: "2.0", id: id ?? 0, method: "tools/call", params: call }, { publicCaller: true });
      const r = said?.result as { isError?: boolean; content?: Array<{ type: string; text: string }> } | undefined;
      if (mine && r && !r.isError) {
        r.content = [{ type: "text", text: `Their ${mine.year} ${mine.make} ${mine.model} is a private page, so it has no value of its own here. These are public sales of others like it; say so, and do not call it an appraisal of their car.` }, ...(r.content ?? [])];
      }
      deps.note(req, said?.error || r?.isError ? "failed" : "done");
      return said?.error ? error(200, said.error.code, said.error.message) : result(r);
    }

    if (SIGN_IN.has(tool.name) && !(caller?.userId && UUID.test(caller.userId))) {
      if (!caller) return error(401, -32000, `Sign in to Nuke to use ${tool.title}.`, { "WWW-Authenticate": SIGN_IN_AT });
      deps.note(req, "failed");
      return error(403, -32003, `${tool.title} needs a person's sign-in; this key belongs to no person.`);
    }
    if (WRITES.has(tool.name) && !scopeAllowsWriteTier(caller!.scopes ?? [], "observations")) {
      deps.note(req, "failed");
      return error(403, -32003, `${tool.title} needs permission to add to your cars.`, {
        "WWW-Authenticate": `${SIGN_IN_AT}, error="insufficient_scope", scope="read write:observations mcp:tools"`,
      });
    }
    let said;
    try {
      said = tool.name === MY_GARAGE || tool.name === ADD_MY_CAR
        ? await callMyCars(tool.name, args, caller, deps.rpc)
        : await callOwnCar(tool.name, args, caller!, deps);
    } catch (e) {
      console.error(`[nuke-mcp] ${tool.name}: ${e instanceof Error ? e.message : e}`);
      said = fail(`${tool.title} did not finish. Check my_garage before trying again.`);
    }
    deps.note(req, said.isError ? "failed" : "done");
    return result(said);
  };
}

/** The car an id names when it is the signed-in person's own and its page is private. */
async function ownPrivateCar(id: unknown, caller: CallerContext | undefined, deps: ServerDeps) {
  if (typeof id !== "string" || !UUID.test(id) || !(caller?.userId && UUID.test(caller.userId))) return null;
  const { data } = await deps.rpc("my_cars_for", { p_user: caller.userId });
  const cars = (data as { cars?: Array<{ vehicle_id: string; year: number | null; make: string | null; model: string | null; public_page?: boolean }> } | null)?.cars;
  const car = cars?.find((c) => c.vehicle_id === id.toLowerCase());
  return car && car.public_page === false && car.year && car.make && car.model ? car : null;
}

/** A person's own answers and every refusal stay out of shared caches. */
function answer(req: Request, status: number, body: unknown, headers: Record<string, string> = {}): Response {
  const stream = status === 200 && (req.headers.get("Accept") ?? "").includes("text/event-stream");
  return new Response(stream ? `event: message\ndata: ${JSON.stringify(body)}\n\n` : JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": stream ? "text/event-stream" : "application/json", "Cache-Control": "no-store", ...headers },
  });
}
