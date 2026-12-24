#!/usr/bin/env node
// Which open pull request holds which file, and which agent wrote it. Five agents (Claude, Codex, Cursor, Grok, Muse)
// push to this repo; none of them signs up for work on a board, so the claims are read from open PRs instead.
//
// Before you change a file, ask GitHub who holds it (live, no database):
//   GH_TOKEN=$(gh auth token) node scripts/ci/pr-surfaces.mjs list <path> [<path>...]   every open PR that changes it
//   GH_TOKEN=$(gh auth token) node scripts/ci/pr-surfaces.mjs list                      files held by more than one lineage
//
// Workflow modes (.github/workflows/pr-surfaces.yml):
//   comment  On a PR event: lists the files this PR shares with open PRs of another lineage and keeps one marker
//            comment on the PR up to date. Warns only; never fails. Needs GH_TOKEN, PR, GITHUB_REPOSITORY.
//   sync     By hand only (workflow_dispatch; #4555 removed the 10-minute schedule to cut database load): reloads public.agent_work_surfaces through agent_work_surfaces_sync()
//            (migration 20261202093700). The views over it raise an error once the last sync is over 30 minutes old.
//            Needs GH_TOKEN, GITHUB_REPOSITORY, SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY.
//
// A stack is not a collision: two PRs are one lineage when one's base branch is the other's head, both sit on the
// same non-main base, or they share a commit (a branch cut from another agent branch). stack_key is the lowest PR
// number of the lineage.
//
//   GH_TOKEN=... GITHUB_REPOSITORY=owner/name PR=<n> node scripts/ci/pr-surfaces.mjs comment
//   GH_TOKEN=... GITHUB_REPOSITORY=owner/name SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/ci/pr-surfaces.mjs sync

import { openPrs, githubGql } from './migration-versions-vs-open-prs.mjs';

export const MARKER = '<!-- pr-surfaces -->';
const DEFAULT_BASE = 'main';

