// Does an incoming lot describe the same car as the vehicle it was resolved to? Used before a writer puts a lot's
// identity fields, photos or episodes on an existing vehicle. Identity fields (year, make, model, vin) on a resolved
// vehicle are fill-only; when the incoming lot disagrees, the write is refused and a revision item is recorded
// (missing: identity_match, reason: different_car, next action: relink). Pure; tested in identityMatch.test.ts.
// Cause: extract-barrett-jackson resolved a vehicle by VIN or URL and overwrote it with the docket car, so a BaT 1967
// Chevrolet custom sport truck (50caf39a) carried a Corvette 427/435 VIN, a B-J URL and B-J photos (2026-10-15).

export interface Identity {
  year?: number | null;
  make?: string | null;
  model?: string | null;
  vin?: string | null;
}

const norm = (s: unknown) => String(s ?? '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
const vinKey = (s: unknown) => String(s ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '');

/** Make and model as one string, so where a parser cut the name between them does not matter. */
const wholeName = (i: Identity) => norm(`${i.make} ${i.model}`).replaceAll(' ', '');

/** First model word that carries meaning ("corvette 427/435" -> "corvette"); numbers-only tokens are not a model. */
function modelWords(model: string): string[] {
  return norm(model).split(' ').filter((w) => w.length > 1 && !/^\d+$/.test(w));
}

/** The comparison by name alone. A shared VIN does not help here: see identityConflict. */
function nameConflict(existing: Identity, incoming: Identity): string | null {
  const ev = vinKey(existing.vin);
  const iv = vinKey(incoming.vin);
  if (ev && iv && ev !== iv) return `vin ${ev} vs ${iv}`;
  // One name split in two places ("Willys" + "Overland Jeepster", "Willys-Overland" + "Jeepster") is one name.
  const sameName = Boolean(existing.make && existing.model && incoming.make && incoming.model) && wholeName(existing) === wholeName(incoming);
  if (!sameName && existing.make && incoming.make && norm(existing.make) !== norm(incoming.make)) return `make ${norm(existing.make)} vs ${norm(incoming.make)}`;
  if (existing.year && incoming.year && Math.abs(Number(existing.year) - Number(incoming.year)) > 1) return `year ${existing.year} vs ${incoming.year}`;
  if (!sameName && existing.model && incoming.model) {
    const a = modelWords(existing.model);
    const b = modelWords(incoming.model);
    // Different when both name a model and share no word ("custom sport truck" vs "corvette 427/435").
    if (a.length && b.length && !a.some((w) => b.includes(w))) return `model ${norm(existing.model)} vs ${norm(incoming.model)}`;
  }
  return null;
}

// With one full VIN on both sides, how the name is written is not a conflict: accents ("Citroën"), spacing ("280SL"), extra words
// in the make ("Audi Quattro"), or a headline read as the make ("one lady" owner from new, 1992 BMW 325i). 43 of 131
// refused Bonhams rows were this, against the car holding the same VIN (2026-12-25). A different maker, year or model is still refused.

/** Makers and tuners. This list only ever refuses: a name in it is never treated as an extra word or as a headline. */
const MAKERS = new Set(('ac|alfa romeo|allard|alpina|alpine|alvis|amg|aston martin|auburn|audi|austin|austin healey|backdraft|bentley|bmw|brabham|brabus|' +
  'bristol|bugatti|buick|cadillac|caterham|chevrolet|chrysler|citroen|daimler|datsun|delorean|de tomaso|dodge|ferrari|fiat|ford|gmc|' +
  'harley davidson|healey|honda|indian|jaguar|jeep|jensen|koenigsegg|lagonda|lamborghini|lancia|land rover|lincoln|lister|lola|lotus|maserati|mazda|mclaren|' +
  'mercedes|mercury|mg|mini|mitsubishi|morgan|nissan|norton|opel|packard|pagani|peugeot|plymouth|pontiac|porsche|renault|riley|rolls royce|' +
  'rover|ruf|saab|shelby|singer|subaru|sunbeam|toyota|triumph|tvr|vauxhall|volkswagen|volvo').split('|'));
/** What a sale headline starts with, and a maker's name does not. */
const HEADLINE = /^(the|a|an|one|two|three|only|just|ex|from|formerly|first|last|sold|property|offered|single|believed|matching|over)$/;

const plain = (s: unknown) => norm(String(s ?? '').normalize('NFD').replace(/\p{M}+/gu, ''));
const words = (s: unknown) => plain(s).split(' ').filter(Boolean);
const squash = (s: unknown) => plain(s).replaceAll(' ', '');
const hasRun = (all: string[], part: string[]) => part.length > 0 && ` ${all.join(' ')} `.includes(` ${part.join(' ')} `);
const makersIn = (w: string[]) => [...MAKERS].filter((m) => hasRun(w, m.split(' ')));

/** One complete VIN, written the same on both sides. A made-up number ("AMLVANTAGEV12RS01", all one digit) is not one. */
function sameFullVin(a: Identity, b: Identity): boolean {
  const v = String(a.vin ?? '').trim().toUpperCase();
  return v === String(b.vin ?? '').trim().toUpperCase() && /^[A-HJ-NPR-Z0-9]{13}\d{4}$/.test(v) && /[A-Z]/.test(v) && !/(.)\1{7}/.test(v);
}

/** The maker both sides name, or null when they name two or it cannot be told. */
function sharedMake(a: Identity, b: Identity): string[] | null {
  const x = words(a.make), y = words(b.make);
  if (squash(a.make) === squash(b.make)) return x;
  for (const [short, long] of [[x, y], [y, x]]) {
    // The longer make starts with the shorter one, and the words added name no other maker ("Rover" is not "Land Rover").
    if (short.length && !HEADLINE.test(short[0]) && hasRun(long.slice(0, short.length), short) && !makersIn(long).some((m) => !hasRun(short, m.split(' ')))) return short;
  }
  for (const [make, other] of [[x, b], [y, a]] as const) {
    // A headline read as the make: the real maker is in the rest of that name, no other maker is, and both sides state the year.
    if (!a.year || !b.year) break;
    if (!make.length || HEADLINE.test(make[0]) || !HEADLINE.test(words(other.make)[0] ?? '')) continue;
    const name = words(`${other.make} ${other.model ?? ''}`);
    if (hasRun(name, make) && !makersIn(name).some((m) => !hasRun(make, m.split(' ')))) return make;
  }
  return null;
}

/** The models share a word or a number of three digits or more once letters and digits are read apart ("280SL", "280 SL"). */
function sharedModel(a: Identity, b: Identity, make: string[]): boolean {
  const left = (i: Identity) => words(`${i.make ?? ''} ${i.model ?? ''}`).filter((w) => !make.includes(w) && !/^(19|20)\d\d$/.test(w));
  const x = left(a), y = left(b);
  if (!a.model || !b.model) return true; // a missing value never disagrees
  const parts = (w: string[]) => w.flatMap((t) => t.match(/[a-z]+|\d+/g) ?? []).filter((t) => /^\d/.test(t) ? t.length > 2 : t.length > 1 && !HEADLINE.test(t));
  const p = parts(y);
  if (parts(x).some((t) => p.includes(t))) return true;
  const [s, l] = [x.join(''), y.join('')].sort((m, n) => m.length - n.length);
  return s.length > 2 && l.startsWith(s); // "XJS" and "XJ-S V12"
}

/** null when the lot may be the same car; otherwise why not. Missing values never disagree (fill-only). */
export function identityConflict(existing: Identity, incoming: Identity): string | null {
  const conflict = nameConflict(existing, incoming);
  if (!conflict || !sameFullVin(existing, incoming)) return conflict;
  if (existing.year && incoming.year && Math.abs(Number(existing.year) - Number(incoming.year)) > 1) return conflict;
  const make = existing.make && incoming.make ? sharedMake(existing, incoming) : words(existing.make || incoming.make);
  return make && sharedModel(existing, incoming, make) ? null : conflict;
}

export const IDENTITY_FIELDS = ['year', 'make', 'model', 'vin'] as const;

/** An update payload with identity fields kept only where the vehicle has none. */
export function fillOnlyIdentity<T extends Record<string, unknown>>(update: T, existing: Identity): T {
  const out: Record<string, unknown> = { ...update };
  for (const f of IDENTITY_FIELDS) {
    const have = existing[f];
    if (have !== null && have !== undefined && String(have).trim() !== '') delete out[f];
  }
  return out as T;
}

// revision_reason must be in import_queue_revision_vocab; a different car is bad_data on identity_match (as the Bonhams,
// Broad Arrow, Gooding and eBay writers file it). 'different_car' was refused by that constraint on every insert.
export const REVISION_DIFFERENT_CAR = { missing: 'identity_match', reason: 'bad_data', next_action: 'relink' } as const;
