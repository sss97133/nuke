import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it } from 'vitest';
import { OdometerBadge } from './OdometerBadge';

describe('OdometerBadge', () => {
  it('shows the unit beside the digits', () => {
    const html = renderToStaticMarkup(<OdometerBadge mileage={52856} year={1973} />);
    expect(html).toContain('<span class="odometer-badge__unit" aria-hidden="true">mi</span>');
    expect(html).toContain('aria-label="Mileage: 52,856 miles"');
  });
});
