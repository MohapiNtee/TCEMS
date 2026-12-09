import { test } from 'node:test';
import assert from 'node:assert/strict';
import { AuthRateLimit } from '../server/authRateLimit.ts';
test('subject limit, expiry, and no charge on denial', () => {
  const limiter = new AuthRateLimit(100, 900000);
  const entries = [['ip', 4], ['email', 3]] as const;
  for (let i=0;i<3;i++) assert.equal(limiter.take(entries, 0), 0);
  assert.equal(limiter.take(entries, 1000), 899);
  assert.equal(limiter.take([['ip',4],['other',3]], 1000), 0);
  assert.ok(limiter.take([['ip',4],['third',3]], 1000)>0);
  assert.equal(limiter.take(entries, 900000), 0);
});
test('capacity is bounded and expired keys are removed', () => {
  const limiter = new AuthRateLimit(2, 1000);
  assert.equal(limiter.take([['a',2],['b',2]], 0), 0);
  assert.equal(limiter.take([['c',2]], 0), 1);
  assert.equal(limiter.take([['c',2]], 1000), 0);
});
