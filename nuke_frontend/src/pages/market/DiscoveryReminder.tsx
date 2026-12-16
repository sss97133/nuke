import { ArrowRight, BookOpen, ChartNoAxesColumn, Columns2, FilePenLine, Search, X } from 'lucide-react';
import edition from 'virtual:discovery-archive';
import { PrefetchLink } from '../../components/PrefetchLink';
import { comparisonQuestion, projectNeed, projectPath, type Step } from './discoveryGuide';
import { archivePath, type Page } from './findNotebook';
import { nameOf, profileFromKey, type Find } from './homeFinds';
import { useFindsHistory, useRecordStep } from './useFinds';

function browse(filters: string) {
  const values = new URLSearchParams(filters);
  const need = projectNeed(values);
  const scope = [
    { donor: 'Donors', project: 'Projects', open: 'Unclear' }[values.get('view') ?? ''],
    { only: 'Seller says parts only', parts: 'Mentions parts', project: 'Seller says project or special' }[values.get('seller') ?? ''],
    need?.label,
    values.has('order') && 'Lowest ask',
  ].filter(Boolean).join(' · ');
  const action = values.get('view') === 'donor' ? 'What could you salvage?' :
    values.get('view') === 'project' ? 'Which repairs are worth taking on?' :
    values.get('view') === 'open' ? 'What’s missing from the ads?' :
    values.get('seller') === 'only' ? 'Which ones could be projects?' : 'Return to the listings';
  return { Icon: Search, label: scope || 'Parts cars & projects', action: need?.group ?? action, to: projectPath(filters) };
}

function suggestion(step: Step, all: Find[], pages: Page[]) {
  switch (step.kind) {
    case 'browse': return browse(step.filters);
    case 'compare': {
      if (!step.cars.every(c => c.key.startsWith('ask.') && profileFromKey(c.key))) return;
      const label = step.cars.map(c => c.make + ' ' + c.model.split(' · ')[0]).join(' & ');
      return { Icon: Columns2, label: 'Compare · ' + label,
        action: comparisonQuestion(step.filters),
        to: projectPath(step.filters) + '&pair=' + step.cars.map(c => c.key).join('~') };
    }
    case 'read': case 'source': {
      const { key } = step.car;
      if (!profileFromKey(key)) return;
      const item = all.find(f => f.key === key);
      const note = step.kind === 'source';
      const dates = item?.kind === 'auction' && (item.years || item.themes.includes('family'));
      const need = key.startsWith('ask.') && step.filters ? projectNeed(new URLSearchParams(step.filters)) : undefined;
      const question = need?.single ?? (dates ? 'What could confirm the dates?' :
        item?.themes.includes('project') ? 'What work is left?' : 'What would you check next?');
      const action = note ? question : dates ? 'Check the ownership dates' : 'Check the listing source';
      const prefix = step.filters === undefined || step.fromDiscover ? '/?' : projectPath(step.filters) + '&';
      return { Icon: note ? FilePenLine : BookOpen, label: (note ? 'Research note' : 'Reading') + ' · ' + nameOf(step.car),
        action, to: prefix + 'find=' + key, focus: note ? 'note' : 'source' };
    }
    case 'replay': {
      const story = edition.stories.find(s => s.lot.id === step.story);
      const lot = story && [story.lot, story.earlier].find(x => x?.id === step.lot);
      if (!lot || step.bid >= lot.bids.length) return;
      return { Icon: ChartNoAxesColumn, label: lot.title, action: 'Resume at bid ' + (step.bid + 1),
        to: archivePath(step.story), focus: 'replay' };
    }
    case 'saved': {
      const page = pages.find(p => p.key === step.page.key && p.savedAt === step.page.savedAt);
      if (!page) return;
      // A homepage reminder never quotes private writing or a pasted URL.
      const label = page.source && profileFromKey(page.key) ? page.title : 'Notebook';
      return { Icon: FilePenLine, label, action: page.references ? 'Reopen your field note' :
        page.note ? 'Build a field note from this' : 'What caught your eye?',
        to: '/?tab=notebook', focus: 'saved' };
    }
  }
}

export function DiscoveryReminder({ all, pages, remember, notebook = false, featured, stories }: {
  all: Find[]; pages: Page[]; remember?: () => void; notebook?: boolean; featured?: Find; stories?: Find[];
}) {
  const { progress } = useFindsHistory();
  const record = useRecordStep();
  if (!progress || (notebook && progress.step.kind === 'saved')) return null;
  const { step } = progress;
  const next = suggestion(step, all, pages);
  if (!next) return null;
  const { Icon, label, action, to } = next;
  const focus = 'focus' in next ? next.focus : undefined;
  const subject = 'car' in step ? step.car.key : step.kind === 'saved' ? step.page.key : undefined;
  const same = !!featured && 'car' in step && subject === featured.key;
  const nearby = stories?.some(car => car.key === subject);
  // One action for the featured car. A visitor following another idea
  // can still open this car. Keep the pager steady as stories change.
  const layout = same ? ' df-current-reminder' : nearby ? ' df-near-reminder' : '';
  return <aside className={'df-reminder' + layout} aria-label="Pick up where you left off">
    <PrefetchLink to={to} state={{ follow: focus, at: progress.at }} onClick={remember}>
      <Icon aria-hidden size={21} />
      <span><small>{same ? (step.kind === 'read' ? 'Listing source' : 'Research note') : label}</small>
        <strong>{action}</strong></span>
      <ArrowRight aria-hidden size={18} />
    </PrefetchLink>
    <button type="button" aria-label="Dismiss reminder" onClick={event => {
      const area = event.currentTarget.closest('.df-feature, .df-notebook, .df-stream');
      record(null);
      if (event.detail === 0) requestAnimationFrame(() => {
        area?.querySelector<HTMLElement>('.df-primary, .df-discovery-status a')?.focus({ preventScroll: true });
      });
    }}><X size={17} /></button>
  </aside>;
}
