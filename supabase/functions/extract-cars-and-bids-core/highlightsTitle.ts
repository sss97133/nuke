import { parse, type DefaultTreeAdapterMap } from "https://esm.sh/parse5@7.3.0";
import { validateVINChecksum } from "../_shared/intelligence-layer.ts";

type Element = DefaultTreeAdapterMap["element"];
type Parent = DefaultTreeAdapterMap["parentNode"] | undefined;

const children = (n: Parent) => (n?.childNodes ?? []).filter((c): c is Element => "tagName" in c);
const attr = (n: Element, key: string) => n.attrs.find((a) => a.name === key)?.value;
function one(n: Parent, tag: string, cls?: string) {
  const found = children(n).filter((c) =>
    c.tagName === tag && (!cls || attr(c, "class")?.split(/\s+/).includes(cls))
  );
  return found.length === 1 ? found[0] : undefined;
}
function plain(n?: Element) {
  return n?.childNodes.length === 1 && n.childNodes[0].nodeName === "#text" && "value" in n.childNodes[0]
    ? n.childNodes[0].value.trim() : "";
}

type Parsed = { year: number | null; title: string | null; make: string | null; model: string | null; vin: string | null };

// Show builds sometimes have a name instead of a year in the heading. Only
// the publisher's first Highlights paragraph can supply it. Follow the main
// listing DOM all the way down, never a similar car, seller note or comment.
export function cabHighlightsTitle(html: string, parsed: Parsed, url: string, capturedAt: string, endedAt: string | null) {
  const { year, title, make, model, vin } = parsed;
  if (year != null || title != null || !make || !model || !vin || !/^[1-5][A-HJ-NPR-Z0-9]{16}$/.test(vin) ||
    !validateVINChecksum(vin) || !/^https:\/\/carsandbids\.com\/auctions\/[A-Za-z0-9]{8}\/[a-z0-9-]+$/.test(url) ||
    !endedAt || !(Date.parse(capturedAt) > Date.parse(endedAt)) || html.length > 2_097_152) return null;

  const body = one(one(parse(html), "html"), "body");
  const roots = children(body).filter((c) => attr(c, "id") === "root");
  if (roots.length !== 1) return null;
  const page = one(roots[0], "div", "auction-details");
  const head = one(one(page, "div", "auction-heading"), "div", "col");
  const headline = plain(one(one(head, "div", "auction-title"), "h1"));
  // Accept a named build, never a competing make/model or year in the H1.
  if (!headline.startsWith(make + " ") || /\b\d{4}\b/.test(headline) ||
    !/^"[^"]+" (?:SEMA )?Build$/.test(headline.slice(make.length + 1))) return null;

  const main = one(one(page, "div", "auction-content"), "div", "width-constraint");
  const wrapper = one(main, "div", "cnb-details-wrapper");
  const section = one(wrapper, "div", "detail-highlights");
  if (!section || plain(one(section, "h4")) !== "Highlights") return null;
  const paragraph = one(section, "div", "detail-body")?.childNodes.find((c) => !("value" in c) || c.value.trim());
  const first = paragraph && "tagName" in paragraph ? paragraph : undefined;
  const opening = first?.tagName === "p" && plain(first).match(/^THIS\.\.\. is an? (\d{4}) ([^,]+), finished in \S/);
  if (!opening || opening[2] !== make + " " + model) return null;
  const stated = Number(opening[1]);
  if (stated < 1981 || stated > new Date(endedAt).getUTCFullYear() + 1) return null;

  const facts = children(one(one(main, "div", "cnb-details-quick-facts"), "dl"));
  const seen = new Set<string>();
  for (let i = 0; i < facts.length; i += 2) {
    const dt = facts[i], dd = facts[i + 1];
    if (dt.tagName !== "dt" || dd?.tagName !== "dd") return null;
    const label = plain(dt).toLowerCase();
    if (!label || seen.has(label)) return null;
    seen.add(label);
    // Primary make/model are browse links. The model also has a Save button.
    if (label === "make" || label === "model") {
      if (dd.childNodes.some((c) => "tagName" in c
        ? c.tagName !== "a" && !(label === "model" && c.tagName === "button")
        : "value" in c && c.value.trim())) return null;
      const value = plain(one(dd, "a"));
      if (value !== (label === "make" ? make : model)) return null;
    }
    if (label === "vin" && plain(dd) !== vin) return null;
    if ((label === "year" || label === "model year") && plain(dd) !== opening[1]) return null;
  }
  if (!["make", "model", "vin"].every((key) => seen.has(key))) return null;
  return { year: stated, title: headline };
}
