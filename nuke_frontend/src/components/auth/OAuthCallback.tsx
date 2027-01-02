import { useEffect, useRef } from 'react';
import { useNavigate } from 'react-router-dom';
import { supabase } from '../../lib/supabase';

const OAuthCallback = () => {
  const navigate = useNavigate();
  const completed = useRef(false);

  useEffect(() => {
    let disposed = false;
    const getReturnUrl = (): string => {
      try {
        // An emailed link opens without this tab's storage and carries its own way back.
        const url = new URLSearchParams(window.location.search).get('returnUrl') ?? sessionStorage.getItem('login_return_url');
        if (url) {
          sessionStorage.removeItem('login_return_url');
          return url.startsWith('/') && !url.startsWith('//') && !/[\\\p{Cc}]/u.test(url) ? url : '/';
        }
      } catch {
        // ignore
      }
      return '/';
    };

    const finish = (signedIn: boolean) => {
      if (disposed || completed.current) return;
      completed.current = true;
      const returnUrl = getReturnUrl();
      let retry = new URL('/login', window.location.origin);
      try {
        const saved = sessionStorage.getItem('login_retry_url');
        sessionStorage.removeItem('login_retry_url');
        const candidate = new URL(saved || '/login', window.location.origin);
        if (candidate.origin === window.location.origin && ['/login', '/signup'].includes(candidate.pathname)) {
          retry = candidate;
        }
      } catch {
        // The default sign-in page remains available without browser storage.
      }
      retry.searchParams.set('error', 'oauth_failed');
      retry.searchParams.set('returnUrl', returnUrl);
      retry.searchParams.delete('redirect');
      navigate(signedIn ? returnUrl : retry.pathname + retry.search, { replace: true });
    };

    const query = new URLSearchParams(window.location.search);
    const fragment = new URLSearchParams(window.location.hash.slice(1));
    if (query.has('error') || fragment.has('error')) {
      finish(false);
      return () => { disposed = true; };
    }

    const handleOAuthCallback = async () => {
      try {
        // getSession waits for Supabase's callback/session initialization.
        const { data, error } = await supabase.auth.getSession();
        finish(!error && !!data.session);
      } catch {
        finish(false);
      }
    };

    const { data: { subscription } } = supabase.auth.onAuthStateChange((event, session) => {
      if (event === 'SIGNED_IN' && session) {
        finish(true);
      } else if (event === 'SIGNED_OUT') {
        finish(false);
      }
    });

    void handleOAuthCallback();

    return () => {
      disposed = true;
      subscription.unsubscribe();
    };
  }, [navigate]);

  return (
    <div className="layout">
      <div className="container">
        <div className="main" style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', minHeight: '100vh' }}>
          <div style={{ textAlign: 'center' }}>
            <h2 className="heading-2" style={{ marginBottom: '16px' }}>Completing sign in...</h2>
            <p className="text text-muted">Please wait while we complete your authentication.</p>
          </div>
        </div>
      </div>
    </div>
  );
};

export default OAuthCallback;
