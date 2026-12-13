import { expect, it, vi } from 'vitest';
import { readAskBoard, type AskBoardQuery } from './useAskBoard';

const rpc = vi.hoisted(() => vi.fn(() => ({ abortSignal: async () => ({ data: { rows: [] } }) })));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));

it('pages the selected market on the server and keeps unscoped reads on the existing endpoint', async () => {
  const q: AskBoardQuery = { hours: 72, sort: 'position', band: false, point: null, radius: null, tier: 'under_5k' };
  const scope = { p_make: 'Chevrolet', p_family_id: 'family-key', p_family_name: null, p_model: null, p_year_min: 1973, p_year_max: 1987 };
  await readAskBoard(q);
  expect(rpc).toHaveBeenLastCalledWith('classified_ask_board', expect.not.objectContaining({ p_make: expect.anything() }));
  await readAskBoard({ ...q, scope }, 60);
  expect(rpc).toHaveBeenLastCalledWith('classified_ask_board_scoped',
    expect.objectContaining({ ...scope, p_sort: 'position', p_hours: 72, p_offset: 60, p_tier: 'under_5k' }));
});
