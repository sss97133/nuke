import { describe, expect, it, vi } from 'vitest';

vi.mock('../lib/supabase', () => ({ supabase: {} }));
const { roleBegan } = await import('./myOrganizationsService');

describe('roleBegan', () => {
  it('says nothing when nobody said when the role began', () => {
    expect(roleBegan(null)).toBeNull();
    expect(roleBegan(undefined)).toBeNull();
  });
  it('shows the stored day itself, wherever it is read', () => {
    const shown = new Date(Date.UTC(2024, 0, 1)).toLocaleDateString(undefined, { timeZone: 'UTC' });
    expect(roleBegan('2024-01-01')).toBe(shown);
    expect(roleBegan('2024-01-01')).toContain('2024');
  });
});
