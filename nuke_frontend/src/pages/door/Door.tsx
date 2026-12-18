import { useAuth } from '../../hooks/useAuth';
import { usePageTitle } from '../../hooks/usePageTitle';
import { PrefetchLink } from '../../components/PrefetchLink';
import { ARRIVALS, toolsFor, type Tool } from '../../tools/registry';
import { clockLabel, nameOf, type Find } from '../market/homeFinds';
import { sourceName } from '../market/useCapturedListings';
import { useDiscovery } from '../market/useDiscovery';
import { useFindsHistory } from '../market/useFinds';
import './Door.css';

function focusCommand() {
  document.dispatchEvent(new CustomEvent('nuke:focus-command'));
}

function Story({ item, now, hook }: { item: Find; now: number; hook?: boolean }) {
  const name = nameOf(item);
  const line = hook && item.headline && item.headline !== name ? item.headline : null;
  return (
    <PrefetchLink className="door-row" to={'/vehicle/' + item.id}>
      {line ? <span className="door-headline">{line}</span> : null}
      <span className={line ? 'door-name' : 'door-headline'}>{name}</span>
      <span className="door-basis">{sourceName(item.source)} · {clockLabel(item, now)}</span>
    </PrefetchLink>
  );
}

function Feed({ viewer }: { viewer: string }) {
  const { board, classifieds, lead, sections, now, retry } = useDiscovery(viewer);
  const waiting = (board.isLoading || classifieds.isLoading) && lead.length === 0 && sections.length === 0;
  const failed = (board.isError || classifieds.isError) && lead.length === 0 && sections.length === 0;
  return (
    <>
      <div className="door-lead">
        <p className="door-kicker">On the boards now</p>
        {waiting && <p className="door-status" role="status">Reading</p>}
        {failed && <p className="door-status" role="alert">The boards did not answer.</p>}
        {lead.map((item) => <Story key={item.key} item={item} now={now} hook />)}
      </div>
      <aside className="door-side" aria-label="Tools">
        <ToolShelf />
      </aside>
      <div className="door-rest">
        {sections.filter((section) => section.theme !== 'classified' && section.theme !== 'closing').map((section) => (
          <section key={section.theme} aria-label={section.title}>
            <h2 className="door-section-title">{section.title}</h2>
            {section.items.map((item) => <Story key={item.key} item={item} now={now} />)}
          </section>
        ))}
        {(board.isError || classifieds.isError) && !failed && (
          <button type="button" className="door-retry" onClick={retry}>Try the boards again</button>
        )}
        {failed && <button type="button" className="door-retry" onClick={retry}>Try again</button>}
      </div>
    </>
  );
}

function ToolControl({ tool }: { tool: Tool }) {
  const body = (
    <>
      <span className="door-tool-label">{tool.label}</span>
      <span className="door-tool-gives">{tool.gives}</span>
    </>
  );
  if (tool.action === 'focus-command') {
    return <button type="button" className="door-tool" onClick={focusCommand}>{body}</button>;
  }
  return <PrefetchLink className="door-tool" to={tool.to || '/'}>{body}</PrefetchLink>;
}

function ToolShelf() {
  const { user } = useAuth();
  const tools = toolsFor('door').filter((tool) => !tool.session || user);
  const groups = ARRIVALS.map((group) => ({
    ...group,
    tools: tools.filter((tool) => tool.arrival === group.id).sort((a, b) => a.doorOrder - b.doorOrder),
  })).filter((group) => group.tools.length);
  return (
    <>
      {groups.map((group) => (
        <section key={group.id} aria-label={group.label}>
          <h2 className="door-group-label">{group.label}</h2>
          {group.tools.map((tool) => <ToolControl key={tool.id} tool={tool} />)}
        </section>
      ))}
    </>
  );
}

export default function Door() {
  const { key } = useFindsHistory();
  usePageTitle('Nuke');
  return (
    <div className="door">
      <div className="door-grid">
        {key ? <Feed viewer={key} /> : (
          <>
            <p className="door-status" role="status">Reading</p>
            <aside className="door-side" aria-label="Tools"><ToolShelf /></aside>
          </>
        )}
      </div>
    </div>
  );
}
