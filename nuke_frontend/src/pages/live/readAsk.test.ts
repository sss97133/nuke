import { describe, expect, it } from 'vitest';
import { plainAsk, readAsk } from './readAsk';

const scout = { make: 'International', family: 'scout', ask: 10000, model_year: 1977, state: 'AZ' };
describe('readAsk', () => {
  it('reads a price, a decade, a place and what is left', () => expect(readAsk('show me broncos under $15k from the 70s in Arizona', null)).toEqual({ max: 15000, from: 1970, to: 1979, state: 'AZ', q: ['bronco'] }));
  it('keeps no rust as one phrase', () => expect(readAsk('no rust blazers', null)).toEqual({ q: ['no rust', 'blazer'] }));
  it('reads what is under the glass', () => { expect(readAsk('more like this', scout)).toEqual({ make: 'International', family: 'scout' }); expect(readAsk('cheaper', scout)).toEqual({ max: 7000 }); });
  it('clears on request', () => expect(readAsk('surprise me', scout)).toEqual({}));
});

describe('plainAsk', () => {
  it('takes a plain request as the filter, without an agent', () => {
    expect(plainAsk('show me the broncos')).toEqual({ q: ['bronco'] });
    expect(plainAsk('no rust trucks under 15k')).toMatchObject({ max: 15000, q: ['no rust'] });
  });
  it('leaves questions and judgements to the agent', () => {
    for (const said of ['how many broncos sold last month', 'show me the cheapest bronco', 'show me what my blazer is worth', 'broncos?', 'hello', 'show me']) expect(plainAsk(said)).toBeNull();
  });
});
