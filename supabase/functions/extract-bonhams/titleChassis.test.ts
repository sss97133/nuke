// Run: deno test supabase/functions/extract-bonhams/
import { chassisInTitle } from '../_shared/bonhamsChassis.ts';
import { parseBonhamsName, pickChassis } from './lotPage.ts';
import { chassisCutShort } from '../_shared/shortChassis.ts';

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}

Deno.test('a lot title gives its whole chassis number and the car before it', () => {
  const p = parseBonhamsName('1977 Ferrari 512 BB Chassis no. F102BB 20961 Engine no. F102BOOO 00063');
  equal([p.year, p.make, p.chassis, p.cleanTitle], [1977, 'Ferrari', 'F102BB20961', '1977 Ferrari 512 BB']);
  equal(parseBonhamsName('1954 Alfa Romeo 1900C Chassis no. AR1900C <I>*01713*</I>').chassis, 'AR1900C01713');
  equal(parseBonhamsName('c.1905 Humber (Coventry) 8/10hp Tourer Chassis no. C 355 Engine no. 843').chassis, 'C355');
});

Deno.test('a chassis line without a number still ends the title', () => {
  const p = parseBonhamsName('1967 Aston Martin DB6 Sports Saloon Project Chassis no. not UK registered');
  equal([p.chassis, p.cleanTitle], [null, '1967 Aston Martin DB6 Sports Saloon Project']);
});

Deno.test('a label printed against the number is not part of it', () => {
  equal(chassisInTitle('1925 AJS 350cc Frame no. 3484086/Engine no. CDH4086B'), '3484086');
  equal(chassisInTitle('1938 Brough Superior SS100 Frame no. 1935Gearbox No. IN 24583 Engine no. BSX-1031'), '1935');
});

Deno.test('a word from the page or the URL is no chassis number', () => {
  equal(pickChassis('NOT', 'NOT-UK-REGISTERED'), null);
  equal(pickChassis('NOT', null), null);
  equal(pickChassis(null, 'OH10056'), 'OH10056');
});

Deno.test('cut short means the title states a longer number, not that a model code follows it', () => {
  const t = '1977 Ferrari 512 BB Chassis no. F102BB 20961 Engine no. F102BOOO 00063';
  equal(chassisCutShort(t, 'F102BB'), true);
  equal(chassisCutShort(t, 'F102BB20961'), false);
  equal(chassisCutShort('1968 Triumph 490cc T100R Daytona Frame no. H65917 T100R Engine no. T100R H65917', 'H65917'), false);
});
