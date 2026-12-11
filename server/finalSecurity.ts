import { createHash } from 'node:crypto';
import type { Request, Response } from 'express';
import type { SupabaseClient } from '@supabase/supabase-js';
import { clientIp } from './httpSecurity.ts';

export type AdmissionScope = 'recovery' | 'password-report';
const hash = (value: string) => createHash('sha256').update(value).digest('hex');

// No process-local fallback: database failure must not silently bypass protection.
export async function enforcePersistentAuthLimit(client: SupabaseClient | null, req: Request, res: Response, scope: AdmissionScope, subject: string): Promise<boolean> {
  try {
    if (!client) throw new Error('Missing server client');
    const { data, error } = await client.rpc('consume_auth_admission_phase7', {
      p_scope: scope, p_ip_hash: hash(clientIp(req)), p_subject_hash: hash(subject),
    }).abortSignal(AbortSignal.timeout(8000));
    if (error || typeof data !== 'number' || !Number.isInteger(data) || data < 0 || data > 900) throw new Error('Invalid admission response');
    if (data === 0) return true;
    res.setHeader('Retry-After', String(data));
    res.status(429).json({ error: 'Too many requests. Please try again later.' });
    return false;
  } catch {
    console.error(JSON.stringify({ event: 'TCEMS_AUTH_ADMISSION_UNAVAILABLE', severity: 'error', scope, at: new Date().toISOString() }));
    res.status(503).json({ error: 'Security service temporarily unavailable. Please try again later.' });
    return false;
  }
}

export async function recordSecurityAudit(action: string, insert: () => PromiseLike<{ error: unknown }>): Promise<void> {
  try {
    const result = await insert();
    if (result.error) throw new Error('Audit insert failed');
  } catch {
    // Keep credentials, request payloads and provider error details out of logs.
    console.error(JSON.stringify({ event: 'TCEMS_SECURITY_AUDIT_WRITE_FAILED', severity: 'error', action, at: new Date().toISOString() }));
    throw new Error('SECURITY_AUDIT_UNAVAILABLE');
  }
}

export function internalFilePath(raw: string): boolean {
  let value = raw.split('?')[0];
  try {
    for (let i = 0; i < 3 && value.includes('%'); i++) {
      const next = decodeURIComponent(value);
      if (next === value) break;
      value = next;
    }
  } catch { return true; }
  value = value.replace(/\\/g, '/').toLowerCase();
  if (value.includes('\0') || value.includes('%')) return true;
  const pieces = value.split('/').filter(Boolean);
  if (pieces.some(x => x === '..' || x === '.git' || x === 'supabase' || x === 'server' || x === 'tests' || x === 'docs' || x === 'scripts' || x === 'server.ts' || /^\.env(?:\.|$)/.test(x))) return true;
  return /\.(?:sql|pem|key|crt|map)$/.test(value) || /(?:^|\/)(?:bun\.lock|package(?:-lock)?\.json|tsconfig\.json|vite\.config\.ts)$/.test(value);
}
