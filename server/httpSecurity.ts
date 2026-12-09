import { isIP } from 'node:net';
import type { Request, Response, NextFunction } from 'express';

// Never enable blanket proxy trust or trust a variable number of network hops.
export function trustedProxyAddresses(raw = ''): false | string[] {
  const addresses = raw.split(',').map(value => value.trim()).filter(Boolean);
  if (addresses.some(value => !isIP(value) || value === '0.0.0.0' || value === '::')) {
    throw new Error('TCEMS_TRUSTED_PROXY_IPS must contain exact trusted proxy IP addresses only.');
  }
  return addresses.length ? [...new Set(addresses)] : false;
}

export function clientIp(req: Pick<Request, 'ip' | 'socket'>): string {
  const address = req.ip || req.socket.remoteAddress || '';
  return isIP(address) ? address : 'unknown';
}

export function productionCsp(supabaseUrl: string): string {
  const connect = ["'self'"];
  if (supabaseUrl) {
    const url = new URL(supabaseUrl);
    if (url.protocol !== 'https:' || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
      throw new Error('Production SUPABASE_URL must be an HTTPS origin.');
    }
    connect.push(url.origin, `wss://${url.host}`);
  }
  return ["default-src 'self'", "script-src 'self'", "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src 'self' https://fonts.gstatic.com data:", "img-src 'self' data: blob: https:",
    `connect-src ${connect.join(' ')}`, "object-src 'none'", "base-uri 'none'", "frame-ancestors 'none'",
    "form-action 'self'", "frame-src 'none'", "worker-src 'self' blob:", "manifest-src 'self'"].join('; ');
}

export function securityHeaders(production: boolean, supabaseUrl: string) {
  const csp = production ? productionCsp(supabaseUrl) : null;
  return (req: Request, res: Response, next: NextFunction) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('X-DNS-Prefetch-Control', 'off');
    res.setHeader('X-Frame-Options', 'DENY');
    res.setHeader('Permissions-Policy', 'geolocation=(), microphone=(), camera=(self)');
    if (csp) res.setHeader('Content-Security-Policy', csp);
    if (production && req.secure) res.setHeader('Strict-Transport-Security', 'max-age=31536000');
    if (/^\/api(?:\/|$)/i.test(req.path)) res.setHeader('Cache-Control', 'no-store');
    next();
  };
}
