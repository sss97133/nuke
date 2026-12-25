// Run: deno test supabase/functions/_shared/identityMatch.test.ts
import { fillOnlyIdentity, identityConflict } from './identityMatch.ts';

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}

// The 50caf39a case: a BaT 1967 Chevrolet custom sport truck against the Barrett-Jackson docket car.
const bat = { year: 1967, make: 'Chevrolet', model: 'Custom Sport Truck', vin: null };
const bj = { year: 1967, make: 'Chevrolet', model: 'Corvette 427/435', vin: '194677S117588' };

Deno.test('a Corvette docket car is not the BaT sport truck', () => {
  equal(identityConflict(bat, bj)?.startsWith('model'), true);
});

Deno.test('a different VIN is a different car, whatever else matches', () => {
  equal(identityConflict({ ...bj, vin: '194677S100001' }, bj)?.startsWith('vin'), true);
});

Deno.test('the same car passes, and missing values never disagree', () => {
  equal(identityConflict(bj, { ...bj }), null);
  equal(identityConflict({ year: 1967, make: 'chevrolet', model: 'corvette', vin: null }, bj), null);
  equal(identityConflict({ year: null, make: null, model: null, vin: null }, bj), null);
  equal(identityConflict(bj, { year: 1968, make: 'Chevrolet', model: 'Corvette Convertible', vin: null }), null);
});

Deno.test('a different make or year is refused', () => {
  equal(identityConflict(bj, { ...bj, make: 'Ford' })?.startsWith('make'), true);
  equal(identityConflict(bj, { ...bj, year: 1972 })?.startsWith('year'), true);
});

Deno.test('one name cut in two places is the same car; year and VIN still decide', () => {
  const a = { year: 1949, make: 'Willys', model: 'Overland Jeepster', vin: null }, b = { year: 1949, make: 'Willys-Overland', model: 'Jeepster', vin: null };
  equal(identityConflict(a, b), null);
  equal(identityConflict(b, a), null);
  equal(identityConflict(a, { ...b, year: 1955 })?.startsWith('year'), true);
  equal(identityConflict({ ...a, vin: 'VJ312345' }, { ...b, vin: 'VJ354321' })?.startsWith('vin'), true);
  equal(identityConflict(a, { ...b, model: 'Station Wagon' })?.startsWith('make'), true);
  equal(identityConflict({ ...a, model: null }, b)?.startsWith('make'), true);
});

Deno.test('identity fields are fill-only; other fields pass', () => {
  equal(fillOnlyIdentity({ year: 1967, make: 'Chevrolet', model: 'Corvette', vin: 'X1234', color: 'red' }, { year: 1967, make: 'Chevrolet', model: null, vin: null }),
    { model: 'Corvette', vin: 'X1234', color: 'red' });
});

// With one full VIN on both sides. Every pair is a real one from the refused lots (extract-bonhams, import-pcarmarket-listing).
type Side = [number | null, string | null, string | null];
const pair = (vin: string | null, a: Side, b: Side, other: string | null = vin) => {
  const x = { year: a[0], make: a[1], model: a[2], vin }, y = { year: b[0], make: b[1], model: b[2], vin: other };
  const there = identityConflict(x, y), back = identityConflict(y, x);
  equal(there === null, back === null); // which side is on file does not matter
  return there;
};
const SAME: Array<[string, Side, Side]> = [
  ['VF7AZKA00KA292257', [1988, 'Citroen', '2cv'], [1988, 'Citroën', '2CV']],
  ['WDB10704212015462', [1983, 'Mercedes-Benz', '280 sl cabriolet'], [1983, 'Mercedes-Benz', '280SL Convertible']],
  ['WDB1240361C163176', [1994, 'Mercedes-Benz', 'E 500 Saloon'], [1994, 'Mercedes-Benz', 'E500 Berline']],
  ['SAJTW484XLC175032', [1990, 'Jaguar', 'Xjs'], [1990, 'Jaguar', 'XJ-S V12 Convertible']],
  ['WP0ZZZ96ZPS815626', [1993, 'Porsche', '968 Clubsport'], [1993, 'Porsche', '968 Club Sport Coupé']],
  ['1ZA1010301A000012', [1995, 'Autech', 'Zagato Gavia'], [1995, 'Autech Gavia', 'Zagato Coupé']],
  ['WBABB12040EB96582', [1992, 'BMW', '325i convertible'], [1992, 'One lady', 'owner from new,1992 BMW 325i Convertible']],
  ['1FAFP42X51F213442', [2001, 'One Owner', 'from new,2001 ford mustang bullitt gt coupé'], [2001, 'Ford', 'Mustang Bullitt GT Coupé']],
];
const APART: Array<[string, Side, Side, string]> = [
  ['SCBCE63W94C022751', [2008, 'Bentley', 'continental gt speed'], [2004, 'Bentley', 'Continental GT Coupé'], 'year'],
  ['SBM14FCA5LW004053', [2020, 'McLaren', '720S Spider'], [2012, 'Vanderbeck', 'Dragster'], 'make'],
  ['SAJJNACW3CC123391', [1985, 'Jaguar', 'xj-s he 7.0-litre lister cabriolet'], [1985, 'Lister', 'Jaguar XJ-S HE 7.0-Litre MkIII Cabriolet'], 'make'],
  ['WP0AB0919ES121843', [1984, 'Porsche', '911'], [1984, 'RUF Modified', 'Porsche 911 RUF RSR'], 'make'],
  ['WBAHL83527DT89448', [2007, 'Alpina', 'B7'], [2007, 'BMW', 'Alpina B7'], 'make'],
  ['2B4GK25K8MR158903', [1991, 'Dodge', 'Caravan'], [1991, 'Peter Max', 'Custom Dodge Caravan'], 'make'],
  ['VG55BR00002224331', [2004, 'Jaguar', 'racing mbk yq50 nitro paddock bike'], [2004, 'MBK Jaguar', 'Nitro (YO50) Moped'], 'make'],
  ['SCBZS0000ACH01017', [1980, 'Bentley', 'mulsanne saloon'], [1980, 'The ex Rolls Royce', 'Motors Ltd first production model,1980 Bentley Mulsanne Saloon'], 'make'],
  ['SCFDAM2C7RBL60169', [null, 'One Owner', null], [1997, 'Aston Martin', 'Virage Volante 2+2 Convertible'], 'make'],
  ['SALLDHFS8AA797848', [1998, 'Rover', 'Defender 90'], [1998, 'Land Rover', 'Defender 90'], 'make'],
  ['WP0CA2A19FS800123', [2015, 'Porsche', '911 Turbo'], [2015, 'Porsche', '918 Spyder'], 'model'],
];

Deno.test('one full VIN on both sides: how the name is written is not a conflict', () => {
  for (const [vin, a, b] of SAME) equal([b, pair(vin, a, b)], [b, null]);
});

Deno.test('one full VIN on both sides: another maker, year or model is still refused', () => {
  for (const [vin, a, b, why] of APART) equal([b, pair(vin, a, b)?.split(' ')[0]], [b, why]);
});

Deno.test('without one full VIN on both sides the names are still compared as written', () => {
  for (const [vin, a, b] of SAME) {
    for (const [x, y] of [[null, null], [vin, null], [null, vin], ['YD12456', 'YD12456'], ['AMLVANTAGEV12RS01', 'AMLVANTAGEV12RS01'], ['11111111111111111', '11111111111111111']]) {
      equal(/^(make|model) /.test(String(pair(x, a, b, y))), true);
    }
    equal(pair(vin, a, b, vin.slice(0, 13) + '9999')?.startsWith('vin'), true);
  }
});
