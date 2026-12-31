// Turns link_perf.js output (one JSON object per line) into a Markdown table.
//   node report.js RUNS live.jsonl             one table row per profile
//   node report.js RUNS main.jsonl pr.jsonl    compares medians; exit 1 if the PR is over a limit
//   node report.js RUNS --versions a.jsonl ... one table per profile, a column per file
// A missing or incomplete measurement is a failure, never a pass.
const fs = require('fs');

const MAX_WORSE = 0.15;
// The profiles a pull request is checked on, and how much later the game may become playable.
// Mid gets less: 15% of its 6 s would let 0.9 s through, and its medians move far less than that.
const PLAYABLE_MAX_WORSE = { slow: MAX_WORSE, mid: 0.1 };
// First paint is around 1 s, where 15% is noise: it must also be this much slower in seconds.
const FIRST_PAINT_SLACK_S = 0.5;
// And it must not go from within this on the slow profile to over it.
const FIRST_PAINT_CEILING_S = 3;
const NOTE =
  "Measured on a GitHub runner, whose CPU is not a phone's. Use these numbers to compare versions of " +
  'Warmer, not as the time a player waits.';
const COLUMNS = [
  ['first_paint_s', 'First paint (s)'],
  ['playable_s', 'Playable (s)'],
  ['kb_total', 'Total downloaded (KB)'],
];

const median = (list) => [...list].sort((a, b) => a - b)[Math.floor((list.length - 1) / 2)];

/** Returns {profile: [run, ...]}; throws unless every profile has `runs` complete runs. */
function read(file, runs) {
  const profiles = {};
  for (const line of fs.readFileSync(file, 'utf8').split('\n').filter((l) => l.startsWith('{'))) {
    const run = JSON.parse(line);
    for (const [key] of COLUMNS) {
      if (!(run[key] > 0)) throw new Error(`${file}: a ${run.profile} run has no ${key}`);
    }
    (profiles[run.profile] ||= []).push(run);
  }
  if (!Object.keys(profiles).length) throw new Error(`${file}: no measurements`);
  for (const [name, list] of Object.entries(profiles)) {
    if (list.length !== runs) throw new Error(`${file}: ${name} has ${list.length} runs, expected ${runs}`);
  }
  return profiles;
}

function table(profiles) {
  const cell = (list, key) => `**${median(list.map((r) => r[key]))}** (${list.map((r) => r[key]).join(', ')})`;
  return [
    `| Profile | ${COLUMNS.map(([, title]) => title).join(' | ')} |`,
    `|---|${COLUMNS.map(() => '---|').join('')}`,
    ...Object.entries(profiles).map(([name, list]) => `| ${name} | ${COLUMNS.map(([key]) => cell(list, key)).join(' | ')} |`),
  ].join('\n');
}

/** Is `b` (the PR) too much worse than `a` (main) in this column of this profile? */
function tooMuchWorse(profile, key, a, b) {
  const worse = b / a - 1 > (key === 'playable_s' ? PLAYABLE_MAX_WORSE[profile] : MAX_WORSE);
  if (key !== 'first_paint_s') return worse;
  const slowerBy = Math.round((b - a) * 1000) / 1000; // 2.2 - 1.7 is 0.5000000000000002
  const newlyOver = profile === 'slow' && a <= FIRST_PAINT_CEILING_S && b > FIRST_PAINT_CEILING_S;
  return (worse && slowerBy > FIRST_PAINT_SLACK_S) || newlyOver;
}

/** The limit in words, for the table. */
function limitText(profile, key) {
  if (key !== 'first_paint_s') {
    return `+${Math.round((key === 'playable_s' ? PLAYABLE_MAX_WORSE[profile] : MAX_WORSE) * 100)}%`;
  }
  const ceiling = profile === 'slow' ? `, or newly over ${FIRST_PAINT_CEILING_S} s` : '';
  return `+${MAX_WORSE * 100}% and +${FIRST_PAINT_SLACK_S} s${ceiling}`;
}

/** Compares the slow and the mid profile. All three columns of both decide. */
function compare(main, pr) {
  let ok = true;
  const rows = Object.keys(PLAYABLE_MAX_WORSE).flatMap((profile) => {
    if (!main[profile] || !pr[profile]) throw new Error(`both sides need the ${profile} profile`);
    return COLUMNS.map(([key, title]) => {
      const [a, b] = [main, pr].map((side) => median(side[profile].map((r) => r[key])));
      const change = b / a - 1;
      const bad = tooMuchWorse(profile, key, a, b);
      if (bad) ok = false;
      return `| ${profile} | ${title} | ${a} | ${b} | ${(change * 100).toFixed(1)}% | ${limitText(profile, key)} | ${bad ? 'FAIL' : 'ok'} |`;
    });
  });
  const text = ['| Profile | Median | main | this PR | Change | Limit | Result |', '|---|---|---|---|---|---|---|', ...rows].join('\n');
  return { ok, text };
}

const VERSION_ROWS = ['first_paint_s', 'first_frame_ms', 'box_ms', 'ready_ms', 'done_ms', 'usable_ms', 'gone_ms', 'playable_s', 'kb_total'];

/** Median, min-max and every run of each measure; "-" where a version has no such moment. */
function versions(names, sides) {
  const cell = (list, key) => {
    const values = list.map((r) => r[key]).filter((v) => v !== undefined);
    if (!values.length) return '-';
    return `**${median(values)}** ${Math.min(...values)}-${Math.max(...values)} (${values.join(', ')})`;
  };
  return Object.keys(sides[0]).map((profile) => [
    `### ${profile}`, '',
    `| Measure | ${names.join(' | ')} |`,
    `|---|${names.map(() => '---|').join('')}`,
    ...VERSION_ROWS.map((key) => `| ${key} | ${sides.map((side) => cell(side[profile], key)).join(' | ')} |`),
  ].join('\n')).join('\n\n');
}

module.exports = { read, table, compare, versions };

if (require.main === module) {
  const [, , runs, first, second] = process.argv;
  try {
    if (first === '--versions') {
      const files = process.argv.slice(4);
      const names = files.map((f) => f.replace(/\.jsonl$/, ''));
      console.log(`${versions(names, files.map((f) => read(f, Number(runs))))}\n\n${NOTE}`);
      return;
    }
    const a = read(first, Number(runs));
    if (second) {
      const { ok, text } = compare(a, read(second, Number(runs)));
      console.log(`${text}\n\n${NOTE}`);
      if (!ok) process.exitCode = 1;
    } else {
      console.log(`Median, then each run.\n\n${table(a)}\n\n${NOTE}`);
    }
  } catch (e) {
    console.log(`FAIL: ${e.message}`);
    process.exitCode = 1;
  }
}
