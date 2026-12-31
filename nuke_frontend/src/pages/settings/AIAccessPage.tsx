/**
 * AI Access Settings — what the chat in Nuke runs on.
 *
 * Route: /settings/ai
 *
 * The in-app agent (`agent-chat`) runs on the person's own Anthropic API key, then on
 * the platform key metered against their prepaid balance. This page is the only place
 * either can be added, so it is the page the agent points at when it has nothing to run
 * on. A Claude, ChatGPT or other plan is connected under Agents on the profile instead.
 *
 * AIProviderSettings renders the balance card itself (AiCreditSettings): mount the
 * parent only.
 *
 * NOT to be confused with /settings/connected-agents, which issues OUTBOUND keys
 * for external agents writing into Nuke. Opposite direction.
 */

import React from 'react';
import PrefetchLink from '../../components/PrefetchLink';
import AIProviderSettings from '../../components/settings/AIProviderSettings';

const AIAccessPage: React.FC = () => (
  <div style={{ maxWidth: '760px', margin: '0 auto', padding: '24px 12px' }}>
    <h1 style={{
      fontSize: '11px', fontWeight: 700, letterSpacing: '0.1em', textTransform: 'uppercase',
      marginBottom: '4px',
    }}>
      AI Access
    </h1>
    <p style={{ fontSize: '9px', color: 'var(--text-secondary)', lineHeight: 1.6, marginBottom: '16px' }}>
      The chat in Nuke runs on your own Anthropic API key, or on Nuke&rsquo;s key billed against your
      prepaid balance. To use a Claude, ChatGPT or Cursor plan, connect it under{' '}
      <PrefetchLink to="/profile">Agents on your profile</PrefetchLink>.
    </p>

    <AIProviderSettings />
  </div>
);

export default AIAccessPage;
