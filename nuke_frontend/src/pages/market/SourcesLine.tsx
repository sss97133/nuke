import { useEffect, useState } from 'react';
import { Text } from '../../kit';
import { readLiveTree, type LiveTree } from './liveSourceTree';
import './LiveSourceTree.css';

/** One line at the top of the market page: how much is open and where, and a press that goes down to the tree. */
export default function SourcesLine() {
  const [tree, setTree] = useState<LiveTree | null | undefined>(undefined);
  useEffect(() => {
    let live = true;
    void readLiveTree().catch(() => null).then((t) => { if (live) setTree(t); });
    return () => { live = false; };
  }, []);
  // The line keeps its height while it is read, so the map below does not move when it arrives.
  if (tree === undefined) return <div className="sources-line" aria-hidden="true" />;
  if (!tree || tree.live === 0) return null;
  const top = tree.groups.flatMap((g) => g.sources).sort((a, b) => b.live - a.live).slice(0, 3).map((s) => s.name);
  const rest = tree.sources - top.length;
  return <button type="button" className="sources-line"
    onClick={() => document.querySelector('.live-sources, .market-sources')?.scrollIntoView({ behavior: 'smooth', block: 'start' })}>
    <span className="sources-line__words"><Text role="label">{tree.live.toLocaleString('en-US')} listings open now</Text>
    <Text role="caption">{top.join(', ')}{rest > 0 ? ` and ${rest} more ${rest === 1 ? 'source' : 'sources'}` : ''}</Text></span>
    <span className="live-tree__twist sources-line__down" aria-hidden="true" />
  </button>;
}
