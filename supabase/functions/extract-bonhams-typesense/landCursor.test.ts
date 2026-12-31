// Run: deno test supabase/functions/extract-bonhams-typesense/
import { advance, startFrom } from './landCursor.ts';

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}

Deno.test('no cursor starts at page 1 of pass 0; a cursor starts on the page after it', () => {
  equal(startFrom(null), { pass: 0, page: 1 });
  equal(startFrom({ pass: 3, last_page: 591 }), { pass: 3, page: 592 });
});

Deno.test('a landed page moves the cursor to it', () => {
  equal(advance({ pass: 3, last_page: 591 }, { pass: 3, last_page: 592 }), { pass: 3, last_page: 592 });
  equal(advance(null, { pass: 0, last_page: 1 }), { pass: 0, last_page: 1 });
});

Deno.test('a wrap to page 1 of the next pass outranks the last page of the old pass', () => {
  equal(advance({ pass: 3, last_page: 682 }, { pass: 4, last_page: 1 }), { pass: 4, last_page: 1 });
});

Deno.test('a run behind the stored cursor leaves it where it is', () => {
  equal(advance({ pass: 3, last_page: 600 }, { pass: 3, last_page: 592 }), null);
  equal(advance({ pass: 4, last_page: 1 }, { pass: 3, last_page: 592 }), null);
});
