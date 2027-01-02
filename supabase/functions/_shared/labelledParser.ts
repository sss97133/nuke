/**
 * Detail pages that state a car as labelled values: Fourbie Exchange (a heading, then its value), Maple Motors and
 * Affordable Classics (a two-column table). Read from the pages on 2027-01-01.
 *
 * Every one of these pages also shows other cars. So a value is read only from a label this file knows, never inside a
 * link's card, and the price only between the <h1> and the first label, or from the table's own Price row.
 */
import { parse } from "https://esm.sh/parse5@8.1.1";

export const LABELLED_PARSER = "dealer_labelled_v1";

export interface LabelledSite {
  /** "page": the page says sold or takes inquiries for this car. "sitemap": the dealer's sitemap holds current cars only. */
  state: "page" | "sitemap";
  /** The model is the heading's words after year and make; the table's model is the family ("K-Series" for a K20). */
  modelFromHeading?: boolean;
  /** Where the description ends, as the text of the next heading, link or button. */
  descriptionEnds: RegExp;
}

const LABELS: Record<string, string> = {
  year: "year", make: "make", model: "model", trim: "trim", vin: "vin", vinchassis: "vin", odometer: "mileage", mileage: "mileage",
  engine: "engine", fuel: "fuel_type", fueltype: "fuel_type", transmission: "transmission", drive: "drive", drivetrain: "drive",
  body: "body", bodystyle: "body", exteriorcolor: "exterior_color", interiorcolor: "interior_color", price: "price",
  stock: "stock", stocknumber: "stock", sellerstock: "stock", seller: "seller", location: "location", titlestatus: "title_status",
};
const US_STATE = /,\s*(?:A[KLRZ]|C[AOT]|D[CE]|FL|GA|HI|I[ADLN]|K[SY]|LA|M[ADEINOST]|N[CDEHJMVY]|O[HKR]|PA|RI|S[CD]|T[NX]|UT|V[AT]|W[AIVY])$/;
const AMOUNT = /^\$\s?\d{1,3}(?:,\d{3})*(?:\.\d{2})?$|^\$\s?\d+(?:\.\d{2})?$/;
const INERT = new Set(["script", "style", "template", "svg", "noscript", "iframe"]);
const HEADING = /^h[1-6]$/;
const attr = (n: any, k: string): string | undefined => n.attrs?.find((a: any) => a.name === k)?.value;
const text = (n: any): string =>
  INERT.has(n.tagName) ? "" : String(n.value ?? (n.childNodes ?? []).map(text).join(" ")).replace(/\s+/g, " ").trim();
const labelKey = (v: string): string | undefined => {
  const key = v.toLowerCase().replace(/[^a-z]/g, "");
  return Object.hasOwn(LABELS, key) ? LABELS[key] : undefined;
};
const known = (v: string) => v && !/^(?:n\/?a|tbd|unknown|none|upon request|call|-+)$/i.test(v) ? v : "";
const one = (values: string[] = []): string | null => {
  const distinct = [...new Set(values.map(known).filter(Boolean))];
  return distinct.length === 1 ? distinct[0] : null;
};
const samePath = (a: string, b: string) => {
  try {
    const x = new URL(a), y = new URL(b), path = (u: URL) => u.pathname.replace(/\/+$/, "").toLowerCase();
    return x.hostname.replace(/^www\./, "") === y.hostname.replace(/^www\./, "") && path(x) === path(y);
  } catch { return false; }
};
/** "1973 Chevrolet K20 Cheyenne", "Custom 1973 Chevy K10 4x4": what follows the year and the make, or null. */
export function modelAfterMake(heading: string | null, year: number, make: string): string | null {
  const words = make.toLowerCase() === "chevrolet" ? "chevrolet|chevy" : make.toLowerCase().replace(/[^a-z0-9]+/g, "[^a-z0-9]+");
  const tail = (heading ?? "").match(new RegExp(`(?:^|\\s)${year}\\s+(?:${words})\\s+(.+)$`, "i"))?.[1].trim();
  return tail || null;
}
/** A photo's own address: Next.js image links carry it as a parameter. Anything but an https picture is null. */
function photo(src: string | undefined, listingUrl: string): string | null {
  try {
    let u = new URL(src ?? "", listingUrl);
    if (u.pathname === "/_next/image") u = new URL(u.searchParams.get("url") ?? "", listingUrl);
    return src && u.protocol === "https:" && !u.username && !u.password ? u.href : null;
  } catch { return null; }
}

