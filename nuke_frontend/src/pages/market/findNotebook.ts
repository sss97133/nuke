import type { ArchiveStory } from './auctionArchiveStudy';
import { useEffect, useState } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useFindsHistory, useRecordStep } from './useFinds';
import { CANONICAL_APP_ORIGIN, getVehicleProfileUrl } from '../../hooks/usePageTitle';
import { descriptionFor, keyFor, nameOf, profileFromKey, sourcePaths, type Excerpt, type Find, type Project } from './homeFinds';
import { sourceLink, sourceName } from './useCapturedListings';
import { assessmentReceipt, shortAdQuote } from './projectRead';
import { listingCautions, sellerRole } from './listingLabels';
import { askSample, type AskSample } from './askSample';

export type Reference = { key: string; savedAt: number };
export const reference = ({ key, savedAt }: Reference): Reference => ({ key, savedAt });

export type Page = {
  key: string;
  title: string;
  note: string;
  url: string;
  savedAt: number;
  source?: string;
  references?: Reference[];
  receipt?: { sample?: AskSample; text: string; observed: number; observation?: string; project?: boolean; noListing?: boolean; archive?: { id: string; earlier?: string } };
};

// Only the matching study may supply bid charts for a saved citation.
export function matchesArchive(page: Page, { lot, earlier }: ArchiveStory, readAt: string) {
  const receipt = page.receipt;
  return page.source === 'bat' && receipt?.archive?.id === lot.id && receipt.observed === Date.parse(readAt) &&
    receipt.archive.earlier === earlier?.sourceUrl && lot.sourceUrl === page.url &&
    lot.title === page.title && keyFor(lot.vehicleId, lot.sourceUrl) === page.key;
}

export function archivePath(id: string) {
  return '/?tab=archive&lot=' + encodeURIComponent(id);
}

export function noteUrl(text: string) {
  try {
    const url = new URL(text);
    if (url.protocol === 'https:' && !url.username && !url.password) return url.href;
  } catch { /* Incomplete note or invalid link. */ }
  return null;
}

