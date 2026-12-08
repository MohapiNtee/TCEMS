import type { SupabaseClient } from '@supabase/supabase-js';

/** Opt-in on the continuously running deployment. PostgreSQL serializes across instances. */
export function startOverdueScheduler(client: SupabaseClient | null): void {
  if (process.env.TCEMS_OVERDUE_SCHEDULER_ENABLED !== 'true') return;
  if (!client) {
    console.error('Overdue scheduler enabled but server database credentials are unavailable.');
    return;
  }
  let running = false;
  const tick = async () => {
    if (running) return;
    running = true;
    try {
      const { error } = await client.rpc('run_overdue_scheduler_phase6');
      if (error) throw error;
    } catch {
      console.error('Overdue scheduler failed; check migration 013 and database health.');
    } finally {
      running = false;
    }
  };
  void tick();
  const timer = setInterval(() => void tick(), 60_000);
  timer.unref();
}
