import { decodeHtmlEntities } from "../_shared/normalizeVehicle.ts";

/**
 * A lot title from Bring a Trailer's board, which carries HTML character codes: "4&#215;4", "S&#038;S". `title` is what the
 * page shows. `identity` is the same with straight quotes, for the year, make and model parser. Every code used to become an
 * apostrophe there, so a 4×4 was stored as a "4'4" (12 open lots on 2026-12-30).
 */
export function batTitle(raw: string): { title: string; identity: string } {
  const title = decodeHtmlEntities(raw) ?? raw;
  return { title, identity: title.replace(/[\u2018\u2019\u201c\u201d\u2032\u2033]/g, "'") };
}
