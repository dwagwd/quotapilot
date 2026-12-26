import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const scripts = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'scripts');
const reset = (at, extra = {}) => ({ provider: 'claude', at, source: 'https://example.test/a', ...extra });
const base = () => ({
  'resets.json': { trackers: [{ url: 'https://example.test/t' }], resets: [reset('2026-01-01T00:00:00Z'), reset('2026-02-01T00:00:00Z')] },
  'changes.json': { changes: [{ provider: 'claude', date: '2026-01-01', kind: 'price' }] },
  'plans.json': { providers: [{ id: 'claude', plans: [{ name: 'Pro' }, { name: 'Max' }] }] },
  'models.json': { models: [{ id: 'm1' }, { id: 'm2' }] },
});

// A clone whose origin/main holds base(); `edit` changes the local data before publishing.
function publish(edit, args = []) {
  const root = mkdtempSync(join(tmpdir(), 'publish-guard-'));
  const origin = join(root, 'origin.git');
  const work = join(root, 'work');
  const env = { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' };
  const git = (cwd, ...a) => execFileSync('git', a, { cwd, env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
  const write = (data) => {
    rmSync(join(work, 'site', 'data'), { recursive: true, force: true });
    mkdirSync(join(work, 'site', 'data'), { recursive: true });
    for (const [name, json] of Object.entries(data)) writeFileSync(join(work, 'site', 'data', name), JSON.stringify(json));
  };
  try {
    git(root, 'init', '--bare', '-b', 'main', origin);
    git(root, 'clone', origin, work);
    cpSync(scripts, join(work, 'scripts'), { recursive: true });
    write(base());
    git(work, 'add', '-A');
    git(work, 'commit', '-m', 'live');
    git(work, 'push', 'origin', 'HEAD:main');
    const data = base();
    edit(data);
    write(data);
    git(work, 'add', '-A');
    git(work, 'commit', '-m', 'edit');
    const before = git(origin, 'rev-parse', 'main');
    const run = spawnSync('bash', ['scripts/publish-site-data.sh', '--skip-validate', ...args], { cwd: work, env, encoding: 'utf8' });
    return { status: run.status, out: run.stdout + run.stderr, pushed: git(origin, 'rev-parse', 'main') !== before };
  } finally {
    // git may still be finishing background maintenance in the temp repo.
    rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
}

const refused = {
  'a reset': (d) => d['resets.json'].resets.pop(),
  'a reset replaced by another, same count': (d) => { d['resets.json'].resets[1] = reset('2026-03-01T00:00:00Z'); },
  'a tracker': (d) => { d['resets.json'].trackers = []; },
  'a change': (d) => { d['changes.json'].changes = []; },
  'a plan': (d) => d['plans.json'].providers[0].plans.pop(),
  'a model': (d) => d['models.json'].models.pop(),
  'a whole file': (d) => { delete d['models.json']; },
};
for (const [name, edit] of Object.entries(refused)) {
  test(`publish refuses to remove ${name}`, () => {
    const r = publish(edit);
    assert.equal(r.status, 1, r.out);
    assert.match(r.out, /would remove/);
    assert.equal(r.pushed, false);
  });
}

test('publish accepts added and edited records', () => {
  const r = publish((d) => {
    d['resets.json'].resets.push(reset('2026-03-01T00:00:00Z'));
    d['resets.json'].resets[0].source = 'https://example.test/official';
  });
  assert.equal(r.status, 0, r.out);
  assert.equal(r.pushed, true);
});

test('--allow-removals publishes a deliberate removal', () => {
  const r = publish((d) => d['models.json'].models.pop(), ['--allow-removals']);
  assert.equal(r.status, 0, r.out);
  assert.equal(r.pushed, true);
});

// The real data, validator and script: `mainHas` and `branchHas` say who has notices.json; `race` runs while the publish is under way.
function daily({ mainHas, branchHas, args = [], race }) {
  const root = mkdtempSync(join(tmpdir(), 'publish-daily-')), origin = join(root, 'o.git'), work = join(root, 'w'), other = join(root, 'other'), bin = join(root, 'bin');
  const site = join(scripts, '..', 'site'), env = { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' };
  const git = (cwd, ...a) => execFileSync('git', a, { cwd, env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
  const file = join(work, 'site/data/notices.json'), notices = (has) => has ? writeFileSync(file, JSON.stringify({ notices: has })) : rmSync(file, { force: true });
  try {
    git(root, 'init', '--bare', '-b', 'main', origin); git(root, 'clone', origin, work);
    cpSync(scripts, join(work, 'scripts'), { recursive: true });
    rmSync(join(work, 'scripts/gen-prices.py'), { force: true });
    for (const d of ['data', 'scripts', 'assets']) cpSync(join(site, d), join(work, 'site', d), { recursive: true });
    notices(mainHas);
    git(work, 'add', '-A'); git(work, 'commit', '-m', 'live'); git(work, 'push', 'origin', 'HEAD:main');
    git(root, 'clone', origin, other);
    notices(branchHas);
    const resets = join(work, 'site/data/resets.json'), j = JSON.parse(readFileSync(resets));
    j.resets.push({ ...j.resets[0], at: '2026-01-02T03:04:05Z' });
    writeFileSync(resets, JSON.stringify(j));
    git(work, 'add', '-A'); git(work, 'commit', '-m', 'daily');
    const before = git(origin, 'rev-parse', 'main');
    if (race) {
      // A git that lets main move, and this clone's origin/main with it, right after the publish has read main.
      const real = execFileSync('bash', ['-c', 'command -v git'], { encoding: 'utf8' }).trim();
      mkdirSync(bin);
      writeFileSync(join(bin, 'git'), `#!/bin/bash
if [ "$1" = write-tree ] && [ ! -e "${root}/raced" ]; then
  touch "${root}/raced"
  ( unset GIT_INDEX_FILE; cd "${other}" && echo '{"notices":[],"hourly":1}' > site/data/notices.json && "${real}" add -A && "${real}" commit -qm hourly && "${real}" push -q origin HEAD:main && cd "${work}" && "${real}" fetch -q origin main ) >/dev/null 2>&1
fi
exec "${real}" "$@"
`);
      chmodSync(join(bin, 'git'), 0o755);
      env.PATH = `${bin}:${env.PATH}`;
    }
    const run = spawnSync('bash', ['scripts/publish-site-data.sh', ...args], { cwd: work, env, encoding: 'utf8' });
    env.PATH = process.env.PATH;
    const after = git(origin, 'rev-parse', 'main');
    let live = null;
    try { live = JSON.parse(git(origin, 'show', 'main:site/data/notices.json')); } catch { /* main has none */ }
    return { status: run.status, out: run.stdout + run.stderr, pushed: after !== before, live, changed: git(origin, 'diff', '--name-only', before, after), subject: git(origin, 'log', '-1', '--format=%s', 'main') };
  } finally {
    rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  }
}
const post = { provider: 'chatgpt', product: 'Codex', announced: '2026-12-25T22:49:48Z', by: '2026-12-27T00:00:00Z', source: 'https://x.com/thsottiaux/status/2136595292728484104', sourceHandle: '@thsottiaux' };

test("the daily publish, with validation, keeps main's notices.json or its absence, whatever the branch has", () => {
  for (const mainHas of [null, [post]]) for (const branchHas of [null, [], [{ broken: 1 }]]) {
    const name = JSON.stringify({ mainHas: !!mainHas, branchHas });
    const dry = daily({ mainHas, branchHas, args: ['--dry-run'] });
    assert.deepEqual([dry.status, dry.pushed], [0, false], name + dry.out);
    const r = daily({ mainHas, branchHas });
    assert.deepEqual([r.status, r.pushed, r.changed], [0, true, 'site/data/resets.json'], name + r.out);
    assert.deepEqual(r.live, mainHas && { notices: mainHas }, name);
  }
  const bad = daily({ mainHas: [{ ...post, source: 'https://x.com/someone/status/1' }], branchHas: null });
  assert.deepEqual([bad.status, bad.pushed], [1, false], bad.out);
});

test('a publish that main overtook is refused, and the other change stays', () => {
  const r = daily({ mainHas: [post], branchHas: [post], race: true });
  assert.notEqual(r.status, 0, r.out);
  assert.equal(r.subject, 'hourly');
  assert.equal(r.live.hourly, 1);
});
