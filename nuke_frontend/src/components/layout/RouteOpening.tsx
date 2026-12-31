import { useLocation } from 'react-router-dom';
import { Masthead, Text } from '../../kit';
import { servedHeading } from '../../lib/servedHeading';

/** A page whose code or record has not arrived: the name the web server already sent for this address stays up, else nothing. */
export default function RouteOpening() {
  const name = servedHeading(useLocation().pathname);
  return <div style={{ minHeight: '100vh', background: 'var(--bg)' }}>
    {name && <div className="route-opening"><Masthead><Text role="entity" as="h1">{name}</Text></Masthead></div>}
  </div>;
}
