/**
 * A 17-character VIN box makes sellers fill a short pre-1981 serial with leading zeros ("0000138570F131004" is the 1970
 * Chevrolet serial 138570F131004). 999 live cars held such a value on 2026-12-23. No 17-character VIN starts "0000".
 *
 * The zeros are removed only when what remains is a serial format known for that model year; the families are those of the
 * database's vin_era_format(text), with the years in their names. Anything else is unknown: a guess at where the padding
 * ends would be a different serial.
 */
const FAMILIES: [RegExp, number, number][] = [
  [/^\d[A-Z]\d{2}[A-Z0-9]\d{6}$/, 1960, 1980],        // Ford car
  [/^[A-Z]\d{2}[A-Z]{3}\d{5}$/, 1961, 1980],          // Ford truck
  [/^[1-9]\d{5}[A-Z]\d{6}$/, 1965, 1971],             // GM car
  [/^\d{5}[A-Z]\d{6}$/, 1960, 1964],
  [/^[1-9][A-Z]\d{2}[A-Z]\d[A-Z]\d{6}$/, 1972, 1980],
  [/^[CKPG]\d{4}[A-Z]\d{6}$/, 1960, 1966],            // GM truck
  [/^[CKGT][ES]\d{3}[A-Z]\d{6}$/, 1967, 1972],
  [/^[CKTG][A-Z]{2}\d{2}[0-9A-Z][A-Z]\d{6}$/, 1973, 1980],
  [/^[A-Z]{2}\d{2}[A-Z]\d[A-Z0-9]\d{6}$/, 1966, 1980], // Mopar
  [/^[A-Z]{1,2}5[5-9][A-Z]\d{6}$/, 1955, 1959],       // Chevrolet
];

/** The value unchanged when it is not padded; the serial inside when its format confirms it; otherwise null. */
export function withoutPadding(vin: string | null | undefined, year: number | null | undefined): string | null {
  if (!vin) return null;
  const v = vin.replace(/[\s-]/g, "").toUpperCase();
  if (!v.startsWith("0000") || (v.length !== 17 && vin.trim().length !== 17)) return vin;
  const bare = v.replace(/^0+/, "");
  if (year == null || /[IOQ]/.test(bare)) return null;
  if (year === 1970 && /^[A-Z]\d{2}[A-Z]\d{6}$/.test(bare)) return `0${bare}`; // a 1970 Ford serial itself starts with 0
  return FAMILIES.some(([re, from, to]) => year >= from && year <= to && re.test(bare)) ? bare : null;
}
