import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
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
function publish(edit, args = [], live = {}) {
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
    write({ ...base(), ...live });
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
    const notices = live['notices.json'] && JSON.parse(git(origin, 'show', 'main:site/data/notices.json'));
    return { status: run.status, out: run.stdout + run.stderr, pushed: git(origin, 'rev-parse', 'main') !== before, notices };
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

test("the daily publish keeps main's notices.json, whatever the branch has", () => {
  for (const edit of [() => {}, (d) => { d['notices.json'] = { notices: [] }; }]) {
    const r = publish((d) => { d['resets.json'].resets.push(reset('2026-03-01T00:00:00Z')); edit(d); }, [], { 'notices.json': { notices: [{ source: 'x' }] } });
    assert.equal(r.status, 0, r.out);
    assert.equal(r.pushed, true);
    assert.deepEqual(r.notices, { notices: [{ source: 'x' }] });
  }
});
