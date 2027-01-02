// One definition of the tools a person can use.
// The header, the phone bar, and the front door each pick a shape.
// A tool that is not in this list is not a tool yet.

export type Arrival = 'proof' | 'find' | 'see' | 'keep' | 'put' | 'read' | 'integrate';
export type ToolShape = 'header' | 'mobile' | 'door';

export interface Tool {
  id: string;
  label: string;
  /** What this tool gives the person who opened it. */
  gives: string;
  to?: string;
  action?: 'focus-command';
  arrival: Arrival;
  shapes: ToolShape[];
  /** Header shape, and only while a session exists. */
  session?: boolean;
  /** Active when the home URL's tab equals this. */
  tab?: string;
  /** Active only when the path equals `to`. Prefix is the default. */
  exact?: boolean;
  doorOrder: number;
}

export const ARRIVALS: { id: Arrival; label: string }[] = [
  { id: 'find', label: 'Find a specific thing' },
  { id: 'see', label: 'See the shape' },
  { id: 'keep', label: 'Open a record' },
  { id: 'put', label: 'Put something in' },
  { id: 'read', label: 'Read the work' },
  { id: 'proof', label: 'The rest of the vault' },
  { id: 'integrate', label: 'From a computer' },
];

export const TOOLS: Tool[] = [
  { id: 'home', label: 'Home', gives: 'The door', to: '/', arrival: 'proof', shapes: ['mobile'], exact: true, doorOrder: 0 },
  { id: 'market', label: 'Market', gives: 'Prices, sources, and the live board', to: '/?tab=market', arrival: 'see', shapes: ['header', 'door'], tab: 'market', doorOrder: 1 },
  { id: 'sources', label: 'Sources', gives: 'Every live source and what it has open', to: '/sources', arrival: 'read', shapes: ['header', 'door'], doorOrder: 12 },
  { id: 'feed', label: 'Feed', gives: 'Every record, with filters', to: '/?tab=feed', arrival: 'proof', shapes: ['header', 'door'], tab: 'feed', doorOrder: 1 },
  { id: 'search', label: 'Search', gives: 'A name, a VIN, or a URL', to: '/search', arrival: 'find', shapes: ['header', 'door'], doorOrder: 1 },
  { id: 'garage', label: 'Garage', gives: 'The records on this account', to: '/?tab=garage', arrival: 'keep', shapes: ['header', 'door'], tab: 'garage', doorOrder: 1 },
  { id: 'journal', label: 'Journal', gives: 'The work, one day at a time', to: '/journal', arrival: 'read', shapes: ['header', 'door'], doorOrder: 1 },
  { id: 'stacks', label: 'Stacks', gives: 'What the system is built out of', to: '/stacks', arrival: 'see', shapes: ['header', 'mobile', 'door'], doorOrder: 4 },
  { id: 'work', label: 'Work', gives: 'The jobs on this account', to: '/work', arrival: 'keep', shapes: ['header', 'door'], session: true, doorOrder: 3 },
  { id: 'messages', label: 'Messages', gives: 'The threads on this account', to: '/messages', arrival: 'keep', shapes: ['header', 'door'], session: true, doorOrder: 4 },
  { id: 'capture', label: 'Capture', gives: 'A photo from the camera or a file', to: '/capture', arrival: 'put', shapes: ['mobile', 'door'], exact: true, doorOrder: 1 },
  { id: 'photos', label: 'Photos', gives: 'Photos filed to a record, and the ones still held', to: '/capture/ledger', arrival: 'put', shapes: ['mobile', 'door'], doorOrder: 2 },
  { id: 'profile', label: 'Profile', gives: 'This account', to: '/profile', arrival: 'keep', shapes: ['mobile', 'door'], doorOrder: 2 },
  { id: 'map', label: 'Map', gives: 'Where the records sit', to: '/map', arrival: 'see', shapes: ['door'], doorOrder: 2 },
  { id: 'treemap', label: 'Treemap', gives: 'Makes by count. Area equals the count.', to: '/explore', arrival: 'see', shapes: ['door'], doorOrder: 3 },
  { id: 'notebook', label: 'Notebook', gives: 'What you saved from the feed', to: '/?tab=notebook', arrival: 'read', shapes: ['door'], tab: 'notebook', doorOrder: 2 },
  { id: 'archive', label: 'Archive', gives: 'Auctions that have closed', to: '/?tab=archive', arrival: 'read', shapes: ['door'], tab: 'archive', doorOrder: 3 },
  { id: 'projects', label: 'Projects', gives: 'Parts cars and open questions', to: '/?tab=projects', arrival: 'proof', shapes: ['door'], tab: 'projects', doorOrder: 2 },
  { id: 'intake', label: 'Intake', gives: 'A note, a photo, or a listing URL', to: '/intake', arrival: 'put', shapes: ['door'], doorOrder: 3 },
  { id: 'command', label: 'Command', gives: 'The line in the header. Paste a URL, a VIN, a question, or an image.', action: 'focus-command', arrival: 'integrate', shapes: ['door'], doorOrder: 1 },
  { id: 'advisor', label: 'Advisor', gives: 'A read-only agent over public sales', to: '/mcp-advisor', arrival: 'integrate', shapes: ['door'], doorOrder: 2 },
  { id: 'api', label: 'API', gives: 'The vault, for a program', to: '/api', arrival: 'integrate', shapes: ['door'], doorOrder: 3 },
  { id: 'developers', label: 'Developers', gives: 'REST, MCP, and the extraction calls', to: '/developers', arrival: 'integrate', shapes: ['door'], doorOrder: 4 },
  { id: 'methodology', label: 'Methodology', gives: 'How a figure is produced', to: '/methodology', arrival: 'read', shapes: ['door'], doorOrder: 10 },
  { id: 'grades', label: 'Grades', gives: 'What a grade means', to: '/grades', arrival: 'read', shapes: ['door'], doorOrder: 11 },
  { id: 'compare', label: 'Compare', gives: 'Two records, side by side', to: '/compare', arrival: 'read', shapes: ['door'], doorOrder: 13 },
  { id: 'use', label: 'Use cases', gives: 'What the vault is for', to: '/use', arrival: 'read', shapes: ['door'], doorOrder: 14 },
];

export function toolsFor(shape: ToolShape): Tool[] {
  return TOOLS.filter((tool) => tool.shapes.includes(shape));
}

export function toolById(id: string): Tool {
  const tool = TOOLS.find((item) => item.id === id);
  if (!tool) throw new Error('missing tool ' + id);
  return tool;
}

export function toolActive(tool: Tool, path: string, search: string): boolean {
  const params = new URLSearchParams(search);
  if (tool.id === 'home') {
    return path === '/' && !params.get('tab') && !params.get('find') && params.get('force_treemap') !== '1';
  }
  if (tool.id === 'market') {
    const tab = params.get('tab');
    return path === '/' && (!tab || tab === 'market');
  }
  if (tool.tab) return path === '/' && params.get('tab') === tool.tab;
  if (!tool.to) return false;
  if (tool.exact) return path === tool.to;
  return path === tool.to || path.startsWith(tool.to + '/');
}

export function destinationActive(to: string, path: string, search: string): boolean {
  const matches = TOOLS.filter((tool) => tool.to === to);
  const tool = matches.find((item) => item.shapes.includes('header')) ?? matches[0];
  if (!tool) return false;
  return toolActive(tool, path, search);
}
