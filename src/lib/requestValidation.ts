/** Calendar date in Lesotho, independent of the device/server timezone. */
export function maseruToday(now = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Africa/Maseru', year: 'numeric', month: '2-digit', day: '2-digit',
  }).formatToParts(now);
  const part = (type: string) => parts.find(p => p.type === type)!.value;
  return `${part('year')}-${part('month')}-${part('day')}`;
}

export function returnDateError(value: string | null, now = new Date()): string | null {
  if (!value) return null;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith('0000-')) {
    return 'Expected return date must be a valid calendar date (YYYY-MM-DD).';
  }
  const parsed = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== value) {
    return 'Expected return date must be a valid calendar date (YYYY-MM-DD).';
  }
  return value < maseruToday(now) ? 'Expected return date cannot be in the past. Choose today or a future date.' : null;
}
