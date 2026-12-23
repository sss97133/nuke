import { vinCheckDigitOk } from "../_shared/batAuctionRecord.ts";

/** Position 10 of a 17-character VIN, in order from 1980. The code repeats every 30 years. */
const CODES = "ABCDEFGHJKLMNPRSTVWXY123456789";

/** The model year the VIN's year code stands for, taken from the cycle nearest the listing's year: "M" is 1991 on a 1991 car. */
export function vinModelYear(vin: string | null | undefined, listingYear: number): number | null {
  if (!vin || vin.length !== 17) return null;
  // Outside North America position 10 is often not a year code; a valid check digit shows the VIN follows the US layout.
  if (!/^[1-5]/.test(vin) && !vinCheckDigitOk(vin)) return null;
  const n = CODES.indexOf(vin.charAt(9).toUpperCase());
  if (n < 0) return null;
  const year = 1980 + n;
  return Math.abs(year + 30 - listingYear) < Math.abs(year - listingYear) ? year + 30 : year;
}
