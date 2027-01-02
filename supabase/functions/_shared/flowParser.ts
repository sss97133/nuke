/**
 * Detail pages that print a car as labels and values, whatever markup holds them: <dt>/<dd>, a table, "VIN: 1G1…" in one
 * line, a <span> beside a <p>. The page is read as the lines a person sees, in order; a label this file knows takes the rest
 * of its own line, or the next line. What differs between sites is one FlowSite row in flowSites.ts.
 *
 * Every page also shows other cars, menus and forms. So lines inside nav, footer and form are not read, and reading stops at
 * the site's own "similar cars" line. Two different values for one label make that field unknown; two years refuse the page.
 */
import { parse } from "https://esm.sh/parse5@8.1.1";

export const FLOW_PARSER = "dealer_flow_v4";

export interface FlowSite {
  /** The listing path; group `id` (1 unless named) is the stock id. */
  path: RegExp;
  /** The page is asked for with a closing slash. */
  slash: boolean;
  /** The dealer trades from a US address, so its "$" is a US dollar. Without it only a US place beside the car says so. */
  usDealer?: boolean;
  /** Text that only a car still for sale shows. Without it the site's `current` page must list the car. */
  live?: RegExp;
  /** The name line: the page's one <h1>, or group 1 of this pattern on the <title>. */
  title?: RegExp;
  /** Labels are read after this line; a strip above it prints values before their labels. */
  labelsFrom?: RegExp;
  /** The first line that belongs to something other than this car. */
  ends?: RegExp;
  /** The site's terms keep its words and pictures: only facts are taken. */
  factsOnly?: boolean;
  /** The line that states the price by itself or beside the name, "1970 Plymouth GTX - $85k"; group 1 is the price, or "sold". */
  priceLine?: RegExp;
  /** Address of this car's own photos, where their alt text does not name it. */
  photos?: RegExp;
}

const LABELS: Record<string, string> = {
  year: "year", make: "make", model: "model", trim: "trim", series: "trim", vin: "vin", "vin #": "vin", "vin#": "vin", "vin number": "vin", "vin / chassis #": "vin", "chassis #": "vin", "chassis#": "vin", "chassis no": "vin",
  mileage: "mileage", miles: "mileage", odometer: "mileage", engine: "engine", "engine size": "engine", "fuel type": "fuel_type", fuel: "fuel_type",
  transmission: "transmission", gearbox: "transmission", drivetrain: "drive", drive: "drive_side", "drive train": "drive", "body style": "body", "body type": "body", "car type": "body", bodystyle: "body",
  "exterior color": "exterior_color", "body color": "exterior_color", exterior: "exterior_color", color: "exterior_color", "interior color": "interior_color", interior: "interior_color",
  price: "price", "internet price": "price", "sale price": "price", "asking price": "price", "showroom price": "price", "offered at": "price",
  stock: "stock", "stock #": "stock", "stock no": "stock", "stock number": "stock", location: "location", condition: "condition", title: "title_status", "title status": "title_status",
  // Read so that they end the value before them and are never taken for one; kept in source_attributes.
  dealer: "dealer", type: "type", "model number": "model_number", body: "body_code", "transmission description": "transmission_description", cylinders: "cylinders", description: "description",
  upholstery: "upholstery", doors: "doors", certified: "certified", passengers: "passengers", horsepower: "horsepower", torque: "torque", warranty: "warranty", address: "address",
  coachwork: "coachwork", "internal reference": "reference", "starting price": "starting_price", "dealer discount": "dealer_discount", "document fee": "fee", "cvr fee": "fee", registration: "registration",
};
const LONGEST_FIRST = Object.keys(LABELS).sort((a, b) => b.length - a.length);
/** Makes a name line can start with after its year. A word that is not one of these is not guessed to be a make. */
const MAKES = ["Abarth", "AC", "Acura", "Alfa Romeo", "Allard", "Alpina", "Alpine", "AM General", "AMC", "Amphicar", "Aston Martin", "Auburn", "Audi", "Austin-Healey", "Austin", "Bentley", "Bizzarrini", "BMW",
  "Bristol", "Bugatti", "Buick", "Cadillac", "Caterham", "Checker", "Chevrolet", "Chrysler", "Citroen", "Cord", "Crosley", "Daimler", "Datsun", "De Tomaso", "DeLorean", "DeSoto", "Dodge", "Duesenberg", "Eagle", "Edsel",
  "Elva", "Excalibur", "Facel Vega", "Ferrari", "Fiat", "Fisker", "Ford", "Franklin", "Genesis", "Geo", "GMC", "Graham", "Hillman", "Honda", "Hudson", "Hummer", "Hupmobile", "Hyundai", "Imperial", "Infiniti",
  "International Harvester", "International", "Iso", "Isuzu", "Jaguar", "Jeep", "Jensen", "Kaiser", "Karma", "Kia", "Koenigsegg", "Lagonda", "Lamborghini", "Lancia", "Land Rover", "LaSalle", "Lexus", "Lincoln", "Lola", "Lotus", "Lucid",
  "March", "Maserati", "Maybach", "Mazda", "McLaren", "Mercedes-Benz", "Mercury", "Messerschmitt", "MG", "Mini", "Mitsubishi", "Morgan", "Morris", "Nash", "Nissan", "Oldsmobile", "Opel", "Packard", "Pagani", "Panoz", "Peugeot",
  "Pierce-Arrow", "Plymouth", "Polestar", "Pontiac", "Porsche", "Ralt", "RAM", "Renault", "REO", "Rivian", "Rolls-Royce", "Rover", "RUF", "Saab", "Saleen", "Saturn", "Scion", "Shelby", "Smart", "Studebaker", "Stutz",
  "Subaru", "Sunbeam", "Superformance", "Suzuki", "Tesla", "Toyota", "Triumph", "TVR", "Volkswagen", "Volvo", "Willys"];
