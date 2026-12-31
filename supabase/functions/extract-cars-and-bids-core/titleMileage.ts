// Mileage from a Cars & Bids og:title ("2002 BMW M3 ~14,000 Miles - ..."). The title carries the
// odometer, so only obvious non-odometer uses are dropped via _shared/odometerText.ts.
import { isNonOdometerMention } from "../_shared/odometerText.ts";
import { toMiles } from "../_shared/odometer.ts";

export function mileageFromCabTitle(title: string | null | undefined): number | null {
  if (!title) return null;
  for (const m of title.matchAll(/~?(?:(\d{1,3}(?:\.\d)?)k[\s-]*Miles?|(\d{1,3}(?:,\d{3})+|\d{1,7})\s*Miles)\b/gi)) {
    if (isNonOdometerMention(title, m.index ?? 0, m[0].length)) continue;
    const miles = m[1] ? Math.round(parseFloat(m[1]) * 1000) : parseInt(m[2].replace(/,/g, ""), 10);
    if (miles > 0) return miles;
  }
  return null;
}

/**
 * Miles from Cars & Bids' own mileage field, page row or API text: "90,300 Miles Shown (5-digit odo)", "23,700 shown - TMU".
 * The number that stands with "miles" wins; a reading given only in kilometres is converted. Hours ("110 Hours Shown"),
 * miles on a build, a masked number ("9X,XXX") and the "5" of "5-digit" are not the car's mileage.
 */
export function milesFromCabText(text: string | null | undefined): number | null {
  const said = [...String(text ?? "").matchAll(/(?<![\d.,])(\d{1,3}(?:,\d{3})+|\d+(?:\.\d+)?)(\s?k\b)?(?![\d,]*[X\d])[\s-]*(digit|miles?\b|mi\b|kilomet\w*|kms?\b|hours?\b|hrs?\b)?(\s+(?:on|since)\b)?/gi)]
    .map((m) => ({ n: Math.round(parseFloat(m[1].replace(/,/g, "")) * (m[2] ? 1000 : 1)), unit: (m[3] ?? "").toLowerCase(), part: !!m[4] }))
    .filter((x) => x.n > 0 && !x.part && x.unit !== "digit" && !x.unit.startsWith("h"));
  const miles = said.find((x) => x.unit.startsWith("mi"));
  const km = said.find((x) => x.unit.startsWith("k"));
  return miles?.n ?? (km ? toMiles({ value: km.n, unit: "km" }) : said[0]?.n ?? null);
}
