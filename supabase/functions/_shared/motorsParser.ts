/**
 * Detail pages of dealers on the WordPress "Motors" theme (GMTV Garage), read from the labelled spec table.
 *
 * The page carries no schema.org vehicle. What it states, in document order: a title, one <h1>, a "Sold" badge when the
 * car is sold, a gallery of upload links, a "Vehicle overview" text, an optional "$" amount, and a two-column table
 * (Body, Make, Model, Mileage, Engine, Year, Exterior Color, Interior Color, VIN). Then a carousel of other cars, whose
 * badges and amounts must never be read as this car's. So everything but the gallery is read between the <h1> and the
 * spec table, and never inside a link.
 */
import { parse } from "https://esm.sh/parse5@7.3.0";

export const MOTORS_PARSER = "dealer_motors_v1";

const LABELS: Record<string, string> = {
  body: "body", make: "make", model: "model", mileage: "mileage", engine: "engine", year: "year", vin: "vin",
  condition: "condition", fueltype: "fuel_type", drive: "drive", transmission: "transmission",
  exteriorcolor: "exterior_color", interiorcolor: "interior_color",
};
const INERT = new Set(["script", "style", "template", "svg", "noscript"]);
const attr = (n: any, k: string): string | undefined => n.attrs?.find((a: any) => a.name === k)?.value;
const text = (n: any): string =>
  INERT.has(n.tagName) ? "" : String(n.value ?? (n.childNodes ?? []).map(text).join(" ")).replace(/\s+/g, " ").trim();
const labelKey = (v: string): string | undefined => {
  const key = v.toLowerCase().replace(/[^a-z]/g, "");
  return Object.hasOwn(LABELS, key) ? LABELS[key] : undefined;
};
const known = (v: string) => v && !/^(?:n\/?a|tbd|unknown|none|-+)$/i.test(v) ? v : "";
const one = (values: string[] = []): string | null => {
  const distinct = [...new Set(values.map(known).filter(Boolean))];
  return distinct.length === 1 ? distinct[0] : null;
};
const samePath = (a: string, b: string) => {
  try {
    const x = new URL(a), y = new URL(b), path = (u: URL) => u.pathname.replace(/\/+$/, "");
    return x.hostname.replace(/^www\./, "") === y.hostname.replace(/^www\./, "") && path(x) === path(y);
  } catch { return false; }
};

/** The model a title states: what follows the year and the make the spec table names. No make in the title, no model. */
export function modelFromTitle(title: string | null, year: number, make: string): string | null {
  const rest = (title ?? "").trim();
  if (!rest.startsWith(`${year} `)) return null;
  const tail = rest.slice(5).trim();
  return tail.toLowerCase().startsWith(`${make.toLowerCase()} `) ? tail.slice(make.length).trim() || null : null;
}