const MAKE_WORDS: [RegExp, string][] = [...MAKES.map((m): [string, string] => [m.replace(/[-\s]+/g, "[-\\s]+"), m]),
  ["chevy", "Chevrolet"], ["mercedes", "Mercedes-Benz"], ["mb", "Mercedes-Benz"], ["vw", "Volkswagen"], ["citro[eë]n", "Citroen"], ["de\\s?lorean", "DeLorean"], ["rolls", "Rolls-Royce"]]
  .sort((a, b) => b[0].length - a[0].length).map(([words, make]) => [new RegExp(`^${words}(?=\\s|$)`, "i"), make]);
const US_PLACE = /(?:,\s*(?:A[KLRZ]|C[AOT]|D[CE]|FL|GA|HI|I[ADLN]|K[SY]|LA|M[ADEINOST]|N[CDEHJMVY]|O[HKR]|PA|RI|S[CD]|T[NX]|UT|V[AT]|W[AIVY])(?:\s+\d{5})?(?:,\s*(?:USA|United States))?|,\s*(?:USA|United States))$/;
const ENDS = /^(?:(?:view |see )?(?:similar|related|recommended|featured|more) (?:cars|vehicles|listings|inventory|stock)|you (?:may|might) also|recently (?:viewed|sold)|other (?:cars|vehicles|inventory))/i;
const SOLD = /^(?:sold!?|car sold|sale status:? sold|this (?:car|vehicle|listing) (?:has (?:been )?|is )(?:now )?sold[.!]?)$/i, HOLD = /^(?:on hold|sale pending|pending|deposit taken)$/i;
const AMOUNT = /^\$\s?(\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{2})?(?=$|[\s†*])/;
const SMALL_PRINT = /disclaimer|documentation fee|sales team at|privacy|cookie|all rights reserved|documentary|dealer (?:fee|handling)|every effort|financ|payment|subscribe|newsletter|trade-?in|javascript|browser|consent to/i;
const INERT = new Set(["script", "style", "template", "svg", "noscript", "iframe", "head", "nav", "footer", "form", "select"]);
const INLINE = new Set(["a", "abbr", "b", "bdi", "em", "font", "i", "label", "mark", "small", "span", "strong", "sub", "sup", "u"]);
const attr = (n: any, k: string): string | undefined => n.attrs?.find((a: any) => a.name === k)?.value;
const tidy = (v: string) => v.replace(/\s+/g, " ").trim();
const known = (v: string) => v && !/^(?:n\/?a|tbd|unknown|none|upon request|call|-+)$/i.test(v) ? v : "";
const one = (values: string[] = []): string | null => {
  const distinct = new Map(values.map(known).filter(Boolean).map((v) => [v.toLowerCase(), v]));
  return distinct.size === 1 ? [...distinct.values()][0] : null;
};
const labelOf = (v: string): string | undefined => {
  const key = v.toLowerCase().replace(/[:.\s]+$/, "");
  return Object.hasOwn(LABELS, key) ? LABELS[key] : undefined;
};

