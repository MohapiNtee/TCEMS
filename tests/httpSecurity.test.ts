import { test } from 'node:test';
import assert from 'node:assert/strict';
import { clientIp, productionCsp, securityHeaders, trustedProxyAddresses } from '../server/httpSecurity.ts';
import type { Request, Response } from 'express';

test('proxy trust defaults off and rejects wildcard, hop-count and CIDR settings', () => {
  assert.equal(trustedProxyAddresses(), false);
  assert.deepEqual(trustedProxyAddresses('10.0.0.1, ::1,10.0.0.1'), ['10.0.0.1', '::1']);
  for (const raw of ['true', '1', 'loopback', '0.0.0.0', '::', '10.0.0.0/8']) assert.throws(() => trustedProxyAddresses(raw));
});
test('client IP consumes Express-resolved IP, never raw forwarded headers', () => {
  const req = { ip: '192.0.2.1', socket: { remoteAddress: '127.0.0.1' }, headers: { 'x-forwarded-for': '198.51.100.7' } } as unknown as Request;
  assert.equal(clientIp(req), '192.0.2.1');
  assert.equal(clientIp({ ...req, ip: undefined } as Request), '127.0.0.1');
  assert.equal(clientIp({ ...req, ip: 'not-an-ip' } as Request), 'unknown');
});
test('production CSP limits scripts and connections and rejects invalid origins', () => {
  const csp = productionCsp('https://project.supabase.co');
  assert.match(csp, /script-src 'self';/);
  assert.match(csp, /connect-src 'self' https:\/\/project\.supabase\.co wss:\/\/project\.supabase\.co;/);
  assert.match(csp, /frame-ancestors 'none'/);
  assert.doesNotMatch(csp, /unsafe-eval/);
  for (const url of ['http://project.supabase.co', 'https://x.test/path', 'https://a:b@x.test']) assert.throws(() => productionCsp(url));
});
test('security headers enforce CSP only in production, HSTS only over secure transport and no-store on API', () => {
  for (const [prod, secure] of [[true,true],[true,false],[false,true]] as const) {
    const headers = new Map<string,string>(); let called = false;
    securityHeaders(prod, 'https://project.supabase.co')({ secure, path: '/api/auth/me' } as Request,
      { setHeader: (key: string, value: string) => headers.set(key, value) } as unknown as Response, () => { called = true; });
    assert.equal(called,true);
    assert.equal(headers.get('Cache-Control'),'no-store');
    assert.equal(headers.get('X-Frame-Options'),'DENY');
    assert.equal(headers.has('Content-Security-Policy'),prod);
    assert.equal(headers.has('Strict-Transport-Security'),prod && secure);
  }
});
