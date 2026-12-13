import { createClient } from '@supabase/supabase-js';
import { SUPABASE_ANON_KEY, SUPABASE_URL, supabase } from '../lib/supabase';

export interface UploadAccount {
  readonly ownerId: string;
  readonly client: typeof supabase;
  readonly signal: AbortSignal;
}

// No shared auth adapter or persisted session. Even a storage request dispatched
// after an asynchronous compression step can only use the original verified JWT.
export async function verifiedUploadAccount(ownerId: string, token: string, signal: AbortSignal): Promise<UploadAccount | null> {
  const { data: { user }, error } = await supabase.auth.getUser(token);
  if (signal.aborted || error || !user || user.is_anonymous || user.id !== ownerId) return null;
  const { data: { session }, error: changed } = await supabase.auth.getSession();
  if (signal.aborted || changed || session?.access_token !== token || session.user?.is_anonymous || session.user?.id !== ownerId) return null;

  // Avoid constructing an SDK client just to inspect an empty queue. The SDK
  // also caches its initial token for Realtime, even with no channels open.
  let client: typeof supabase | undefined;
  return {
    ownerId, signal,
    get client() {
      if (client) return client;
      signal.throwIfAborted();
      client = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
        accessToken: async () => token || null,
        global: {
          fetch: async (input, init) => {
            signal.throwIfAborted();
            const combined = init?.signal && AbortSignal.any ? AbortSignal.any([signal, init.signal]) : signal;
            return fetch(input, { ...init, signal: combined });
          },
        },
      });
      signal.addEventListener('abort', () => {
        token = '';
        void client?.realtime.setAuth();
      }, { once: true });
      return client;
    },
  };
}
