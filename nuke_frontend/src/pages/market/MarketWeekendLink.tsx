import { ArrowRight, ChartNoAxesColumn } from 'lucide-react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { Text } from '../../kit';
import './MarketWeekendLink.css';

// An editorial entry, independent of today's board or a listing refresh.
export function MarketWeekendLink({ onOpen }: { onOpen?: () => void }) {
  return <PrefetchLink className="market-weekend-link" to="/?tab=market&view=weekend&week=2026-12-27" onClick={onOpen}>
    <ChartNoAxesColumn aria-hidden="true" size={22} />
    <span>
      <Text role="label">Bring a Trailer · Christmas 2026</Text>
      <Text role="measure">Did the holiday bidders leave?</Text>
    </span>
    <ArrowRight aria-hidden="true" size={20} />
  </PrefetchLink>;
}
