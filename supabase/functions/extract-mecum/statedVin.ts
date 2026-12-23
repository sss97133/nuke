/** The VIN or serial a Mecum lot states (post.vinSerial), or null for a placeholder. Measured 2026-10-15: "BLLFSALE" is on two
 * different vehicles; 2026-12-23: "SOLD ON BILL OF SALE", "SOLDONBOS" and "BILLOFSALEM11" had passed as VINs. A number has a
 * digit in it; words about the paperwork are not one, whatever follows them. */
export function realVin(vin: string | null | undefined): string | null {
  const v = (vin ?? "").replace(/^[^A-Za-z0-9]+|[^A-Za-z0-9]+$/g, "");
  const letters = v.toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (letters.length < 5 || !/[0-9]/.test(letters)) return null;
  if (/BI?LL?O?FSALE|SOLDON|PARTSONLY|SEETITLE|NOTAVAILABLE/.test(letters) || /^BOS[A-Z]/.test(letters)) return null;
  return v;
}
