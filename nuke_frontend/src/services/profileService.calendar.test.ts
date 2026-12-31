import { beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ asked: [] as unknown[][], answer: { data: null as unknown, error: null as unknown } }));
vi.mock('../lib/supabase', () => ({ supabase: { rpc: async (...call: unknown[]) => { fixture.asked.push(call); return fixture.answer; } } }));
import { ProfileService } from './profileService';

beforeEach(() => { fixture.asked = []; fixture.answer = { data: null, error: null }; });

it('reads a calendar longer than the 1,000 rows the API hands out, whole and in one call', async () => {
  const day = (i: number) => new Date(Date.UTC(2020, 0, 1 + i)).toISOString().slice(0, 10);
  fixture.answer.data = Array.from({ length: 2100 }, (_, i) => ({ day: day(i), photos: 3, events: i % 2, work: 1, work_minutes: 40, work_cost: null, money_masked: true }));
  const days = await ProfileService.getContributionDays('fixture-person');
  expect(fixture.asked).toEqual([['get_user_contribution_calendar', { p_user_id: 'fixture-person' }]]);
  expect(new Set(days.map((d) => d.day)).size).toBe(2100);
  expect(days.filter((d) => d.kind === 'work')).toHaveLength(2100);
  expect(days.slice(0, 5)).toEqual([
    { day: '2020-01-01', kind: 'photo', n: 3 }, { day: '2020-01-01', kind: 'work', n: 1 },
    { day: '2020-01-02', kind: 'photo', n: 3 }, { day: '2020-01-02', kind: 'event', n: 1 }, { day: '2020-01-02', kind: 'work', n: 1 }]);
});

it('says when the calendar could not be read, and an empty one is empty', async () => {
  expect(await ProfileService.getContributionDays('fixture-person')).toEqual([]);
  fixture.answer.error = { code: '57014' };
  await expect(ProfileService.getContributionDays('fixture-person')).rejects.toEqual({ code: '57014' });
});
