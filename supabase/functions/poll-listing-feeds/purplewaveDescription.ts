import { htmlToText } from "../_shared/htmlToText.ts";
import { vinCheckDigitOk } from "../_shared/batAuctionRecord.ts";

/** Deterministic projection of publisher fields; the original payload stays in the observation. */
export function purplewaveDescription(rawDescription: unknown, rawVin: unknown) {
  const description = typeof rawDescription === "string" ? htmlToText(rawDescription) || null : null;
  const native = typeof rawVin === "string" ? rawVin.trim().toUpperCase() : "";
  // Only an explicit VIN label, never a serial number or an arbitrary 17-character token.
  const labels = [...(description ?? "").matchAll(/(?:^|\n)\s*VIN\s*:\s*([^\n]+)/gi)]
    .map(match => match[1].trim().toUpperCase());
  const candidates = [...new Set([native, ...labels].filter(Boolean))];
  const vin = candidates.length === 1 && vinCheckDigitOk(candidates[0]) === true ? candidates[0] : null;
  const vinStatus = vin ? "validated_explicit" : candidates.length > 1 ? "conflicting_explicit_values"
    : candidates.length ? "invalid_or_unsupported" : "not_stated";
  return { description, vin, vin_evidence: { status: vinStatus, candidates,
    native_field: native ? "vin" : null, description_label: labels.length ? "VIN" : null },
    ...purplewaveStatedSpecs(description) };
}

// The house writes its reading as a labelled line: "Miles: 95,684 on odometer" (and, for equipment hours, "Hours: 6,496 on meter",
// which is not a mileage). Measured 2027-01-01: 1,237 of the 1,366 PurpleWave cars held say their miles this way, and none of
// the 1,366 had a mileage. A caveat anywhere in the text (not actual, not verified, a discrepancy, exempt, unknown, broken) or two readings leave it unset:
// 38 of the 1,237 carry one.
const MILES_LINE = /(?:^|\n)\s*Miles\s*:\s*([0-9][0-9,]{0,8})\s+on odometer[ \t]*(?=\n|$)/gi;
const ODOMETER_CAVEAT = /\b(?:not actual|mileage has not been verified|odometer discrepancy|discrepancy will be marked|true miles(?: are)? unknown|tmu|exempt|mileage unknown|miles unknown|odometer (?:is )?(?:broken|inoperable|not working|rolled)|exceeds mechanical limits|rolled over)\b/i;
// "Transmission" is a heading; htmlToText joins it to its first item ("TransmissionAutomatic").
const TRANSMISSION_LINE = /(?:^|\n)\s*Transmission\s*:?\s*(Automatic|Manual)\b/gi;

/** Mileage and transmission as the house states them, or null. Never from prose, never a guess. */
export function purplewaveStatedSpecs(description: string | null): { mileage: number | null; transmission: string | null } {
  const text = description ?? "";
  const miles = [...text.matchAll(MILES_LINE)].map(m => Number(m[1].replace(/,/g, "")));
  const mileage = miles.length === 1 && Number.isSafeInteger(miles[0]) && miles[0] >= 0 && miles[0] < 2_000_000
    && !ODOMETER_CAVEAT.test(text) ? miles[0] : null;
  const kinds = [...new Set([...text.matchAll(TRANSMISSION_LINE)].map(m => m[1][0].toUpperCase() + m[1].slice(1).toLowerCase()))];
  return { mileage, transmission: kinds.length === 1 ? kinds[0] : null };
}

/** The lot's name as the house writes it ("2022 RAM 2500 Crew Cab pickup truck"), or null when the first line is not one. */
export function purplewaveName(rawDescription: unknown, year: number | null): string | null {
  const line = typeof rawDescription === "string" ? htmlToText(rawDescription).trim().split("\n")[0].trim() : "";
  return year && line.startsWith(`${year} `) && line.length <= 120 ? line : null;
}
