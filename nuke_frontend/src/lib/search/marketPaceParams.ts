// URL keys for an explicit chart inspection. Hover, text drafts and private filters
// never belong in a public link. An old drill must not follow a make/family change.
export const PACE_KEYS = ['paceDay', 'paceView', 'paceHouse', 'paceWithout', 'paceUnit', 'paceCheck', 'paceBasis', 'pacePeer'] as const;
export function clearPaceSelection(params: URLSearchParams) {
  for (const key of PACE_KEYS) params.delete(key);
}
