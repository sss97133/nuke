import { historyWindowMs, profileFromKey, uuid } from './finds';
import type { Reference } from './findNotebook';
import type { Find, Project } from './homeFinds';

// One current line of inquiry in the existing tab history. These are
// actions the visitor chose. No impressions, dwell, raw navigation, text
// from the editor or guesses about the person. Resolve the facts on return.
type Subject = Pick<Find, 'key' | 'year' | 'make' | 'model'>;
export type Step =
  | { kind: 'read' | 'source'; car: Subject; filters?: string }
  | { kind: 'compare'; cars: [Subject, Subject]; filters: string }
  | { kind: 'browse'; filters: string }
  | { kind: 'saved'; page: Reference }
  | { kind: 'replay'; story: string; lot: string; bid: number };
export type Progress = { at: number; step: Step };

const choices = {
  view: ['donor', 'project', 'open'],
  seller: ['only', 'parts', 'project'],
  need: ['body', 'running', 'whole', 'clean_title'],
  order: ['price'],
};

export function projectFilters(params: URLSearchParams) {
  const values = new URLSearchParams();
  for (const [k, options] of Object.entries(choices)) {
    const value = params.get(k);
    if (value && options.includes(value)) values.set(k, value);
  }
  return values.toString();
}

function subject({ key, year, make, model }: Find): Subject {
  return { key, year, make, model };
}

export function reading(item: Find, source: boolean, params?: URLSearchParams): Step {
  return { kind: source ? 'source' : 'read', car: subject(item),
    filters: params ? projectFilters(params) : undefined };
}

export function pairStep(pair: Project[], params: URLSearchParams): Step {
  return { kind: 'compare', cars: [subject(pair[0]), subject(pair[1])], filters: projectFilters(params) };
}

export function comparisonQuestion(filters: string) {
  const values = new URLSearchParams(filters);
  if (values.get('view') === 'donor') return 'What would you keep from each?';
  if (values.get('view') === 'project') return 'Which would you rebuild first?';
  if (values.get('seller') === 'only') return 'What could still be rebuilt?';
  return 'What sets these two apart?';
}

export function projectPath(filters: string) {
  return '/?tab=projects' + (filters ? '&' + filters : '');
}

// A detail inspected inside a comparison is part of that comparison.
// Skimming a third car can leave the question in place, too.
export function withinPair(params: URLSearchParams, key: string) {
  const pair = params.get('pair')?.split('~');
  return pair?.length === 2 && pair.includes(key);
}

// Looking at a third car shouldn't erase a comparison or writing project.
// Deliberate new work (choosing another source, pair, filter or note) can.
export function advance(previous: Progress | undefined, step: Step | undefined, at: number) {
  const active = activeProgress(previous, at);
  if (!step) return active;
  if (step.kind === 'read' && active && active.step.kind !== 'read') {
    // Opening a result inside the chosen search keeps its filters.
    if (active.step.kind !== 'browse' || step.filters !== active.step.filters) return active;
  }
  return activeProgress({ step, at }, at);
}

function validCar(car: Subject) {
  if (typeof car?.key !== 'string' || car.key.length > 292) return false;
  return !!profileFromKey(car.key) && Number.isInteger(car.year) && typeof car.make === 'string' && car.make.length <= 64 &&
    typeof car.model === 'string' && car.model.length <= 100;
}

const validFilters = (value: string) => typeof value === 'string' && value.length < 85 &&
  projectFilters(new URLSearchParams(value)) === value;

// Check shape on reload, and time on each read. A restored tab can be
// several days old. Each destination checks its own keys and eligibility.
export function activeProgress(progress: Progress | undefined, now: number) {
  if (!progress?.step || !Number.isFinite(progress.at) ||
    progress.at > now || now - progress.at >= historyWindowMs) return;
  const step = progress.step;
  switch (step.kind) {
    case 'read': case 'source':
      if (validCar(step.car) && (step.filters === undefined || validFilters(step.filters))) return progress;
      break;
    case 'browse':
      if (validFilters(step.filters)) return progress;
      break;
    case 'compare':
      if (Array.isArray(step.cars) && step.cars.length === 2 && step.cars.every(validCar) &&
          validFilters(step.filters) && step.cars.every(c => c.key.startsWith('ask.')) &&
          profileFromKey(step.cars[0].key) !== profileFromKey(step.cars[1].key)) return progress;
      break;
    case 'saved':
      if (typeof step.page?.key === 'string' && Number.isFinite(step.page.savedAt) &&
          (profileFromKey(step.page.key) || (step.page.key.startsWith('note.') && uuid.test(step.page.key.slice(5))))) return progress;
      break;
    case 'replay':
      if (typeof step.story === 'string' && typeof step.lot === 'string' && uuid.test(step.story) &&
          uuid.test(step.lot) && Number.isSafeInteger(step.bid) && step.bid >= 0) return progress;
  }
}
