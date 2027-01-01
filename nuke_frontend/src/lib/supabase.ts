import { createClient } from '@supabase/supabase-js';
// Import env vars - these are computed in an IIFE so they're safe
import { SUPABASE_ANON_KEY as ENV_SUPABASE_ANON_KEY, SUPABASE_URL as ENV_SUPABASE_URL } from './env';
import { fetchUnlessEmpty } from './emptyReads';

// Define basic types for the database
export type Json = string | number | boolean | null | { [key: string]: Json } | Json[]

// Use a function to ensure proper initialization order - can't be reordered by bundler
function initializeSupabase() {
  // Get environment variables (supports both VITE_* and legacy SUPABASE_* names)
  // Access the imported values directly - they're already initialized from env.ts IIFE
  const url = (ENV_SUPABASE_URL || '').trim();
  const key = (ENV_SUPABASE_ANON_KEY || '').trim();
  
  // Optional environment debug logging
  const ENABLE_DEBUG = (import.meta as any).env?.VITE_ENABLE_DEBUG === 'true';
  if (ENABLE_DEBUG) {
    console.log('Auth system initialized with Supabase configuration');
    console.log('VITE_SUPABASE_URL:', url);
    console.log('VITE_SUPABASE_ANON_KEY present:', !!key);
    if (!url) console.warn('Missing VITE_SUPABASE_URL - check your .env file');
    if (!key) console.warn('Missing VITE_SUPABASE_ANON_KEY - check your .env file');
  }

  // Validate required environment variables (fail fast if missing)
  if (!url || !key) {
    const missingVars: string[] = [];
    if (!url) missingVars.push('VITE_SUPABASE_URL (or SUPABASE_URL)');
    if (!key) missingVars.push('VITE_SUPABASE_ANON_KEY (or SUPABASE_ANON_KEY)');
    const message = `Missing required Supabase configuration: ${missingVars.join(', ')}`;
    console.error(message);
    throw new Error(`${message}. Configure these environment variables before running the app.`);
  }

  // Create Supabase client
  const client = createClient(
    url,
    key,
    {
      auth: {
        autoRefreshToken: true,
        persistSession: true,
        detectSessionInUrl: true
      },
      global: { fetch: fetchUnlessEmpty }
    }
  );

  return { url, key, client };
}

// Initialize immediately but through function call to ensure order
const _supabaseInit = initializeSupabase();

// Export constants - these are safe because _supabaseInit is fully initialized
export const SUPABASE_URL: string = _supabaseInit.url;
export const SUPABASE_ANON_KEY: string = _supabaseInit.key;
export const supabase = _supabaseInit.client;

// Utility to get Supabase Functions URL
export const getSupabaseFunctionsUrl = () => {
  if (!_supabaseInit.url) throw new Error('VITE_SUPABASE_URL is not defined');
  return `${_supabaseInit.url}/functions/v1`;
};

// Suppress non-critical errors (404s for optional tables, WebSocket connection failures)
const originalError = console.error;
console.error = (...args) => {
  const message = args.join(' ');
  // Suppress image_tags table missing errors
  if (message.includes('image_tags') && (message.includes('404') || message.includes('relation') && message.includes('does not exist'))) {
    console.debug('Image tagging feature not available - table missing');
    return;
  }
  // Suppress WebSocket connection failures (Supabase Realtime will retry automatically)
  if (message.includes('WebSocket connection') && message.includes('failed')) {
    // Only log at debug level - these are non-critical and Supabase handles retries
    console.debug('WebSocket connection attempt (will retry automatically)');
    return;
  }
  originalError.apply(console, args);
};

// Helper function to get the current user ID.
// Uses getSession() (cached, lock-free) instead of getUser() to avoid
// the Web Locks API contention on `sb-*-auth-token` when many call sites
// fire on the same render (the cause of the 2026-05-24 ?tab=garage hang).
// AuthContext is the only consumer that should ever call getUser() directly.
export const getCurrentUserId = async (): Promise<string | null> => {
  try {
    const { data, error } = await supabase.auth.getSession();
    if (error) throw error;
    return data.session?.user?.id || null;
  } catch (error) {
    console.error('Error getting user ID:', error);
    return null;
  }
};

// Helper to check if the user is authenticated
export const isAuthenticated = async (): Promise<boolean> => {
  const { data } = await supabase.auth.getSession();
  return !!data.session;
}; 