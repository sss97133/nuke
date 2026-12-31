// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { rememberServedHeading, servedHeading } from './servedHeading';

it('keeps the heading the server sent for its own address and no other', () => {
  const page = document.createElement('div');
  page.innerHTML = '<div id="root"><main><h1> 1973 Triumph TR-6 </h1></main></div>';
  rememberServedHeading(page, '/vehicle/a');
  expect(servedHeading('/vehicle/a')).toBe('1973 Triumph TR-6');
  expect(servedHeading('/vehicle/b')).toBeNull();
  page.innerHTML = '<div id="root"></div>';
  rememberServedHeading(page, '/vehicle/a');
  expect(servedHeading('/vehicle/a')).toBeNull();
});