export interface Line { parts: string[]; text: string; linked: boolean }
/** A picture and the number of lines printed before it. */
interface Shot { node: any; at: number }
/** The page as its printed lines. An inline element continues its line; anything else starts a new one. */
export function pageLines(doc: any): { lines: Line[]; h1: number[]; shots: Shot[] } {
  const lines: Line[] = [], h1: number[] = [], shots: Shot[] = [];
  let parts: string[] = [], plain = false;
  const flush = () => { if (parts.length) lines.push({ parts, text: tidy(parts.join(" ")), linked: !plain }); parts = []; plain = false; };
  const walk = (n: any, linked: boolean) => {
    if (n.nodeName === "#text") { const t = tidy(String(n.value)); if (t) { parts.push(t); plain ||= !linked; } return; }
    if (n.tagName === "br") return flush();
    if (n.tagName === "img") { shots.push({ node: n, at: lines.length }); return; }
    if (INERT.has(n.tagName)) return;
    linked ||= n.tagName === "button";
    const block = n.tagName && !INLINE.has(n.tagName), at = lines.length;
    if (block) flush();
    for (const c of n.childNodes ?? []) walk(c, linked || n.tagName === "a");
    if (block) flush();
    if (n.tagName === "h1" && lines.length > at) {
      // A name split over two elements is one name.
      const own = lines.splice(at), text = tidy(own.map((l) => l.text).join(" "));
      h1.push(lines.length); lines.push({ parts: [text], text, linked: own.every((l) => l.linked) });
    }
  };
  walk(doc, false); flush();
  return { lines, h1, shots };
}

/** "8k-Mile 2019 Porsche 911 Turbo S": the last year that a known make follows, the make, and the words after it. */
export function carFromName(name: string): { year: number; make: string; model: string } | null {
  for (const m of [...name.matchAll(/(?:^|\s)((?:18|19|20)\d{2})\s+(?=\S)/g)].reverse()) {
    const rest = name.slice(m.index! + m[0].length);
    for (const [words, make] of MAKE_WORDS) {
      const hit = rest.match(words);
      const model = hit && tidy(rest.slice(hit[0].length));
      if (model) return { year: Number(m[1]), make, model };
    }
  }
  return null;
}

function labelled(lines: Line[]): Record<string, string[]> {
  const out: Record<string, string[]> = {};
  for (let i = 0; i < lines.length; i++) {
    const { parts, text } = lines[i];
    if (lines[i].linked) continue;
    // "<b>VIN:</b> 1G1…", several to a line: each label takes the parts up to the next label.
    let key: string | undefined, value: string[] = [];
    const keep = () => { if (key && value.length) (out[key] ??= []).push(tidy(value.join(" ")).replace(/^:\s*/, "")); };
    for (const part of parts) { const k = labelOf(part); if (k) { keep(); key = k; value = []; } else if (key) value.push(part); }
    if (key && value.length) { keep(); continue; }
    if (key) { // the label ends its line: the next line is its value, unless that is a label too
      const next = lines[i + 1];
      if (next && !next.parts.some((p) => labelOf(p)) && !/^[^:]{2,24}:\s/.test(next.text)) (out[key] ??= []).push(next.text);
      continue;
    }
    // "VIN: 1G1…" as one piece of text.
    const inline = LONGEST_FIRST.find((l) => text.toLowerCase().startsWith(`${l}:`));
    if (inline && text.length > inline.length + 1) (out[LABELS[inline]] ??= []).push(tidy(text.slice(inline.length + 1)));
  }
  return out;
}

