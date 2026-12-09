// Process-local, bounded fixed-window admission control. Supabase Auth remains
// responsible for provider-level limits (including direct Auth API calls).
export class AuthRateLimit {
  private buckets = new Map<string, { count: number; expires: number }>();
  private readonly capacity: number;
  private readonly windowMs: number;
  constructor(capacity = 10000, windowMs = 15 * 60 * 1000) {
    this.capacity = capacity;
    this.windowMs = windowMs;
  }
  take(entries: ReadonlyArray<readonly [string, number]>, now = Date.now()): number {
    for (const [key, bucket] of this.buckets) if (bucket.expires <= now) this.buckets.delete(key);
    const keys = new Set(entries.map(([key]) => key));
    const fresh = [...keys].filter(key => !this.buckets.has(key)).length;
    if (this.buckets.size + fresh > this.capacity) return Math.ceil(this.windowMs / 1000);
    let retry = 0;
    for (const [key, limit] of entries) {
      const bucket = this.buckets.get(key);
      if (bucket && bucket.count >= limit) retry = Math.max(retry, Math.ceil((bucket.expires - now) / 1000));
    }
    if (retry) return retry;
    for (const key of keys) {
      const bucket = this.buckets.get(key);
      if (bucket) bucket.count++;
      else this.buckets.set(key, { count: 1, expires: now + this.windowMs });
    }
    return 0;
  }
}
