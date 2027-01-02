import { toolById } from '../../tools/registry';

const link = (id: string) => {
  const tool = toolById(id);
  return { label: tool.label, to: tool.to || '/' };
};

const market = link('market');
const sources = link('sources');
const feed = link('feed');
const garage = link('garage');
export const MORE_LINKS = [link('journal'), link('stacks')];
export const NAV_LINKS = [market, sources, feed, link('search'), garage, ...MORE_LINKS];
export const DISCOVERY_LINKS = [{ label: 'Discover', to: '/' }, market, { label: 'Map', to: '/map' }, feed, garage];
// Signed-in only: the work console (signature queue and the viewer's jobs).
export const SIGNED_IN_NAV_LINKS = [link('work'), link('messages')];
