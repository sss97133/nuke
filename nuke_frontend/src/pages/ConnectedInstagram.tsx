/**
 * /connected/instagram — where instagram-connect's callback brings the browser back.
 * The web copy of the iOS InstagramConnectedSheet: glyph, what happened, one line, the first
 * sync's landed count when the callback passed it, and one OK back to Settings.
 * Reads only the query the callback wrote: ?instagram=connected|denied|error&handle=&posts=.
 * Signed-out visitors are sent to sign-in by ProtectedRoute.
 */

import { useNavigate, useSearchParams } from 'react-router-dom';
import { usePageTitle } from '../hooks/usePageTitle';
import { InstagramGlyph } from '../components/settings/InstagramConnect';

const ConnectedInstagram = () => {
  usePageTitle('Instagram');
  const [params] = useSearchParams();
  const navigate = useNavigate();
  const outcome = params.get('instagram');
  const handle = (params.get('handle') ?? '').trim();
  const postsRaw = params.get('posts') ?? '';
  const posts = /^\d+$/.test(postsRaw) ? Number(postsRaw) : null;

  const connected = outcome === 'connected';
  const title = connected
    ? (handle ? `@${handle} connected` : 'Instagram connected')
    : outcome === 'denied' ? 'Instagram not connected' : 'Instagram didn’t connect';
  const line = connected
    ? 'Your posts come into Nuke on their own.'
    : outcome === 'denied' ? 'Nothing was shared with Nuke.' : 'Nothing changed. Try again from Settings.';

  return (
    <div style={{ minHeight: '60vh', display: 'flex', alignItems: 'center', justifyContent: 'center', padding: '32px 16px', fontFamily: 'var(--font-family)' }}>
      <div
        className="card"
        role="status"
        style={{
          width: '100%', maxWidth: 360, padding: '28px 24px 20px', textAlign: 'center',
          background: 'var(--surface)', border: '1px solid var(--border)', borderRadius: 'var(--radius-lg)',
        }}
      >
        <div style={{ color: 'var(--text)', display: 'flex', justifyContent: 'center', marginBottom: 14 }}>
          <InstagramGlyph size={44} />
        </div>
        <h1 style={{ fontSize: 'var(--text-title3, 20px)', fontWeight: 700, margin: '0 0 8px', overflowWrap: 'anywhere' }}>{title}</h1>
        <p style={{ fontSize: 'var(--text-body, 15px)', color: 'var(--text-secondary)', margin: 0, lineHeight: 1.45 }}>{line}</p>
        {connected && posts !== null && (
          <p style={{ fontSize: 'var(--text-callout, 14px)', color: 'var(--text-secondary)', margin: '8px 0 0', fontVariantNumeric: 'tabular-nums' }}>
            {posts === 1 ? '1 post landed' : `${posts.toLocaleString()} posts landed`}
          </p>
        )}
        <button
          type="button"
          onClick={() => navigate('/settings', { replace: true })}
          style={{
            marginTop: 22, width: '100%', minHeight: 'var(--control-height, 44px)', border: 0,
            borderRadius: 'var(--radius)', background: 'var(--action)', color: 'var(--on-action)',
            font: 'inherit', fontSize: 'var(--text-body, 15px)', fontWeight: 600, cursor: 'pointer',
          }}
        >
          OK
        </button>
      </div>
    </div>
  );
};

export default ConnectedInstagram;