const picture = (src: string | undefined, base: string): string | null => {
  try { const u = new URL(src ?? "", base); return src && u.protocol === "https:" && !u.username && !u.password ? u.href : null; } catch { return null; }
};

/** Publisher assertions on one detail page. `state` is null when the page says neither sold nor for sale. */
export function parseFlowPage(html: string, listingUrl: string, site: FlowSite, identity: (url: string) => string | null) {
  const doc = parse(html), heads: any[] = [];
  const scan = (n: any) => { if (["link", "meta", "title"].includes(n.tagName)) heads.push(n); for (const c of n.childNodes ?? []) scan(c); };
  scan(doc);
  const canonical = heads.filter((n) => n.tagName === "link" && attr(n, "rel") === "canonical").map((n) => identity(attr(n, "href") ?? "")).find(Boolean);
  if (canonical && canonical !== listingUrl) throw Error("dealer_offer_identity_conflict");

  const { lines, h1: headings, shots } = pageLines(doc);
  // A page with several headings: the ones that are links name other cars, and the ones with no year name a part of the page.
  const own1 = headings.filter((i) => !lines[i].linked), dated = own1.filter((i) => /(?:^|\s)(?:18|19|20)\d{2}(?=\s|$)/.test(lines[i].text));
  const h1 = headings.length > 1 && dated.length ? dated : headings;
  const pageTitle = tidy((heads.find((n) => n.tagName === "title")?.childNodes ?? []).map((c: any) => c.value ?? "").join(" "));
  // No <h1>: the first printed line that names a year and a known make, else the page title without the site's name.
  const head = site.title || h1.length ? -1 : lines.findIndex((l) => !l.linked && l.text.length <= 120 && carFromName(l.text));
  const names = site.title ? [pageTitle.match(site.title)?.[1] ?? ""] : h1.length ? [...new Set(h1.map((i) => lines[i].text))]
    : [head >= 0 ? lines[head].text : carFromName(pageTitle) ? pageTitle.replace(/\s+[|–—-]\s+[^|–—]*$/, "") : ""];
  if (names.length !== 1 || !names[0]) throw Error("dealer_principal_not_established");
  const name = names[0], from = site.title || !h1.length ? head : h1[0];
  const after = lines.slice(from + 1), stop = after.findIndex((l) => (site.ends ?? ENDS).test(l.text));
  const own = stop < 0 ? after : after.slice(0, stop);
  const start = site.labelsFrom ? own.findIndex((l) => site.labelsFrom!.test(l.text)) + 1 : 0;
  if (site.labelsFrom && start === 0) throw Error("dealer_principal_not_established");
  const labels = labelled(own.slice(start)), headed = carFromName(name);

  const year = labels.year ? Number(one(labels.year)) : headed?.year ?? NaN, make = labels.make ? one(labels.make) : headed?.make ?? null;
  if (!Number.isInteger(year) || year < 1886 || year > new Date().getUTCFullYear() + 2 || !make) throw Error("dealer_identity_incomplete");
  const stated = [...name.matchAll(/(?:^|\s)((?:19|20)\d{2})(?=\s|$)/g)].map((m) => Number(m[1]));
  if (stated.length && !stated.includes(year)) throw Error("dealer_identity_conflict");
  const tabled = one(labels.model);
  // A Model row that leaves out "replica" would pass a copy off as the real car; the name says it.
  const copy = /\b(?:replica|recreation|tribute|clone|continuation|kit car)\b/i, understated = !!tabled && copy.test(name) && !copy.test(tabled) && !!headed;
  const model = (understated ? null : tabled) ?? headed?.model ?? null;
  if (!model) throw Error("dealer_identity_incomplete");

  // The state is the car's own line; a menu or another car's card says it inside a link.
  const near = [...lines.slice(Math.max(0, from - 12), Math.max(0, from)), ...own].filter((l) => !l.linked), says = (p: RegExp) => near.some((l) => p.test(l.text)) || (labels.price ?? []).some((v) => p.test(v));
  const offer = site.priceLine ? one(near.map((l) => l.text.match(site.priceLine!)?.[1] ?? "")) : null;
  const sold = says(SOLD) || offer?.toLowerCase() === "sold" ||/\((?:sold)\)|[-–—|$]\s*sold\b/i.test(`${name} | ${pageTitle}`);
  const live = !!site.live && (near.some((l) => site.live!.test(l.text)) || site.live.test(name) || site.live.test(pageTitle));
  const state = sold ? "sold" as const : live ? "for_sale" as const : null;

  const amount = (t: string) => t.match(AMOUNT)?.[0];
  const firstLabel = own.findIndex((l) => l.parts.some((p) => labelOf(p)));
  // The price row; without one, the amount printed between the name and the first label, or in the name line itself.
  const priced = (labels.price ?? []).map(amount).filter((v): v is string => !!v);
  const shown = own.slice(0, firstLabel < 0 ? 3 : firstLabel).filter((l) => !l.linked).map((l) => amount(l.text)).filter((v): v is string => !!v);
  const inName = [...`${name} | ${site.title ? pageTitle : ""}`.matchAll(/\$\s?\d[\d,]*/g)].map((m) => m[0]);
  // "$85k" is eighty-five thousand dollars. The line as printed stays in source_attributes.
  const thousands = offer?.match(/^\$(\d{1,3}(?:\.\d)?)k$/i)?.[1];
  const offered = thousands ? `$${(Number(thousands) * 1000).toLocaleString("en-US")}` : offer && amount(offer);
  const price_text = sold ? null : offered || one(priced.length ? priced : shown.length ? shown : inName);
  const converted = own.some((l) => /converted from/i.test(l.text));

  const description = site.factsOnly ? null : own.filter((l) => !l.linked && l.text.length >= 60 && !SMALL_PRINT.test(l.text) && l.parts.every((p) => (labelOf(p) ?? "description") === "description")).map((l) => l.text).join("\n").slice(0, 20_000) || null;
  // Pictures printed after this car's part of the page are other cars'. A site that names its end line must show it.
  const until = stop >= 0 ? from + 1 + stop : site.ends ? -1 : Infinity;
  const alt = (n: any) => tidy(attr(n, "alt") ?? "").toLowerCase(), nameKey = name.toLowerCase();
  const images = site.factsOnly ? [] : [...new Set([
    ...heads.filter((n) => attr(n, "property") === "og:image").map((n) => picture(attr(n, "content"), listingUrl)),
    ...shots.filter((s) => s.at <= until).map(({ node: n }) => [n, picture(attr(n, "data-src") ?? attr(n, "data-lazy") ?? attr(n, "src"), listingUrl)] as const)
      .filter(([n, u]) => u && (site.photos ? site.photos.test(u) : alt(n).includes(nameKey))).map(([, u]) => u),
  ].filter((u): u is string => !!u))].slice(0, 80);

  // "97,331 miles" under the name, with no label of its own.
  const bare = own.filter((l) => !l.linked && /^\d{1,3}(?:,\d{3})*\s*(?:mi|miles)$/i.test(l.text)).map((l) => l.text);
  const miles = (one(labels.mileage) ?? one(bare))?.match(/^(?:exempt\s*-\s*)?([\d,]+)(?:\s*(?:mi|miles)\b.*)?$/i)?.[1].replaceAll(",", "");
  const vin = (labels.vin ?? []).map((v) => v.replace(/\s+/g, "").toUpperCase()).filter((v) => /^[A-HJ-NPR-Z0-9]{5,17}$/.test(v) && /\d/.test(v)), location = one(labels.location);
  return {
    year, make, model, model_basis: tabled && !understated ? "spec_table" : "page_heading", vin: one(vin), description, price_text, converted, state, on_hold: says(HOLD),
    mileage: miles && Number(miles) > 0 ? Number(miles) : null, engine: one(labels.engine), transmission: one(labels.transmission), body_style: one(labels.body),
    color: one(labels.exterior_color), interior_color: one(labels.interior_color), location, in_us: !!location && US_PLACE.test(location), seller_name: null,
    images, source_attributes: { ...labels, heading: name, ...(offer ? { offer } : {}) } as Record<string, unknown>,
  };
}
