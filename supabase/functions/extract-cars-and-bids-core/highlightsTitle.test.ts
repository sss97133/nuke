import { cabHighlightsTitle } from "./highlightsTitle.ts";

const captured = "2026-11-05T13:00:00Z";
const ended = "2026-11-03T19:00:00Z";
const url = "https://carsandbids.com/auctions/AbCd0123/nissan-exhibition-build";
const parsed = { make: "Nissan", model: "Xterra", vin: "1ABCD23498XYZ0001", title: null, year: null };
const title = 'Nissan "Exhibition" Build';
const make = "<dt>Make</dt><dd><a>Nissan</a></dd>";
const model = "<dt>Model</dt><dd><a>Xterra</a><button><span>Save</span></button></dd>";
const vin = "<dt>VIN</dt><dd>" + parsed.vin + "</dd>";
const sentence = "<p>THIS... is a 2008 Nissan Xterra, finished in orange.</p>";
const facts = '<div class="cnb-details-quick-facts"><dl>' + make + model + vin + "</dl></div>";
const highlights = '<div class="detail-section detail-highlights"><h4>Highlights</h4>' +
  '<div class="detail-body">' + sentence + "</div></div>";
const listing = (specs = facts, section = highlights, rest = "") =>
  '<div id="root"><div class="page auction-details"><div class="row auction-heading">' +
  '<div class="col"><div class="auction-title"><h1>' + title + "</h1></div></div></div>" +
  '<div class="row auction-content"><div class="col width-constraint">' + specs +
  '<div class="cnb-details-wrapper collapsed">' + section + "</div>" + rest + "</div></div></div></div>";
const recover = (html: string, change = {}) => cabHighlightsTitle(html, { ...parsed, ...change }, url, captured, ended);

Deno.test("yearless named build keeps its headline, year from the first primary Highlights paragraph only", () => {
  const unrelated = '<div class="cnb-details-comments">' + facts + highlights.replace("2008", "2009") + "</div>";
  const result = recover(listing(facts, highlights, unrelated));
  if (result?.year !== 2008 || result.title !== title) throw Error("missing subject year or headline");
});

Deno.test("a different section, comment, related card or later paragraph cannot supply the year", () => {
  for (const html of [
    listing(facts, "", '<div class="cnb-details-comments">' + highlights + "</div>"),
    listing("", highlights, '<div class="cnb-details-similar-auctions">' + facts + "</div>"),
    listing(facts, highlights.replace("detail-highlights", "detail-seller_notes")),
    listing(facts, highlights.replace("Highlights", "Seller Notes")),
    listing(facts, highlights.replace(sentence, "<p>Introduction</p>" + sentence)),
    listing(facts, highlights + highlights.replace("2008", "2009")),
    listing(facts, highlights.replace("2008", "2039")),
    listing(facts, highlights.replace("2008 Nissan Xterra", "2008 Nissan Titan")),
    listing(facts, highlights.replace("2008 Nissan Xterra", "2008 Ford Xterra")),
    listing().replace(title, 'Honda "Exhibition" Build'),
    listing().replace(title, "Nissan Titan"),
    listing().replace(title, 'Nissan "2009 Exhibition" Build'),
    listing(facts, highlights.replace(sentence, "Other description" + sentence)),
  ]) if (recover(html)) throw Error("accepted wrong or ambiguous source");
});

Deno.test("refuses ambiguous, missing or contradictory main specs and invalid VINs", () => {
  for (const replacement of [
    facts + facts, facts.replace(make, ""), facts.replace(model, ""), facts.replace(vin, ""),
    facts.replace(make, make + make), facts.replace(model, model + model.replace("Xterra", "Titan")),
    facts.replace(model, model.replace("Xterra", "Titan")), facts.replace(make, make.replace("Nissan", "Ford")),
    facts.replace(model, model.replace("</a>", "</a> Other")),
    facts.replace(vin, vin + vin), facts.replace(vin, vin + "<dt>Year</dt><dd>2009</dd>"),
    facts.replace(parsed.vin, "1ABCD23498XYZ0002"),
  ]) if (recover(listing(replacement))) throw Error("accepted faulty quick facts");
  for (const value of ["1ABCD23498XYZ0002", "1ABCD23498XYZ00", "1ABCD23498XYZ000O", "JABCD23498XYZ0001"]) {
    if (recover(listing().replace(parsed.vin, value), { vin: value })) throw Error("unsupported VIN");
  }
});

Deno.test("cannot overwrite an existing identity or borrow a missing field, host or clock", () => {
  for (const change of [{ year: 2007 }, { title: "Known" }, { make: null }, { model: null }, { vin: null }]) {
    if (recover(listing(), change)) throw Error("changed existing identity or inferred a missing fact");
  }
  for (const [source, at, close] of [
    [url.replace(".com", ".com.example"), captured, ended], [url, ended, ended], [url, ended, captured],
    [url, "unknown", ended], [url, captured, null],
  ] as const) {
    if (cabHighlightsTitle(listing(), parsed, source, at, close)) throw Error("unsupported source or clock");
  }
});
