// The specification block of a Bonhams catalogue entry: short lines after the chassis and engine numbers, one fact a
// line ("5,439cc DOHC Supercharged V8 Engine", "6-Speed Manual Transaxle"). Only a line that is wholly an engine or a
// gearbox line is read; prose, titles ("2003 Peugeot 206 CC", "50cc Scooter") and condition scores are not. A value is
// the source's own line. Pure functions, tested in specBlock.test.ts.
import { extractOdometerFromText } from "../_shared/odometerText.ts";
import type { Odometer } from "../_shared/odometer.ts";

export interface BonhamsSpecs {
  engine: string | null;
  transmission: string | null;
  odometer: Odometer | null;
}

const MAX_LINE = 90;
const DISPLACEMENT = /^(?:approx(?:imately|\.)?\s+)?\d{1,3}(?:[,.]?\d{1,3})?(?:\.\d+)?\s*-?\s*(?:cc|cm3|cu\.?\s*in\.?|cubic[\s-]inch(?:es)?|cid|ci|lit(?:er|re)s?|l)\b/i;
const ENGINE_LAYOUT = /\b(?:v-?\s?\d{1,2}|w-?\d{1,2}|flat|inline|in-line|straight|opposed|boxer|(?:single|twin|two|three|four|five|six|eight|twelve|\d{1,2})[\s-]cyl(?:inder)?s?|rotary|wankel)\b/i;
const ENGINE_WORD = /\b(?:engine|motor|v-?twin)\b/i;
const GEARBOX = /^(?:[\w&'./-]+\s+){0,5}?(?:(?:\d{1,2}|two|three|four|five|six|seven|eight)[\s-]?speed\b[^.;:]*|(?:manual|automatic|sequential|pre-?selector|semi-automatic|planetary)\s+)(?:transmission|transaxle|gearbox)\b/i;
// A line about work done, a sale pitch or an option is not a statement of what is fitted.
const NOT_A_SPEC = /[:?!]|\b(?:rebuil\w*|rebuild|overhaul\w*|replac\w*|restor\w*|believed|original(?:ly)?|offered|available|option(?:al)?|desirable|rare|one of|with|matching|sought|new|correct|later|period|spare|includ\w*|total)\b/i;

const lines = (text: string): string[] =>
  text.split(/\r?\n/).map((l) => l.replace(/\u00a0/g, " ").replace(/^[\s•·*\u2022–-]+|[\s.,;*]+$/g, "").replace(/\s+/g, " ")).filter(Boolean);

export function engineLine(line: string): string | null {
  if (line.length > MAX_LINE || NOT_A_SPEC.test(line) || !DISPLACEMENT.test(line)) return null;
  return ENGINE_LAYOUT.test(line) || ENGINE_WORD.test(line) ? line : null;
}

export function gearboxLine(line: string): string | null {
  if (line.length > MAX_LINE || NOT_A_SPEC.test(line)) return null;
  return GEARBOX.test(line) ? line : null;
}

// "Less than 26,000 miles", "some 3,000 miles since the rebuild" are bounds and trips, not the odometer.
const BOUNDED = /(?:less|fewer|more)\s+than|under|over|below|approx\w*|circa|about|around|some|only\s+some|nearly|almost|barely|roughly|just\s+shy|believed|excess|c\.\s*$/i;
const SINCE_OTHER = /\b(?:since(?!\s+new)|in\s+the\s+(?:last|past|hands|ownership)|per\s+(?:year|annum)|a\s+year|annually|after|during|under\s+(?:his|her|their))\b/i;

// A catalogue's prose also quotes readings from the car's past ("In September 2014 at an indicated 10,830 miles"). A reading
// counts as the car's when it is a line of its own, or a sentence in the present tense that names no date.
const PAST = /\b(?:(?:18|19|20)\d{2}|january|february|march|april|june|july|august|september|october|november|december|at (?:that|the) time(?! of catalogu)|had|was|were|changed|replaced|later)\b/i;
const PRESENT = /\b(?:currently|now|today|displays? a total of|odometer (?:reads|displays|shows)|at the time of catalogu\w+)\b/i;
const STATED = /\b(?:odometer|mileage|from new|since new|original|documented|indicat\w*|showing|shows|displays?|reads?|reading|recorded)\b/i;

export function odometerLine(text: string): Odometer | null {
  for (const line of text.split(/\r?\n/)) {
    const own = line.trim().length <= MAX_LINE;
    for (const s of own ? [line] : line.split(/(?<=[a-z)][.!?])\s+(?=[A-Z])/)) {
      const od = extractOdometerFromText(s);
      if (!od || od.unit === null) continue;
      const flat = s.replace(/(\d)[,.\u00a0 ](?=\d{3}\b)/g, "$1");
      const at = flat.indexOf(String(od.value));
      if (at < 0 || BOUNDED.test(flat.slice(Math.max(0, at - 28), at)) || SINCE_OTHER.test(flat) || !STATED.test(flat)) continue;
      if (PAST.test(flat.replace(String(od.value), "")) || !(own || PRESENT.test(flat))) continue;
      return od;
    }
  }
  return null;
}

/** Engine, gearbox and odometer as the catalogue states them. Two different engine (or gearbox) lines: neither is used. */
export function parseBonhamsSpecs(text: string | null | undefined): BonhamsSpecs {
  if (!text) return { engine: null, transmission: null, odometer: null };
  const ls = lines(text);
  const only = (vals: (string | null)[]): string | null => {
    const set = new Map(vals.filter((v): v is string => !!v).map((v) => [v.toLowerCase(), v]));
    return set.size === 1 ? [...set.values()][0] : null;
  };
  return { engine: only(ls.map(engineLine)), transmission: only(ls.map(gearboxLine)), odometer: odometerLine(text) };
}
