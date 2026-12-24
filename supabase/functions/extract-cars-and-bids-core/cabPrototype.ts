import { type CabDepth, textOf } from "./cabPage.ts";

// In a yearless, manufacturer-built conversion the date attached to
// “donor vehicle” describes the chassis. Keep it with the source statement.
// No model year or VIN for the finished prototype is inferred here.
export function cabPrototype(html: string, depth: CabDepth) {
  const title = [...html.matchAll(/<h1\b[^>]*>([^<]+)<\/h1>/gi)];
  const fields = new Map<string, string>();
  for (const [, label, value] of html.matchAll(/<dt>(VIN|Year|Make|Model|Title Status)<\/dt>\s*<dd[^>]*>([\s\S]*?)<\/dd>/gi)) {
    const key = label.toLowerCase();
    if (fields.has(key)) return null;
    fields.set(key, textOf(value.replace(/<button\b[\s\S]*?<\/button>/gi, "")));
  }
  const heading = title.length === 1 ? textOf(title[0][1]) : "";
  const make = fields.get("make"), model = fields.get("model"), vin = fields.get("vin");
  if (depth.outcome !== "sold" || !depth.buyer || depth.postAuctionSale ||
      !make || !model || !vin || !/^[A-HJ-NPR-Z0-9]{17}$/.test(vin) ||
      fields.has("year") || fields.get("title status") !== "Bill of Sale" ||
      !heading.startsWith(make + " " + model + " ") || !/\bconcept\b/i.test(heading) ||
      /\b(?:19|20)\d\d\b/.test(heading) || [...html.matchAll(/<h1\b/gi)].length !== 1) return null;
  const section = (key: string) => {
    const matching = depth.sections.filter(s => s.key === key);
    return matching.length === 1 ? matching[0].text : "";
  };
  const ownership = section("ownership_history");
  const donor = /\busing a ((?:19|20)\d\d) ([^.,;]{1,60}) donor vehicle\b/.exec(ownership);
  if (!donor || donor[2] !== make + " " + model || ownership.match(/\bdonor vehicle\b/gi)?.length !== 1 ||
      !section("highlights").includes("non-registerable manufacturer prototype") ||
      !section("seller_notes").includes("manufacturer concept prototype sold strictly on a Bill of Sale")) return null;
  return { title: heading, make, model, listing_vin: vin, donor_year: Number(donor[1]), donor_statement: donor[0] };
}
