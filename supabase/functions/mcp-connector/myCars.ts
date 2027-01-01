// my_garage and add_my_car: the two things a person's own assistant needs before it can file anything, which cars are theirs
// and a way to start one. The account comes from the credential, never from an argument. The rules are the database's:
// my_cars_for reads account_own_cars, start_my_vehicle_for runs start_my_vehicle as the person (migration 20270101181700).
import { callerUserId } from "./callerRelay.ts";
import type { CallerContext, Rpc } from "./ownerStatements.ts";

export const MY_GARAGE = "my_garage";
export const ADD_MY_CAR = "add_my_car";

export const MY_CAR_TOOLS = [
  {
    name: MY_GARAGE,
    annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false, title: "My Cars" },
    description:
      "List the signed-in person's own cars on Nuke, newest first: vehicle_id, year, make, model, VIN, whether the page is " +
      "public, and how many of their photos are on it. Call this first: submit_observation and ingest_photos need a vehicle_id. " +
      "An empty list means they have not added a car yet; ask which car is theirs, then use add_my_car.",
    inputSchema: { type: "object", additionalProperties: false, properties: {} },
  },
  {
    name: ADD_MY_CAR,
    annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false, title: "Add My Car" },
    description:
      "Start a private page for a car the signed-in person says is theirs. Call it only after they have said so, never for a car " +
      "they are only asking about. `car` is one line with year, make and model, such as '1978 Ford Bronco', or a 17-character " +
      "VIN Nuke already holds. The same line twice is the same car. Returns a status and, when there is one, the vehicle_id.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["car"],
      properties: { car: { type: "string", minLength: 3, maxLength: 120, description: "Year, make and model on one line, or a VIN." } },
    },
  },
];

type ToolResult = { content: Array<{ type: "text"; text: string }>; isError?: boolean };
const ok = (data: unknown): ToolResult => ({ content: [{ type: "text", text: JSON.stringify(data, null, 2) }] });
const err = (msg: string): ToolResult => ({ content: [{ type: "text", text: JSON.stringify({ error: msg }) }], isError: true });

/** What the assistant does next, for each answer start_my_vehicle gives. */
const NEXT: Record<string, string> = {
  started: "The page is started and private. Give them add_photos_page, the link where they add photos from their phone, and ask what they know about its condition and history.",
  yours: "This car was already theirs. Use its vehicle_id.",
  on_record: "Nuke holds this car but not as theirs. Nothing was changed; do not file anything on it as the owner.",
  vin_not_found: "Nuke does not hold this VIN. Ask for year, make and model and send those.",
  needs_year: "Ask for the year and send year, make and model together.",
  needs_make: "The make was not recognised. Ask for it and send year, make and model together.",
  needs_model: "Ask for the model and send year, make and model together.",
  unreadable: "Send year, make and model on one line.",
  too_many: "Five cars were started in the last hour. Nothing was added; try this one again later.",
  no_profile: "Their Nuke account is not finished. Ask them to open nuke.ag once, then try again.",
};

/** Where the person adds photos from their phone: no chat app hands a photo in the chat to a connector someone added by address. */
export const addPhotosPage = (vehicleId: string) => `https://nuke.ag/capture?car=${vehicleId}`;

export async function callMyCars(tool: string, args: Record<string, unknown>, caller: CallerContext | undefined, rpc: Rpc): Promise<ToolResult> {
  const person = callerUserId(caller);
  if (!person) return err("Sign-in required: this tool works only for a signed-in person. Reconnect the Nuke connector and try again.");
  if (tool === MY_GARAGE) {
    const { data, error } = await rpc("my_cars_for", { p_user: person });
    if (error) return err("Their cars could not be read. Try again.");
    const garage = data as { cars?: Array<Record<string, unknown>> } | null;
    return ok(Array.isArray(garage?.cars) ? { ...garage, cars: garage.cars.map((c) => ({ ...c, add_photos_page: addPhotosPage(String(c.vehicle_id)) })) } : data);
  }
  const car = typeof args.car === "string" ? args.car.trim() : "";
  if (car.length < 3 || car.length > 120) return err("car must be one line of 3 to 120 characters: year, make and model, or a VIN");
  const { data, error } = await rpc("start_my_vehicle_for", { p_user: person, p_text: car });
  if (error) return err("The car could not be added. Nothing was written; try again.");
  const status = String((data as { status?: unknown } | null)?.status ?? "");
  const made = data as { vehicle_id?: unknown } & Record<string, unknown>;
  const theirs = (status === "started" || status === "yours") && typeof made.vehicle_id === "string";
  return ok({ ...made, ...(theirs ? { add_photos_page: addPhotosPage(String(made.vehicle_id)) } : {}), ...(NEXT[status] ? { next: NEXT[status] } : {}) });
}
