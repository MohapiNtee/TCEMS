import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import type { PublicSystemConfig } from '../types/tcems';

let supabaseInstance: SupabaseClient | null = null;
let cachedKey = '';

export function getOrCreateSupabaseClient(config: PublicSystemConfig | null): SupabaseClient | null {
  const url = config?.supabaseUrl || (import.meta.env.VITE_SUPABASE_URL as string | undefined) || '';
  const anonKey =
    config?.supabaseAnonKey ||
    (import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined) ||
    (import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined) ||
    '';

  if (!url || !anonKey) {
    return null;
  }

  const nextKey = `${url}::${anonKey}`;
  if (supabaseInstance && cachedKey === nextKey) {
    return supabaseInstance;
  }

  supabaseInstance = createClient(url, anonKey, {
    auth: {
      autoRefreshToken: true,
      detectSessionInUrl: true,
    },
  });
  cachedKey = nextKey;
  return supabaseInstance;
}
