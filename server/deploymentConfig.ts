function legacyRole(value: string): string | undefined {
  try {
    const parts = value.split('.');
    if (parts.length !== 3) return undefined;
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    return typeof payload.role === 'string' ? payload.role : undefined;
  } catch { return undefined; }
}
export function isPublicKey(value: string): boolean {
  return value.startsWith('sb_publishable_') || legacyRole(value) === 'anon';
}
export function isServerKey(value: string): boolean {
  return value.startsWith('sb_secret_') || legacyRole(value) === 'service_role';
}
export function assertBrowserSecretsAbsent(env: Record<string, string | undefined>): void {
  for (const [name, raw] of Object.entries(env)) {
    if (!name.startsWith('VITE_') || !raw) continue;
    const value = raw.trim();
    if (isServerKey(value) || (env.SUPABASE_SERVICE_ROLE_KEY && value === env.SUPABASE_SERVICE_ROLE_KEY.trim())) {
      throw new Error(`Privileged key in browser environment: ${name}`);
    }
    if (/^VITE_SUPABASE_(?:ANON|PUBLISHABLE)_KEY$/.test(name) && !isPublicKey(value)) throw new Error(`Invalid public key: ${name}`);
  }
}
function origin(value: string, name: string): URL {
  let url: URL;
  try { url = new URL(value); } catch { throw new Error(`Invalid ${name}`); }
  if (url.username || url.password || url.pathname !== '/' || url.search || url.hash) throw new Error(`Invalid ${name}: origin required`);
  return url;
}
export function validateDeployment(env: Record<string,string|undefined>, config: {url:string;anonKey:string;serviceRoleKey:string}, production: boolean): string {
  assertBrowserSecretsAbsent(env);
  if (config.anonKey && !isPublicKey(config.anonKey)) throw new Error('SUPABASE_ANON_KEY must be a public key');
  if (config.serviceRoleKey && (!isServerKey(config.serviceRoleKey) || config.serviceRoleKey === config.anonKey)) throw new Error('SUPABASE_SERVICE_ROLE_KEY must be a separate privileged key');
  if (!production) return '127.0.0.1';
  if (!config.url || !config.anonKey || !config.serviceRoleKey) throw new Error('Production Supabase configuration incomplete');
  const db = origin(config.url,'SUPABASE_URL');
  if (db.protocol !== 'https:') throw new Error('SUPABASE_URL must use HTTPS');
  if (env.VITE_SUPABASE_URL && origin(env.VITE_SUPABASE_URL,'VITE_SUPABASE_URL').origin !== db.origin) throw new Error('Browser and server Supabase URLs differ');
  const app = origin(env.APP_URL || '', 'APP_URL');
  const local = ['localhost','127.0.0.1','[::1]'].includes(app.hostname);
  if (!local && app.protocol !== 'https:') throw new Error('Public APP_URL must use HTTPS');
  if (!['http:','https:'].includes(app.protocol)) throw new Error('Invalid APP_URL protocol');
  if (env.TCEMS_OVERDUE_SCHEDULER_ENABLED && !['true','false'].includes(env.TCEMS_OVERDUE_SCHEDULER_ENABLED)) throw new Error('Invalid scheduler setting');
  return local ? '127.0.0.1' : '0.0.0.0';
}
