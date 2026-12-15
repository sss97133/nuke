// Leave every market drill, share link, and legacy entry (even one we
// don't recognise) with the existing router. Tracking tags are inert.
export function isDiscoveryHome(params: URLSearchParams) {
  for (const [key, value] of params) {
    if (key === 'tab' && (value === 'notebook' || value === 'discover' || value === 'archive')) continue;
    if (key === 'lot' && params.get('tab') === 'archive') continue;
    if (key === 'find' || key === 'fbclid' || key === 'gclid' || key.startsWith('utm_')) continue;
    return false;
  }
  return true;
}
