// node --test firebase-tests/perf/report_test.js
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { read, compare, versions } = require('./report.js');

const run = (playable_s, kb_total, profile = 'slow') => ({ profile, first_paint_s: 10, playable_s, kb_total });
const side = (...runs) => ({ slow: runs });

test('passes up to 15% worse and fails above it, for time and for bytes', () => {
  const main = side(run(20, 3000), run(20, 3000), run(20, 3000));
  assert.equal(compare(main, main).ok, true);
  assert.equal(compare(main, side(run(23, 3450))).ok, true);
  assert.equal(compare(main, side(run(23.1, 3000))).ok, false);
  assert.equal(compare(main, side(run(20, 3451))).ok, false);
  assert.equal(compare(main, side(run(10, 1000))).ok, true);
});

const painted = (first_paint_s) => side({ ...run(20, 3000), first_paint_s });
const paints = (main, pr) => compare(painted(main), painted(pr)).ok;

test('first paint fails only when over 15% and over 0.5 s worse', () => {
  assert.equal(paints(1, 1.5), true); // 50% worse, exactly 0.5 s
  assert.equal(paints(1.7, 2.2), true); // 0.5 s, although the subtraction gives a little more
  assert.equal(paints(1, 1.6), false); // both over
  assert.equal(paints(20, 23), true); // 3 s slower, exactly 15%
  assert.equal(paints(20, 23.1), false);
  assert.equal(paints(10, 11), true); // 1 s slower, only 10%
  assert.equal(paints(21, 1), true); // much better
});

test('first paint fails when it goes over 3 s from 3 s or less', () => {
  assert.equal(paints(2.9, 3), true); // 3 s is not over
  assert.equal(paints(2.9, 3.1), false); // small change, but over the line
  assert.equal(paints(3, 3.1), false); // main at the line counts as within it
  assert.equal(paints(3.1, 3.2), true); // main was already over: only the other rule
});

test('the table says which column failed', () => {
  const { text } = compare(painted(1), painted(4));
  assert.match(text, /First paint \(s\) \| 1 \| 4 \| 300\.0% \| \+15% and \+0\.5 s, or newly over 3 s \| FAIL \|/);
  assert.match(text, /Playable \(s\) \| 20 \| 20 \| 0\.0% \| \+15% \| ok \|/);
});

test('one odd run does not decide', () => {
  const main = side(run(20, 3000), run(20, 3000), run(20, 3000));
  assert.equal(compare(main, side(run(20, 3000), run(60, 3000), run(20, 3000))).ok, true);
  assert.equal(compare(main, side(run(30, 3000), run(20, 3000), run(30, 3000))).ok, false);
});

test('the versions table gives median, range and every run, and "-" for a missing moment', () => {
  const at = (done_ms) => ({ ...run(2, 3000, 'mid'), done_ms });
  const text = versions(['old', 'new'], [{ mid: [at(), at(), at()] }, { mid: [at(900), at(700), at(800)] }]);
  assert.match(text, /\| done_ms \| - \| \*\*800\*\* 700-900 \(900, 700, 800\) \|/);
});

test('missing or incomplete measurements are errors', () => {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'report-')), 'runs.jsonl');
  const write = (...runs) => fs.writeFileSync(file, runs.map((r) => JSON.stringify(r)).join('\n'));
  write();
  assert.throws(() => read(file, 3), /no measurements/);
  write(run(20, 3000), run(20, 3000));
  assert.throws(() => read(file, 3), /2 runs, expected 3/);
  write(run(null, 3000));
  assert.throws(() => read(file, 1), /no playable_s/);
  write(run(20, 3000));
  assert.equal(read(file, 1).slow.length, 1);
  assert.throws(() => compare(read(file, 1), { mid: [run(1, 1, 'mid')] }), /slow profile/);
  fs.rmSync(path.dirname(file), { recursive: true });
});
