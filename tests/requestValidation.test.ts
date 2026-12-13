import { test } from 'node:test';
import assert from 'node:assert/strict';
import { maseruToday, returnDateError } from '../src/lib/requestValidation.ts';
const now = new Date('2026-12-10T22:01:00Z');
test('Lesotho calendar boundary, past/today/future and optional date', () => {
  assert.equal(maseruToday(now), '2026-12-11');
  assert.ok(returnDateError('2026-12-10', now));
  assert.equal(returnDateError('2026-12-11', now), null);
  assert.equal(returnDateError('2026-12-12', now), null);
  assert.equal(returnDateError(null, now), null);
});
test('invalid calendar dates are rejected', () => {
  for (const date of ['2027-02-29','2027-04-31','2027-13-01','2027-01-00','12/12/2026','0000-01-01']) assert.ok(returnDateError(date, now));
  assert.equal(returnDateError('2028-02-29', now), null);
});
