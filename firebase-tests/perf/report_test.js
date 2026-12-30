// node --test firebase-tests/perf/report_test.js
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { read, compare } = require('./report.js');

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

test('one odd run does not decide', () => {
  const main = side(run(20, 3000), run(20, 3000), run(20, 3000));
  assert.equal(compare(main, side(run(20, 3000), run(60, 3000), run(20, 3000))).ok, true);
  assert.equal(compare(main, side(run(30, 3000), run(20, 3000), run(30, 3000))).ok, false);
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
