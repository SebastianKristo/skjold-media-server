import { test } from 'node:test';
import assert from 'node:assert/strict';
import { findSharedRegion, popcount, POINT } from '../src/segments/fingerprint.js';

function rand(seed: number) {
  let s = seed >>> 0;
  return () => (s = (Math.imul(s, 1664525) + 1013904223) >>> 0);
}
function series(n: number, seed: number) {
  const r = rand(seed);
  return Uint32Array.from({ length: n }, () => r());
}

test('popcount', () => {
  assert.equal(popcount(0), 0);
  assert.equal(popcount(0xffffffff), 32);
  assert.equal(popcount(0b1011), 3);
});

test('finds a shared 30 s intro at different offsets, tolerating bit noise', () => {
  const intro = series(Math.round(30 / POINT), 42);
  const a = new Uint32Array([...series(80, 1), ...intro, ...series(300, 2)]);
  const noisy = intro.map((v, i) => (i % 7 === 0 ? v ^ 0b101 : v)); // a few flipped bits
  const b = new Uint32Array([...series(200, 3), ...noisy, ...series(150, 4)]);
  const r = findSharedRegion(a, b, { minLength: 15, maxLength: 150 })!;
  assert.ok(r, 'region found');
  assert.ok(Math.abs(r.aStart - 80 * POINT) < 0.5, `aStart ${r.aStart}`);
  assert.ok(Math.abs(r.bStart - 200 * POINT) < 0.5, `bStart ${r.bStart}`);
  assert.ok(Math.abs(r.aEnd - r.aStart - 30) < 1, `length ${r.aEnd - r.aStart}`);
});

test('no region for unrelated audio', () => {
  assert.equal(findSharedRegion(series(1000, 7), series(1000, 8)), null);
});