/** Publisher assertions on one detail page. `state` is null when the page establishes neither sold nor for sale. */
export function parseLabelledPage(html: string, listingUrl: string, site: LabelledSite) {
  const order: { node: any; linked: boolean; nav: boolean }[] = [];
  const walk = (n: any, linked: boolean, nav: boolean) => {
    if (INERT.has(n.tagName)) return;
    order.push({ node: n, linked, nav });
    const inLink = linked || n.tagName === "a", inNav = nav || ["nav", "header", "footer", "form", "button"].includes(n.tagName);
    for (const c of n.childNodes ?? []) walk(c, inLink, inNav);
  };
  walk(parse(html), false, false);

  const canonical = order.find(({ node }) => node.tagName === "link" && attr(node, "rel") === "canonical");
  if (canonical && !samePath(attr(canonical.node, "href") ?? "", listingUrl)) throw Error("dealer_offer_identity_conflict");

  const headings = order.flatMap(({ node, linked }, i) => node.tagName === "h1" && !linked && text(node) ? [i] : []);
  if (new Set(headings.map((i) => text(order[i].node))).size !== 1) throw Error("dealer_principal_not_established");
  const headingAt = headings[0], heading = text(order[headingAt].node);

  const labels: Record<string, string[]> = {};
  let firstAt = -1, lastNode: any = null;
  order.forEach(({ node, linked }, i) => {
    if (linked || i < headingAt) return;
    let label: any, value: any;
    if (node.tagName === "tr") {
      const cells = (node.childNodes ?? []).filter((c: any) => c.tagName === "td" || c.tagName === "th");
      if (cells.length === 2) [label, value] = cells;
    } else if (HEADING.test(node.tagName ?? "") || node.tagName === "dt") {
      const siblings = (node.parentNode?.childNodes ?? []).filter((c: any) => c.tagName);
      label = node;
      value = siblings[siblings.indexOf(node) + 1];
      if (value && (HEADING.test(value.tagName) || value.tagName === "dt")) value = null;
    }
    const key = label && value ? labelKey(text(label)) : undefined;
    if (!key) return;
    if (firstAt < 0) firstAt = i;
    lastNode = value;
    (labels[key] ??= []).push(text(value));
  });
  if (firstAt < 0) throw Error("dealer_principal_not_established");

  const year = Number(one(labels.year)), make = one(labels.make);
  if (!Number.isInteger(year) || year < 1886 || year > new Date().getUTCFullYear() + 2 || !make) throw Error("dealer_identity_incomplete");
  // The heading and the table are both the seller's words: two different years, and neither wins.
  const stated = [...heading.matchAll(/(?:^|\s)((?:19|20)\d{2})(?=\s|$)/g)].map((m) => Number(m[1]));
  if (stated.length && !stated.includes(year)) throw Error("dealer_identity_conflict");
  const headed = modelAfterMake(heading, year, make), tabled = one(labels.model);
  const model = site.modelFromHeading ? headed ?? tabled : tabled ?? headed;
  if (!model) throw Error("dealer_identity_incomplete");

  // The state is the page's own notice, outside any link, so another car's badge cannot set it.
  const own = order.filter(({ linked }, i) => !linked && i > headingAt);
  const soldNotice = own.some(({ node }) => HEADING.test(node.tagName ?? "") && /^this vehicle has sold\b/i.test(text(node)));
  const soldBadge = own.some(({ node, nav }) => !nav && node.nodeName === "#text" && /^sold$/i.test(String(node.value).trim()));
  const inquiry = own.some(({ node }) => HEADING.test(node.tagName ?? "") && /^contact seller$/i.test(text(node)));
  const hold = own.some(({ node, nav }) => !nav && node.nodeName === "#text" && /^on hold$/i.test(String(node.value).trim()));
  const state = soldNotice || soldBadge ? "sold" as const : site.state === "page" && inquiry ? "for_sale" as const : null;

  const amounts = order.slice(headingAt, firstAt).filter(({ node, linked }) => node.tagName && !linked).map(({ node }) => text(node)).filter((t) => AMOUNT.test(t));
  const priceText = one([...amounts, ...(labels.price ?? []).filter((t) => AMOUNT.test(t))]);

  const describedAt = order.findIndex(({ node }, i) => i > headingAt && HEADING.test(node.tagName ?? "") && /^description$/i.test(text(node)));
  const from = describedAt >= 0 ? order[describedAt].node : lastNode;
  let inside = false, ended = false;
  const words: string[] = [];
  const within = (n: any, parent: any): boolean => { for (let p = n; p; p = p.parentNode) if (p === parent) return true; return false; };
  for (const { node, linked, nav } of order) {
    if (node === from) { inside = true; continue; }
    if (!inside || ended || within(node, from)) continue;
    if (node.tagName && (HEADING.test(node.tagName) || ["a", "button"].includes(node.tagName)) && site.descriptionEnds.test(text(node))) { ended = true; continue; }
    if (node.nodeName === "#text" && !linked && !nav && String(node.value).trim()) words.push(String(node.value).replace(/\s+/g, " ").trim());
  }
  // No end mark: the text may run into other cars, so none of it is this car's.
  const description = ended && words.length ? words.join("\n").slice(0, 20_000) : null;

  const shared = order.filter(({ node }) => node.tagName === "meta" && attr(node, "property") === "og:image").map(({ node }) => photo(attr(node, "content"), listingUrl));
  const shown = order.filter(({ node }, i) => i > headingAt - 400 && node.tagName === "img" && (attr(node, "alt") ?? "").trim().toLowerCase().startsWith(heading.toLowerCase()))
    .map(({ node }) => photo(attr(node, "data-src") ?? attr(node, "src"), listingUrl));
  const images = [...new Set([...shown, ...shared].filter((u): u is string => !!u))];

  const mileage = one(labels.mileage)?.match(/^([\d,]+)(?:\s*(?:mi|miles))?$/i)?.[1].replaceAll(",", "");
  const vin = one(labels.vin)?.replace(/\s+/g, "").toUpperCase() ?? null, location = one(labels.location);
  return {
    year, make, model, model_basis: model === tabled ? "spec_table" : "page_heading",
    vin: vin && /^[A-HJ-NPR-Z0-9]{5,17}$/.test(vin) && /\d/.test(vin) ? vin : null,
    description, price_text: priceText, state, on_hold: hold,
    mileage: mileage && Number(mileage) > 0 ? Number(mileage) : null,
    engine: one(labels.engine), transmission: one(labels.transmission), body_style: one(labels.body),
    color: one(labels.exterior_color), interior_color: one(labels.interior_color),
    location, in_us: !!location && US_STATE.test(location), seller_name: one(labels.seller),
    images, source_attributes: { ...labels, heading },
  };
}