/** Publisher assertions on one detail page. `sold` is the page's own badge; its absence establishes nothing. */
export function parseMotorsPage(html: string, listingUrl: string) {
  const order: { node: any; linked: boolean; nav: boolean }[] = [];
  const walk = (n: any, linked: boolean, nav: boolean) => {
    if (INERT.has(n.tagName)) return;
    order.push({ node: n, linked, nav });
    const inLink = linked || n.tagName === "a", inNav = nav || ["nav", "header", "footer", "li", "option", "button"].includes(n.tagName);
    for (const c of n.childNodes ?? []) walk(c, inLink, inNav);
  };
  walk(parse(html), false, false);

  // Another page's document (a redirect to the home page, say) is not this listing.
  const canonical = order.find(({ node }) => node.tagName === "link" && attr(node, "rel") === "canonical");
  if (canonical && !samePath(attr(canonical.node, "href") ?? "", listingUrl)) throw Error("dealer_offer_identity_conflict");

  const labels: Record<string, string[]> = {};
  let tableAt = -1;
  order.forEach(({ node, linked }, i) => {
    if (node.tagName !== "tr" || linked) return;
    const cells = (node.childNodes ?? []).filter((c: any) => c.tagName === "td" || c.tagName === "th");
    const key = cells.length === 2 ? labelKey(text(cells[0])) : undefined;
    if (!key) return;
    if (tableAt < 0) tableAt = i;
    (labels[key] ??= []).push(text(cells[1]));
  });
  let headingAt = -1;
  for (let i = 0; i < tableAt; i++) if (order[i].node.tagName === "h1") headingAt = i;
  if (tableAt < 0 || headingAt < 0) throw Error("dealer_principal_not_established");
  const region = order.slice(headingAt, tableAt);

  const sold = region.some(({ node, linked, nav }) => node.nodeName === "#text" && !linked && !nav && /^sold$/i.test(String(node.value).trim()));
  const amounts = region.filter(({ node, linked }) => node.tagName && !linked)
    .map(({ node }) => text(node).replace(/\s+/g, "")).filter((t) => /^\$\d{1,3}(?:,\d{3})*(?:\.\d{2})?$/.test(t) || /^\$\d+(?:\.\d{2})?$/.test(t));

  // Transmission stands in the icon grid under the overview, not in the table: a label element, then its value.
  region.forEach(({ node, linked }) => {
    if (linked || !node.tagName || labelKey(text(node)) !== "transmission") return;
    const siblings = (node.parentNode?.childNodes ?? []).filter((c: any) => c.tagName);
    const value = siblings[siblings.indexOf(node) + 1];
    if (value && !labelKey(text(value))) (labels.transmission ??= []).push(text(value));
  });

  const overviewAt = region.findIndex(({ node }) => /^h[1-6]$/.test(node.tagName ?? "") && /^vehicle overview$/i.test(text(node)));
  const first = overviewAt < 0 ? undefined : region.slice(overviewAt).find(({ node }) => node.tagName === "p" && text(node))?.node;
  // The rest of the template can hold filler text, so only the paragraphs beside the first one belong to the overview.
  const description = first
    ? first.parentNode.childNodes.filter((c: any) => c.tagName === "p").map(text).filter(Boolean).join("\n\n") : null;

  const host = new URL(listingUrl).hostname;
  const images = [...new Set(order.flatMap(({ node }) => {
    if (node.tagName !== "a") return [];
    try {
      const u = new URL(attr(node, "href") ?? "", listingUrl);
      return u.protocol === "https:" && u.hostname === host && /^\/wp-content\/uploads\/.+\.(?:jpe?g|png|webp)$/i.test(u.pathname) ? [u.origin + u.pathname] : [];
    } catch { return []; }
  }))];

  const title = text(order.find(({ node }) => node.tagName === "title")?.node ?? { value: "" }).replace(/\s+[–—|-]\s+[^–—|]*$/, "") || null;
  const heading = text(order[headingAt].node) || null;
  const year = Number(one(labels.year)), make = one(labels.make);
  if (!Number.isInteger(year) || year < 1886 || year > new Date().getUTCFullYear() + 2 || !make) throw Error("dealer_identity_incomplete");
  // A title that opens with another year contradicts the table (a "1979 Jeep Cherokee Chief" tabled as 1984): neither wins.
  for (const stated of [title, heading]) {
    const lead = stated?.match(/^((?:1[89]|20)\d{2})\b/)?.[1];
    if (lead && Number(lead) !== year) throw Error("dealer_identity_conflict");
  }
  const tabled = one(labels.model), model = tabled ?? modelFromTitle(title, year, make);
  if (!model) throw Error("dealer_identity_incomplete");

  const mileageText = one(labels.mileage), mileage = mileageText?.match(/^([\d,]+)\s*(?:mi|miles)$/i)?.[1].replaceAll(",", "");
  const vinText = one(labels.vin)?.replace(/\s+/g, "").toUpperCase() ?? null;
  return {
    year, make, model, model_basis: tabled ? "spec_table" : "page_title",
    vin: vinText && /^[A-HJ-NPR-Z0-9]{5,17}$/.test(vinText) ? vinText : null,
    description, price_text: one(amounts), sold,
    mileage: mileage && Number(mileage) > 0 ? Number(mileage) : null,
    engine: one(labels.engine), transmission: one(labels.transmission), body_style: one(labels.body),
    color: one(labels.exterior_color), interior_color: one(labels.interior_color),
    images, source_attributes: { ...labels, page_title: title, heading },
  };
}
