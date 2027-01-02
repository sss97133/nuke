import { type ComponentProps, useEffect, useState } from 'react';
import { useLocation, useParams } from 'react-router-dom';
import { PublicDiscoveryLinks } from '../../components/PublicDiscoveryLinks';
import { Text } from '../../kit';
import SourcesBoard, { type SourcesScope } from './SourcesBoard';
import { LiveSourceTree } from './LiveSourceTree';
import { liveCounts, readLiveTree, type LiveTree } from './liveSourceTree';
import './LiveSourceTree.css';

type BoardProps = ComponentProps<typeof SourcesBoard>;
const REFRESH_MS = 5 * 60_000;

/**
 * Sources on the home page and at /sources: the live tree first, and the table of everything each source holds one press away.
 * A map drill (make, family, model) and a link to one source (/sources/<slug>, ?source=) keep the table, which answers those.
 * When the tree cannot be read the table stands in its place, as before.
 */
export default function SourcesSection(props: BoardProps = {}) {
  const { source } = useParams();
  const { search } = useLocation();
  const scope = typeof props.scope === 'string' ? { make: props.scope } : props.scope as SourcesScope | null | undefined;
  const tableOnly = !!(scope?.make || scope?.family || scope?.model || source || props.initialSource || new URLSearchParams(search).get('source'));
  const [tree, setTree] = useState<LiveTree | null>(null);
  const [failed, setFailed] = useState(false);
  const [table, setTable] = useState(false);
  useEffect(() => {
    let live = true;
    const load = () => { void readLiveTree().catch(() => null).then((t) => { if (live) { if (t) setTree(t); setFailed(!t); } }); };
    load();
    const timer = window.setInterval(load, REFRESH_MS);
    return () => { live = false; window.clearInterval(timer); };
  }, []);
  const counts = tree && tree.live > 0 ? liveCounts(tree) : null;
  if (tableOnly || (failed && !tree) || (tree && tree.live === 0)) return <SourcesBoard {...props} liveBySource={counts} />;
  if (!tree) return <section className="live-sources" aria-label="Sources" aria-busy="true"><Text role="caption">Reading sources…</Text></section>;
  return <section className="live-sources" aria-label="Sources">
    <div className="live-sources__head">
      <Text role="entity" as="h2">Sources</Text>
      <div className="live-sources__views" role="group" aria-label="View">
        <button type="button" className="live-tree__chip" aria-pressed={!table} onClick={() => setTable(false)}><Text role="label">Open now</Text></button>
        <button type="button" className="live-tree__chip" aria-pressed={table} onClick={() => setTable(true)}><Text role="label">Everything held</Text></button>
      </div>
    </div>
    {table ? <SourcesBoard {...props} liveBySource={counts} /> : <><LiveSourceTree tree={tree} /><PublicDiscoveryLinks /></>}
  </section>;
}