// Suggestions stay on this device. A person looking for help and open to
// selling has not offered a verified vehicle, price or deadline to Nuke.
export function cues(text: string) {
  const help = /\b(?:looking for (?:someone|help|a shop)|need(?:s|ing)? (?:some )?help|help (?:wanted|with)|who can (?:help|finish))\b/i.test(text);
  const excludes = /\b(?:no longer|not|never|won[’']t|don[’']t|wouldn[’']t|isn[’']t|can[’']t|no plans to)\b[^.!?\n]{0,30}\b(?:sell|selling|for sale)\b/i.test(text);
  const conditional = !excludes && /\b(?:would (?:also )?(?:consider|be willing to)|willing to|open to|might|may|could)\s+(?:also )?sell(?:ing)?\b/i.test(text);
  const parked = text.match(/\b(?:off (?:the )?road|parked|in storage) since ((?:19|20)\d{2})\b/i)?.[0];
  return [help && 'Help wanted', conditional && 'Would consider selling', parked].filter(Boolean) as string[];
}

function receiptText(f: Find) {
  if (f.kind === 'auction') return f.title;
  const terms = [f.headline, sellerRole(f.row), listingCautions(f.row), f.row.city, f.row.region].filter(Boolean).join(' · ');
  return f.review ? terms + '\n' + assessmentReceipt(f.review) : terms;
}

export function clip(f: Find, note = ''): Page {
  return { key: f.key, title: nameOf(f), note, url: f.url, source: f.source, savedAt: Date.now(),
    receipt: { text: receiptText(f), observed: f.observed, ...(f.kind === 'ask' && f.review && {
      project: true, observation: f.row.observation_id ?? undefined, noListing: true,
    }) } };
}

// Never derive a citation from a saved page. It can contain private text.
export function citation(f: Find, account: Excerpt | null) {
  const profile = getVehicleProfileUrl(f.id);
  const project = f.kind === 'ask' && f.review ? f : null;
  const excerpt = f.kind === 'ask' && f.row.observation_id && f.row.observation_id !== account?.observation ? null : account;
  const { listing, record } = sourcePaths(f.key, excerpt?.observation ?? project?.row.observation_id ?? undefined);
  const quote = shortAdQuote(f, excerpt) ?? excerpt?.detail;
  return [
    f.kind === 'auction' ? f.title : nameOf(f) + ' · ' + receiptText(f),
    sourceName(f.source) + ' · Observed ' + new Date(f.observed).toISOString(),
    quote && '“' + quote + '”',
    excerpt?.caution && !quote?.includes(excerpt.caution) && '“' + excerpt.caution + '”',
    excerpt?.ownershipQuestion && 'Nuke asks · ' + excerpt.ownershipQuestion,
    excerpt && 'Recorded ' + excerpt.recorded + ' · Capture time ' + (excerpt.captured ?? 'unknown'),
    !excerpt && project?.review && 'Ad recorded ' + project.review.recorded_at + ' · Capture time unknown',
    (excerpt || project) && 'Original event time and completeness unknown.',
    f.url, listing && excerpt ? CANONICAL_APP_ORIGIN + listing : profile, record && CANONICAL_APP_ORIGIN + record,
  ].filter(Boolean).join('\n');
}

export function readingList(pages: Page[]) {
  return pages.map(p => {
    const { profile, record, listing } = sourcePaths(p.key, p.receipt?.observation);
    const archive = p.receipt?.archive;
    return [
      p.title, 'Saved ' + new Date(p.savedAt).toISOString(),
      p.note && '\n' + p.note + '\n',
      p.references?.map(({ key, savedAt }, i) => {
        const source = pages.find(other => other.key === key && other.savedAt === savedAt && !other.references);
        return (i + 1) + '. ' + (source?.title || 'Source changed or removed');
      }).join('\n'),
      p.source && sourceName(p.source),
      p.receipt && p.receipt.text + ' · Observed ' + new Date(p.receipt.observed).toISOString(),
      archive?.earlier, p.url, profile && CANONICAL_APP_ORIGIN + (p.receipt?.noListing ? profile : listing ?? profile),
      archive && CANONICAL_APP_ORIGIN + archivePath(archive.id),
      record && CANONICAL_APP_ORIGIN + record,
    ].filter(Boolean).join('\n');
  }).join('\n\n—\n\n');
}

function valid(page: Page) {
  if (!page || typeof page.key !== 'string' || typeof page.title !== 'string' || !page.title.trim() ||
      typeof page.url !== 'string' || typeof page.note !== 'string' ||
      !Number.isFinite(page.savedAt) || !Number.isFinite(new Date(page.savedAt).getTime())) return false;
  if (page.receipt && (typeof page.receipt.text !== 'string' || !Number.isFinite(page.receipt.observed) ||
      !Number.isFinite(new Date(page.receipt.observed).getTime()))) return false;
  const archive = page.receipt?.archive;
  if (archive != null && (page.source !== 'bat' || !/^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/i.test(archive.id) ||
      (archive.earlier !== undefined && !sourceLink('bat', archive.earlier)))) return false;
  if (page.references !== undefined) {
    const refs = page.references;
    return page.key.startsWith('note.') && !page.source && !page.url && !page.receipt &&
      Array.isArray(refs) && refs.length > 0 && refs.every(r => r && typeof r.key === 'string' &&
        r.key !== page.key && Number.isFinite(r.savedAt)) && new Set(refs.map(r => r.key)).size === refs.length;
  }
  if (page.key.startsWith('note.')) return !page.source && (!page.url || !!noteUrl(page.url));
  const [kind, id, event] = page.key.split('.');
  return !!profileFromKey(page.key) && !!page.source && (page.source === 'bat') === (kind === 'lot') &&
    !!sourceLink(page.source, page.url) && page.key === keyFor(id, page.url, kind === 'ask' ? event : undefined);
}

export function pagesFrom(text: string | null): Page[] {
  const saved = JSON.parse(text || '[]');
  if (!Array.isArray(saved)) throw Error('Unreadable notebook');
  return saved.filter(valid);
}

// Only an explicit save goes into persistent storage. Never store a bid,
// availability, the listing body, or an expiring thumbnail as a current fact.
export function useNotebook(viewer: string) {
  const client = useQueryClient();
  const record = useRecordStep();
  const { progress } = useFindsHistory();
  const key = 'nuke:discovery-notes:1:' + viewer;
  const [pages, setPages] = useState<Page[]>(() => {
    try { return pagesFrom(localStorage.getItem(key)); } catch { return []; }
  });
  const [error, setError] = useState('');
  useEffect(() => {
    const update = (e: StorageEvent) => {
      if (e.key === key || !e.key) {
        try { setPages(pagesFrom(e.newValue)); }
        catch { setError('This notebook could not be read.'); }
      }
    };
    window.addEventListener('storage', update);
    return () => window.removeEventListener('storage', update);
  }, [key]);

  // Removing or superseding a saved page, including in another tab,
  // must not leave an invisible reminder suppressing future discoveries.
  useEffect(() => {
    const step = progress?.step;
    if (step?.kind === 'saved' && !pages.some(p => p.key === step.page.key && p.savedAt === step.page.savedAt)) {
      record(null);
    }
  }, [pages, progress, record]);

  const persist = (current: Page[]) => {
    localStorage.setItem(key, JSON.stringify(current));
    setPages(current);
    setError('');
  };
  const write = (target: string, page?: Page, base?: Reference) => {
    try {
      const stored = pagesFrom(localStorage.getItem(key));
      // Another tab's storage event may still be queued when Save is pressed.
      // Recheck both the draft's version and each source before replacing it.
      if (page?.references) {
        const latest = new Map(stored.map(p => [p.key, p]));
        if (latest.get(target)?.savedAt !== base?.savedAt || page.references.some(r => {
          const source = latest.get(r.key);
          return !source || source.references || source.savedAt !== r.savedAt;
        })) {
          setPages(stored);
          setError('The notebook changed. Review the current sources and save again.');
          return false;
        }
      }
      const current = stored.filter(p => p.key !== target);
      if (page) {
        if (!valid(page)) throw Error('Invalid entry');
        current.unshift(page);
      }
      persist(current);
      const task = progress?.step;
      // Bookmarking either side still leaves the comparison open.
      const inPair = task?.kind === 'compare' && task.cars.some(c => c.key === target);
      if (page && (!inPair || page.note)) record({ kind: 'saved', page: reference(page) });
      return true;
    } catch {
      setError('Couldn’t save changes in this browser. Check storage and try again.');
      return false;
    }
  };
  const pageFor = (item: Find, note: string, previous?: Page) => {
    const page = previous ? { ...previous, note, savedAt: Date.now() } : clip(item, note);
    // Editing a thought must not replace the original price or clock.
    // Keep a pointer only when the exact listing was already read.
    if (page.receipt && (!page.receipt.observation || page.receipt.noListing) && page.url === item.url) {
      const specs = client.getQueryData(['market-row-specs', item.id]);
      const match = descriptionFor(item, specs, page.savedAt);
      if (match && (!page.receipt.observation || page.receipt.observation === match.observation)) {
        const text = !previous && match.caution ? page.receipt.text + ' · “' + match.caution + '”'
          : !previous && match.ownershipQuestion && match.purchasePrefix
            ? page.receipt.text + '\nFrom the description · “' + match.purchasePrefix + '”\nNuke asks · ' + match.ownershipQuestion
            : page.receipt.text;
        // A later edit cannot attach today's prices to a historical claim.
        const sample = !previous && askSample(item, page.savedAt);
        page.receipt = { ...page.receipt, text, observation: match.observation, noListing: undefined,
          ...(sample && { sample }) };
      }
    }
    return page;
  };
  const keep = (item: Find, note = '') =>
    write(item.key, pageFor(item, note, pages.find(p => p.key === item.key)));
  const collect = (items: Project[]) => {
    try {
      // Preserve older receipts, annotations and any drafts citing them.
      // Add only missing entries, in one write, in comparison order.
      const stored = pagesFrom(localStorage.getItem(key));
      const additions: Page[] = [];
      const references: Reference[] = [];
      for (const item of items) {
        const old = stored.find(p => p.key === item.key);
        if (old?.savedAt !== pages.find(p => p.key === item.key)?.savedAt) {
          setPages(stored);
          setError('The notebook changed. Review the saved sources and try again.');
          return null;
        }
        const page = old ?? pageFor(item, '');
        if (!valid(page) || page.references || references.some(r => r.key === page.key)) throw Error('Invalid source');
        if (!old) additions.push(page);
        references.push(reference(page));
      }
      if (additions.length) persist([...additions, ...stored]);
      else {
        setPages(stored);
        setError('');
      }
      return references;
    } catch {
      setError('Couldn’t open both sources in this browser. Check storage and try again.');
      return null;
    }
  };
  return { pages, error, keep, collect, save: (page: Page, base?: Reference) => write(page.key, page, base), remove: (page: Page) => write(page.key) };
}

export type Notebook = ReturnType<typeof useNotebook>;
