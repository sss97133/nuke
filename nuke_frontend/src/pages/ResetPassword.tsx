import React, { useState, useEffect } from 'react';
import { Link, useLocation } from 'react-router-dom';
import type { Session } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';

const supportMail = <a className="underline" href="mailto:support@nuke.ag">support@nuke.ag</a>;

const ResetPassword: React.FC = () => {
  const [password, setPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<React.ReactNode>(null);
  const [step, setStep] = useState<'checking' | 'form' | 'expired' | 'saved'>('checking');
  // Both iPhone apps ask for their reset email with ?from=app.
  const fromApp = new URLSearchParams(useLocation().search).get('from') === 'app';

  useEffect(() => {
    const settle = (session: Session | null) => {
      // The sign-in library takes a link's keys out of the address once it has used them. If they are still there,
      // the link failed, and any session is from before it and may belong to someone else.
      const failed = /[?&#](access_token|code|error)=/.test(window.location.search + window.location.hash);
      setStep(session && !failed ? 'form' : 'expired');
    };
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event, session) => {
      if (event === 'PASSWORD_RECOVERY') settle(session);
    });
    // The link is usually read before this page is up. getSession waits for that and gives the session it opened.
    supabase.auth.getSession().then(({ data }) => settle(data.session), () => settle(null));
    return () => subscription.unsubscribe();
  }, []);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (!password || !confirmPassword) {
      setError('Please fill in all fields');
      return;
    }

    if (password.length < 6) {
      setError('Password must be at least 6 characters long');
      return;
    }

    if (password !== confirmPassword) {
      setError('Passwords do not match');
      return;
    }

    try {
      setError(null);
      setLoading(true);

      const { error } = await supabase.auth.updateUser({
        password: password
      });

      if (error) throw error;

      setStep('saved');
    } catch (err: any) {
      if (err?.name === 'AuthSessionMissingError') setStep('expired');
      else if (err?.code === 'same_password') setError('That is already your password. Sign in with it, or choose a different one.');
      else if (err?.code === 'weak_password') setError('That password is too easy to guess. Choose a longer one.');
      else setError(<>Your new password wasn't saved. Check your connection and try again, or write to {supportMail}.</>);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="container" style={{ maxWidth: '400px', margin: '0 auto', paddingTop: '40px' }}>
        <div className="card" aria-live="polite">
          <div className="card-header">
            {step === 'expired' ? 'This link no longer works' : step === 'saved' ? 'Your new password is saved' : 'Set New Password'}
          </div>
          <div className="card-body">
            {step === 'checking' && <p>Checking your link.</p>}

            {step === 'expired' && (
              <div className="space-y-4">
                <p>A reset link opens once and lasts 24 hours.</p>
                <p>
                  {fromApp
                    ? 'To get a new one, go back to the app and choose “Forgot password?” again.'
                    : <>To get a new one, choose “Forgot password?” on the <Link className="underline" to="/login">sign-in page</Link>.</>}
                </p>
                <p>If no email comes, write to {supportMail}.</p>
              </div>
            )}

            {step === 'saved' && (
              <p>
                {fromApp
                  ? 'Go back to the app and sign in with it.'
                  : <>You're signed in here. The same password works in the iPhone apps. <Link className="underline" to="/">Go to the home page</Link></>}
              </p>
            )}

            {error && (
              <div className="alert alert-error" style={{ marginBottom: '16px' }}>
                {error}
              </div>
            )}

            {step === 'form' && (
              <form onSubmit={handleSubmit}>
                <div className="form-group" style={{ marginBottom: '16px' }}>
                  <label htmlFor="new-password" className="form-label">
                    New Password
                  </label>
                  <input
                    id="new-password"
                    type="password"
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                    className="form-input"
                    placeholder="Enter new password"
                    required
                    disabled={loading}
                    minLength={6}
                    autoComplete="new-password"
                  />
                </div>

                <div className="form-group" style={{ marginBottom: '16px' }}>
                  <label htmlFor="confirm-password" className="form-label">
                    Confirm Password
                  </label>
                  <input
                    id="confirm-password"
                    type="password"
                    value={confirmPassword}
                    onChange={(e) => setConfirmPassword(e.target.value)}
                    className="form-input"
                    placeholder="Confirm new password"
                    required
                    disabled={loading}
                    minLength={6}
                    autoComplete="new-password"
                  />
                </div>

                <button
                  type="submit"
                  className="button button-primary"
                  style={{ width: '100%' }}
                  disabled={loading}
                >
                  {loading ? 'Updating Password...' : 'Update Password'}
                </button>
              </form>
            )}
          </div>
        </div>
      </div>
  );
};

export default ResetPassword;
