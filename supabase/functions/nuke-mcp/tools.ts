// The tools of https://nuke.ag/mcp. Six look up public records and need no sign-in (the advisor's own, unchanged). Four
// work on the signed-in person's own cars. One tool does one thing, every tool listed works for whoever signs in, and
// whose cars they are comes from the login, never from an argument.
import { ADVISOR_TOOLS } from "../mcp-connector/advisor/tools.ts";
import { ADD_MY_CAR, MY_CAR_TOOLS, MY_GARAGE } from "../mcp-connector/myCars.ts";

export const ADD_CAR_FACT = "add_car_fact";
export const ADD_CAR_PHOTOS = "add_car_photos";
export const FACT_KINDS = ["condition", "specification", "work_record", "comment"] as const;
export const MAX_PHOTOS = 20;

export interface Tool {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
  outputSchema?: Record<string, unknown>;
  annotations: { title: string; readOnlyHint: boolean; destructiveHint: boolean; openWorldHint: boolean };
}

const carTools: Record<string, string> = {
  [MY_GARAGE]:
    "List the signed-in person's own cars on Nuke, newest first: vehicle_id, year, make, model, VIN, whether the page is public, " +
    "how many of their photos are on it, and add_photos_page, the link where they add photos from their phone. add_car_fact and add_car_photos need a vehicle_id from here. An empty list means they have not added a car yet.",
};

const ownCar: Tool[] = [
  ...MY_CAR_TOOLS.map((t) => ({ ...t, title: t.annotations.title, description: carTools[t.name] ?? t.description })),
  {
    name: ADD_CAR_FACT,
    title: "Add a Fact to My Car",
    description:
      "File one thing the signed-in person said about a car of theirs: its condition, its equipment, work done on it, or a note. " +
      "Use their words; do not add, guess or correct anything. It is kept with their account as the source and replaces nothing. " +
      "Only works on a car from my_garage.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["vehicle_id", "kind", "text"],
      properties: {
        vehicle_id: { type: "string", format: "uuid", description: "A vehicle_id from my_garage." },
        kind: { type: "string", enum: [...FACT_KINDS], description: "condition, specification (equipment and numbers), work_record (work done), or comment." },
        text: { type: "string", minLength: 3, maxLength: 4000, description: "What they said, in their words." },
        happened_on: { type: "string", description: "When it was true or the work was done, only as exactly as they said it: YYYY-MM-DD, YYYY-MM or YYYY. Leave out when they did not say." },
      },
    },
    annotations: { title: "Add a Fact to My Car", readOnlyHint: false, destructiveHint: false, openWorldHint: false },
  },
  {
    name: ADD_CAR_PHOTOS,
    title: "Add Photos to My Car",
    description:
      `Add up to ${MAX_PHOTOS} photos that are already on the web to a car of the signed-in person's. Each address must open the picture itself, without a login. ` +
      "For photos on their phone or in this chat, give them the car's add_photos_page link from my_garage instead; never send them to another site to get an address. " +
      "Nothing already on the car is replaced. Only works on a car from my_garage.",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["vehicle_id", "photos"],
      properties: {
        vehicle_id: { type: "string", format: "uuid", description: "A vehicle_id from my_garage." },
        photos: {
          type: "array",
          minItems: 1,
          maxItems: MAX_PHOTOS,
          items: {
            type: "object",
            additionalProperties: false,
            required: ["url"],
            properties: {
              url: { type: "string", description: "https address of the picture." },
              caption: { type: "string", maxLength: 500, description: "What the person said about it." },
              taken_at: { type: "string", description: "When it was taken, ISO 8601. Leave out when unknown." },
            },
          },
        },
      },
    },
    annotations: { title: "Add Photos to My Car", readOnlyHint: false, destructiveHint: false, openWorldHint: true },
  },
];

export const TOOLS: Tool[] = [...ADVISOR_TOOLS, ...ownCar];
/** Needs a login. Everything else on the list is a public record. */
export const SIGN_IN = new Set(ownCar.map((t) => t.name));
/** Needs a login that may add things. */
export const WRITES = new Set([ADD_MY_CAR, ADD_CAR_FACT, ADD_CAR_PHOTOS]);

export const SERVER_INFO = { name: "nuke", title: "Nuke", version: "2.0.0" };
export const INSTRUCTIONS =
  "Nuke keeps records of collector cars. find_asset, get_asset, get_comps, value_asset, evaluate_listing and budget_options answer from public " +
  "records without a sign-in. Given one of the person's own cars that is private, value_asset and get_comps answer with sales of others like it. my_garage, add_my_car, add_car_fact and add_car_photos work on the signed-in person's own cars. " +
  "Photos on their phone go on through the car's add_photos_page link. Nothing here deletes a car. " +
  "Give each price with its date and source. An asking price, or a high bid that did not meet reserve, is not a sale. " +
  "When a value is not recorded, say so.";
