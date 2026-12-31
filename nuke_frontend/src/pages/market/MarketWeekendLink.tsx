import { ArrowRight } from 'lucide-react';
import { OrgLogo } from '../../components/common/OrgLogo';
import { resolveSourceLogo } from '../../kit/sourceLogo';
import { sourceLogoInk } from './sourceLogoInk';
import { PrefetchLink } from '../../components/PrefetchLink';
import { Text } from '../../kit';
import './MarketWeekendLink.css';

// An editorial entry, independent of today's board or a listing refresh.
export function MarketWeekendLink({ onOpen }: { onOpen?: () => void }) {
  const logo = resolveSourceLogo('bat');
  return <PrefetchLink className="market-weekend-link" to="/?tab=market&view=weekend&week=2026-12-27" onClick={onOpen}>
    {logo && <span aria-hidden="true" data-ink={sourceLogoInk(logo)}>
      <OrgLogo logoUrl={logo} businessName="Bring a Trailer" businessType="auction_house" variant="logo" size={28} maxWidth={44} />
    </span>}
    <span>
      <Text role="label">Bring a Trailer · Christmas 2026</Text>
      <Text role="measure">Bidding and sales</Text>
    </span>
    <ArrowRight aria-hidden="true" size={20} />
  </PrefetchLink>;
}