/** The agent that wrote a PR, from its commits and branch, or null when nothing names one. */
export function classifyAgent(pr) {
  const authors = (pr.commits || []).flatMap((c) => c.authors || []).map((a) => a.toLowerCase());
  const messages = (pr.commits || []).map((c) => c.message || '');
  if (authors.some((a) => a.includes('grok')) || /^grok\//i.test(pr.head || '')) return 'grok';
  if (authors.some((a) => a.includes('muse')) || /^muse\//i.test(pr.head || '')) return 'muse';
  if (authors.some((a) => a.includes('cursor')) || /^cursor\//i.test(pr.head || '')
    || messages.some((m) => /^co-authored-by:\s*cursor/im.test(m))) return 'cursor';
  if (/^codex\//i.test(pr.head || '') || authors.some((a) => a.includes('codex'))) return 'codex';
  if (messages.some((m) => /^co-authored-by:\s*claude/im.test(m))) return 'claude';
  return null;
}

/** stack_key per PR number: union of PRs that stack on each other or share a commit. */
export function stackKeys(prs) {
  const parent = new Map(prs.map((p) => [p.number, p.number]));
  const find = (n) => { while (parent.get(n) !== n) n = parent.get(n); return n; };
  const union = (a, b) => {
    const ra = find(a), rb = find(b);
    if (ra !== rb) parent.set(Math.max(ra, rb), Math.min(ra, rb));
  };
  const byHead = new Map(prs.map((p) => [p.head, p.number]));
  const byBase = new Map();
  const byOid = new Map();
  for (const p of prs) {
    if (p.base && byHead.has(p.base)) union(p.number, byHead.get(p.base));
    if (p.base && p.base !== DEFAULT_BASE) {
      if (byBase.has(p.base)) union(p.number, byBase.get(p.base)); else byBase.set(p.base, p.number);
    }
    for (const c of p.commits || []) {
      if (byOid.has(c.oid)) union(p.number, byOid.get(c.oid)); else byOid.set(c.oid, p.number);
    }
  }
  return new Map(prs.map((p) => [p.number, find(p.number)]));
}

/** One row per (file, PR), in the shape agent_work_surfaces_sync() takes. */
export function surfaceRows(prs) {
  const keys = stackKeys(prs);
  const rows = [];
  for (const p of prs) {
    const agent = classifyAgent(p);
    const seen = new Set();
    for (const f of p.files) {
      if (seen.has(f.path)) continue;
      seen.add(f.path);
      rows.push({
        surface: f.path, pr_number: p.number, branch: p.head, base_branch: p.base, agent,
        stack_key: keys.get(p.number), is_draft: !!p.isDraft, pr_updated_at: p.updatedAt,
      });
    }
  }
  return rows;
}

/** Files PR `self` shares with open PRs of another lineage: [{surface, others:[{pr, agent, updatedAt}]}]. */
export function overlapsFor(self, prs) {
  const rows = surfaceRows(prs);
  const mine = rows.filter((r) => r.pr_number === self);
  if (!mine.length) return [];
  const myKey = mine[0].stack_key;
  const bySurface = new Map();
  for (const r of rows) {
    if (r.stack_key === myKey) continue;
    if (!bySurface.has(r.surface)) bySurface.set(r.surface, []);
    bySurface.get(r.surface).push({ pr: r.pr_number, agent: r.agent, updatedAt: r.pr_updated_at });
  }
  return mine
    .filter((r) => bySurface.has(r.surface))
    .map((r) => ({ surface: r.surface, others: bySurface.get(r.surface).sort((a, b) => a.pr - b.pr) }));
}

/** The contention list from GitHub alone, same rule as v_surface_contention. */
export function contention(prs) {
  const by = new Map();
  for (const r of surfaceRows(prs)) {
    if (!by.has(r.surface)) by.set(r.surface, []);
    by.get(r.surface).push(r);
  }
  return [...by.entries()]
    .filter(([, rs]) => new Set(rs.map((r) => r.stack_key)).size > 1)
    .map(([surface, rs]) => ({ surface, prs: rs.map((r) => r.pr_number), agents: rs.map((r) => r.agent || '?') }))
    .sort((a, b) => b.prs.length - a.prs.length || a.surface.localeCompare(b.surface));
}

/** Every open PR that changes each path, one holder included: a file one PR holds is not contended but is taken. */
export function holders(paths, prs) {
  const rows = surfaceRows(prs);
  return paths.map((surface) => ({ surface, prs: rows.filter((r) => r.surface === surface).sort((a, b) => a.pr_number - b.pr_number) }));
}

export function commentBody(self, overlaps, { maxRows = 30 } = {}) {
  if (!overlaps.length) {
    return `${MARKER}\n**Shared files:** none. No other open PR outside this one's stack touches the files it changes.`;
  }
  const lines = [
    MARKER,
    `**Shared files:** this PR changes ${overlaps.length} file(s) that other open PRs also change. ` +
      'Stacked PRs (same base branch or shared commits) are left out. This is a warning, not a failure: ' +
      'read the other PR before you change the same lines, and merge the older one first when you can.',
    '',
    '| File | Other open PRs (agent) |',
    '|---|---|',
  ];
  for (const o of overlaps.slice(0, maxRows)) {
    lines.push(`| \`${o.surface}\` | ${o.others.map((x) => `#${x.pr} (${x.agent || 'unknown'})`).join(', ')} |`);
  }
  if (overlaps.length > maxRows) lines.push(`| … ${overlaps.length - maxRows} more | |`);
  lines.push('', 'Live list for every agent: `GH_TOKEN=$(gh auth token) node scripts/ci/pr-surfaces.mjs list <path>`.');
  return lines.join('\n');
}

async function rest(token, method, url, body) {
  const r = await fetch(`https://api.github.com${url}`, {
    method,
    headers: {
      Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'User-Agent': 'pr-surfaces',
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(30000),
  });
  if (!r.ok) throw new Error(`${method} ${url}: HTTP ${r.status}`);
  return r.status === 204 ? null : r.json();
}

async function upsertComment(token, repo, pr, body, hadOverlaps) {
  let existing = null;
  for (let page = 1; page <= 10 && !existing; page++) {
    const cs = await rest(token, 'GET', `/repos/${repo}/issues/${pr}/comments?per_page=100&page=${page}`);
    existing = cs.find((c) => (c.body || '').startsWith(MARKER)) || null;
    if (cs.length < 100) break;
  }
  if (existing) {
    if (existing.body === body) return existing.html_url;
    return (await rest(token, 'PATCH', `/repos/${repo}/issues/comments/${existing.id}`, { body })).html_url;
  }
  if (!hadOverlaps) return null; // nothing shared and nothing said before: stay quiet
  return (await rest(token, 'POST', `/repos/${repo}/issues/${pr}/comments`, { body })).html_url;
}

export async function main(mode, env = process.env, log = console, paths = [], gql = null) {
  const repo = String(env.GITHUB_REPOSITORY || (mode === 'list' ? 'sss97133/nuke' : ''));
  const [owner, name] = repo.split('/');
  if (!owner || !name || !(gql || env.GH_TOKEN)) { log.error('::error::GH_TOKEN and GITHUB_REPOSITORY are required'); return 1; }
  const prs = await openPrs(gql || githubGql(env.GH_TOKEN), owner, name, { detail: true });

  if (mode === 'comment') {
    const self = Number(env.PR);
    if (!Number.isInteger(self) || self <= 0) { log.error('::error::PR is required'); return 1; }
    const overlaps = overlapsFor(self, prs);
    for (const o of overlaps) {
      log.log(`::warning file=${o.surface}::also changed by open PR ${o.others.map((x) => `#${x.pr} (${x.agent || 'unknown'})`).join(', ')}`);
    }
    try {
      const url = await upsertComment(env.GH_TOKEN, repo, self, commentBody(self, overlaps), overlaps.length > 0);
      log.log(`${overlaps.length} shared file(s) with ${prs.length - 1} other open PRs${url ? `; comment ${url}` : ''}`);
    } catch (e) {
      log.log(`::warning::could not write the PR comment: ${e.message}`);
    }
    return 0;
  }

  if (mode === 'sync') {
    if (!env.SUPABASE_URL || !env.SUPABASE_SERVICE_ROLE_KEY) {
      log.error('::error::SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required'); return 1;
    }
    const rows = surfaceRows(prs);
    const r = await fetch(`${env.SUPABASE_URL}/rest/v1/rpc/agent_work_surfaces_sync`, {
      method: 'POST',
      headers: {
        apikey: env.SUPABASE_SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        p_rows: rows, p_open_prs: prs.length,
        p_run_ref: env.GITHUB_RUN_ID ? `${env.GITHUB_SERVER_URL || 'https://github.com'}/${repo}/actions/runs/${env.GITHUB_RUN_ID}` : null,
      }),
      signal: AbortSignal.timeout(60000),
    });
    const text = await r.text();
    if (!r.ok) { log.error(`::error::agent_work_surfaces_sync HTTP ${r.status}: ${text.slice(0, 300)}`); return 1; }
    const unknown = new Set(rows.filter((x) => !x.agent).map((x) => x.pr_number)).size;
    log.log(`synced ${text} rows from ${prs.length} open PRs; ${unknown} PRs with no agent named; ${contention(prs).length} contended files`);
    return 0;
  }

  if (mode === 'list') {
    const read = `read from GitHub ${new Date().toISOString()}, ${prs.length} open PRs`;
    if (paths.length) {
      for (const h of holders(paths, prs)) {
        const who = h.prs.map((r) => `#${r.pr_number}(${r.agent || '?'}, ${r.branch})`).join(' ');
        log.log(`${h.surface}\t${who || 'no open PR changes this file'}`);
      }
      log.log(read);
      return 0;
    }
    const shared = contention(prs);
    for (const c of shared) log.log(`${c.prs.length}\t${c.surface}\t${c.prs.map((n, i) => `#${n}(${c.agents[i]})`).join(' ')}`);
    log.log(`${shared.length} files held by more than one lineage; ${read}`);
    return 0;
  }

  log.error('::error::mode must be comment, sync or list');
  return 1;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  process.exit(await main(process.argv[2], process.env, console, process.argv.slice(3)));
}
