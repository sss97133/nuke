/** Why a simulated visitor's request must not reach the site, or null to let it through. Reads pass; writes, sign-in and analytics do not. */
export function blockedReason(method, url) {
  const u = new URL(url);
  if (/\/_vercel\/(insights|speed-insights)/.test(u.pathname)) return 'analytics';
  if (u.pathname.startsWith('/auth/v1/') && method !== 'GET') return 'auth';
  if (['GET', 'HEAD', 'OPTIONS'].includes(method)) return null;
  if (u.pathname.startsWith('/rest/v1/rpc/')) {
    const fn = u.pathname.slice('/rest/v1/rpc/'.length);
    return /^(record|set|insert|update|delete|submit|create|add|save|upsert|claim|log|track|mark)_/.test(fn) ? `write rpc ${fn}` : null;
  }
  if (u.pathname.startsWith('/rest/v1/') || u.pathname.startsWith('/storage/v1/')) return 'table or storage write';
  if (u.pathname.startsWith('/functions/v1/')) {
    const fn = u.pathname.slice('/functions/v1/'.length);
    return /(send|notify|sms|email|ingest|import|extract|create|submit|upload|checkout|stripe|register|sync)/.test(fn) ? `write function ${fn}` : null;
  }
  return null;
}
