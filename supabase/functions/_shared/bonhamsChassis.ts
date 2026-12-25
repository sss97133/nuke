// The chassis or frame number a Bonhams lot title states, read whole. The one parser for extract-bonhams and
// extract-bonhams-typesense. Tested in extract-bonhams-typesense/titleParse.test.ts and extract-bonhams/titleChassis.test.ts.

/** Words that stand after a number without being part of it, in titles set in capitals. */
const NOT_NUMBER = /^(?:NO|REG|VIN|ENG|LOT|BODY|TANK|TYPE|AND|SEE|THE|FOR|WITH|TO)$/;

/**
 * The rest of a number that goes on after a space or a spaced dash: "AR1900C 01713", "AEX 141", "LSV B 129", "CB750 - 1077763", "4548 V".
 * A piece is taken when it holds a digit, when it is up to four capitals before such a piece, or when it is a short letter suffix that
 * closes the number (the catalogue prints "0427 GT" and "B45 CW" on its own chassis line). It stops at a bracket, at a word, at "60 of 448",
 * and at a model code the title has already given ("Triumph T100R Frame no. XC07033 T100R").
 *
 * A number that goes on is returned without its separators, the spelling vehicles.vin holds: on 2026-12-24, 198 live rows held such a
 * number joined and 1 with its space, and holders are looked up by exact text (vinHolder.ts).
 */
function restOfNumber(first: string, after: string, before: string): string {
  const named = new Set(before.toUpperCase().split(/[^A-Z0-9]+/));
  let number = first, rest = after;
  for (;;) {
    const m = rest.match(/^(\s+[-\u2013*]\s+|\s+)((?:[A-Z]{1,4}\s+)?)([A-Z0-9*][A-Z0-9*./-]*)(?![A-Za-z0-9])(?!\s+of\s)/);
    if (!m || !/\d/.test(m[3]) || NOT_NUMBER.test(m[2].trim())) break;
    if (/\d{3}/.test(number) && /^[A-Z]+\d|^\d+[A-Z]/.test(m[3]) && named.has(m[3])) break;
    number += ` ${m[2]}${m[3]}`;
    rest = rest.slice(m[0].length);
  }
  const suffix = rest.match(/^\s+([A-Z]{1,3}(?:\/[A-Z]{1,3})?)(?=\s*(?:$|\(|Engine\b|Reg))/i)?.[1];
  if (suffix && /\d/.test(number) && suffix === suffix.toUpperCase() && !NOT_NUMBER.test(suffix)) number += ` ${suffix}`;
  return number === first ? first : number.replace(/[^A-Z0-9]/gi, "");
}

/** The next label printed against the number: "Frame no. 3484086/Engine no. CDH4086B", "Frame no. 1935Gearbox No. IN 24583". */
const GLUED_LABEL = /(\d)\/?(?=(?:Engine|Gearbox|Body|Frame|Chassis|Registration)\s+no\b)/gi;

/** The chassis, VIN or frame number a title states. No digit is no number: "to be advised", "not visible", "Unable to locate". */
export function chassisInTitle(title: string): string | null {
  const text = title.replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;|\u00a0/gi, " ").replace(GLUED_LABEL, "$1 ");
  const patterns = [
    /Chassis\s+no(?:\.\s*|\s+)(?:(?:Chassis|Serial)\s+no\.?\s+)?([A-Z0-9*][A-Z0-9*./-]*)/i,
    /VIN[.:\s]+([A-HJ-NPR-Z0-9]{17})/i,
    /Frame\s+no(?:\.\s*|\s+)(?:Frame\s+no\.?\s+)?([A-Z0-9*][A-Z0-9*./-]*)/i,
  ];
  for (const pat of patterns) {
    const m = text.match(pat);
    if (!m) continue;
    const end = m.index! + m[0].length;
    const number = restOfNumber(m[1], text.slice(end), text.slice(0, m.index)).replace(/[./-]+$/, "").toUpperCase();
    if (/\d/.test(number)) return number;
  }
  return null;
}
