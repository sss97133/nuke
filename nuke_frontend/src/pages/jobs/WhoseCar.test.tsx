// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { activityFrom } from '../../components/layout/activity';
import type { WhoseCarQuestion } from './jobsReaders';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
import { WhoseCar, hintLine, workLine } from './WhoseCar';

// The contract's own shape (test_whose_car_question.sql), with made-up cars.
const q = (n: number, text: string, from: string, until: string, sessions: number, more: Partial<WhoseCarQuestion> = {}): WhoseCarQuestion =>
  ({ kind: 'whose_car', ref_id: `car-${n}`, from, until, sessions, missing: 'owner', photo: null, vehicle_label: { text }, on_file: [], ...more });
const bronco = q(1, '1969 Ford Bronco', '2024-03-01', '2025-04-26', 54, { on_file: [{ name: 'Fixture Motors', as: 'owner' }] });
const pickup = q(2, '1985 Toyota Pickup', '2023-01-06', '2023-01-30', 5, { missing: 'arrival' });
const roadster = q(3, '1932 Ford Roadster', '2025-05-05', '2025-05-05', 1);
const open = { cars: 3, sessions: 60, items: [bronco, pickup, roadster] };

let host: HTMLDivElement, root: Root;
const button = (text: string) => [...host.querySelectorAll('button')].find(b => b.textContent === text);
const click = async (text: string) => { await act(async () => button(text)!.click()); };
const show = async (questions: unknown = open) => { await act(async () => root.render(<WhoseCar questions={questions as typeof open} asOf="2026-12-31T08:21:00Z" />)); };
const answers = (reply: object) => rpc.mockResolvedValueOnce({ data: reply, error: null });
const sent = (n: number) => rpc.mock.calls[n][1] as Record<string, string | null>;

beforeEach(() => {
  (globalThis as unknown as Record<string, unknown>).IS_REACT_ACT_ENVIRONMENT = true;
  rpc.mockReset();
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });

it('says what the work was and what the record already says', () => {
  expect([bronco, pickup, roadster].map(workLine)).toEqual(['54 sessions, Mar 2024 to Apr 2025', '5 sessions in Jan 2023', '1 session in May 2025']);
  expect([bronco, pickup, roadster].map(hintLine)).toEqual(['On file: Fixture Motors as owner.', 'On record as yours later.', null]);
});

it('files the answer and asks about the next car', async () => {
  await show();
  expect(host.textContent).toContain('1969 Ford Bronco');
  answers({ settled: 54, cars_left: 2, next: pickup });
  await click('Not mine');
  expect(rpc.mock.calls[0][0]).toBe('answer_whose_car');
  expect(sent(0)).toMatchObject({ p_vehicle_id: 'car-1', p_from: '2024-03-01', p_until: '2025-04-26', p_whose: 'other', p_changed_on: null });
  expect(host.textContent).toContain('1969 Ford Bronco: not yours. 54 sessions settled.');
  expect(host.querySelector('h3')?.textContent).toBe('1985 Toyota Pickup');
  answers({ settled: 0, cars_left: 0, next: null });
  await click("I don't know");
  expect(host.textContent).toContain("1985 Toyota Pickup: you don't know.");
  expect(host.textContent).toContain('That was the last one.');
});

it('takes an answer back and asks again', async () => {
  await show();
  answers({ settled: 54, cars_left: 2, next: pickup });
  await click('Mine');
  answers({ settled: 0, cars_left: 3, next: bronco });
  await click('Take back');
  expect(sent(1)).toMatchObject({ p_vehicle_id: 'car-1', p_whose: 'take_back' });
  expect(host.querySelector('h3')?.textContent).toBe('1969 Ford Bronco');
  expect(host.textContent).not.toContain('settled');
});

it('says why an answer did not go through and sends it again under the same id', async () => {
  await show();
  rpc.mockResolvedValueOnce({ data: null, error: { message: 'no work of yours on this car on those days' } });
  await click('Mine');
  expect(host.querySelector('[role=alert]')?.textContent).toBe('no work of yours on this car on those days');
  expect(host.querySelector('h3')?.textContent).toBe('1969 Ford Bronco');
  answers({ settled: null, cars_left: 2, next: pickup });
  await click('Mine');
  expect(sent(1).p_request_id).toBe(sent(0).p_request_id);
  expect(host.textContent).toContain('1969 Ford Bronco: yours. Your record follows within the hour.');
});

it('takes about when it changed hands', async () => {
  await show();
  await click('It changed hands');
  const day = host.querySelector<HTMLInputElement>('input[type=date]')!;
  expect([day.min, day.max]).toEqual(['2024-03-02', '2025-04-26']);
  day.value = '2024-09-15';
  answers({ settled: 54, cars_left: 2, next: roadster });
  await act(async () => host.querySelector('form')!.dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })));
  expect(sent(0)).toMatchObject({ p_whose: 'own', p_changed_on: '2024-09-15' });
  expect(host.textContent).toContain('1969 Ford Bronco: yours from about Sep 2024.');
  // One day of work can't have had two owners.
  expect(host.querySelector('h3')?.textContent).toBe('1932 Ford Roadster');
  expect(button('It changed hands')).toBeUndefined();
});

it('shows nothing when nothing is open, and leaves out a question it has no answers for', async () => {
  for (const nothing of [null, { cars: 0, sessions: 0, items: [] }, { cars: 1, sessions: 3, items: [{ ...bronco, kind: 'whose_shop' }] }]) {
    await show(nothing);
    expect(host.textContent).toBe('');
  }
});

it('is listed in the header without being counted', () => {
  const activity = activityFrom({ items: [], questions: open }, null, 0, []);
  expect(activity.count).toBe(0);
  expect(activity.items).toEqual([{ key: 'question:whose_car', group: 'question', title: 'Whose car was it?', detail: '3 cars to answer', href: '/work' }]);
  expect(activityFrom({ items: [] }, null, 0, []).items).toEqual([]);
});
