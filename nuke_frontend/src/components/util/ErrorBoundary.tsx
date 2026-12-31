import React from 'react';
import { reloadForMissingScript } from '../../lib/missingPageFiles';
import { trackError } from '../../lib/track';

interface ErrorBoundaryState { hasError: boolean; message?: string }

export default class ErrorBoundary extends React.Component<React.PropsWithChildren<{}>, ErrorBoundaryState> {
  constructor(props: any) {
    super(props);
    this.state = { hasError: false };
  }

  static getDerivedStateFromError(error: any) {
    return { hasError: true, message: error?.message || 'Something went wrong' };
  }

  componentDidCatch(error: any, info: any) {
    console.error('ErrorBoundary caught:', error, info);
    trackError({ kind: 'error_screen', message: error?.message });

    // React catches dynamic import failures inside Suspense/routes before they reach `window`,
    // so recover here as well to break out of deploy drift.
    reloadForMissingScript(error);
  }

  render() {
    if (this.state.hasError) {
      return (
        <div className="container compact">
          <div className="main">
            <div className="card"><div className="card-body">
              <div className="text">An error occurred rendering this section.</div>
              {this.state.message && <div className="text text-small text-muted" style={{ marginTop: 6 }}>{this.state.message}</div>}
            </div></div>
          </div>
        </div>
      );
    }
    return this.props.children as any;
  }
}


