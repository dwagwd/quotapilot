// Refuse a site data publish that would drop records already on origin/main.
// Usage: node scripts/check-site-data-removals.mjs <live-ref> <new-ref>
import { execFileSync } from 'node:child_process';

const [liveRef, newRef] = process.argv.slice(2);
if (!liveRef || !newRef) {
  console.error('usage: check-site-data-removals.mjs <live-ref> <new-ref>');
  process.exit(2);
}
const git = (...args) => execFileSync('git', args, { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
const files = (ref) => git('ls-tree', '-r', '--name-only', ref, '--', 'site/data').split('\n').filter(Boolean);
const load = (ref, path) => JSON.parse(git('show', `${ref}:${path}`));

// Identity of a record. Text, source and dates checked may change; identity may not.
const RECORDS = {
  'site/data/resets.json': (j) => [
    ...j.resets.map((r) => `reset ${r.provider} ${r.at}`),
    ...(j.trackers ?? []).map((t) => `tracker ${t.url}`),
    ...(j.watched ?? []).map((w) => `watched ${w.handle}`),
  ],
  'site/data/changes.json': (j) => j.changes.map((c) => `change ${c.provider} ${c.date} ${c.kind}`),
  'site/data/plans.json': (j) => j.providers.flatMap((p) => p.plans.map((plan) => `plan ${p.id} ${plan.name}`)),
  'site/data/models.json': (j) => j.models.map((m) => `model ${m.id}`),
};

const present = new Set(files(newRef));
const missing = [];
for (const path of files(liveRef)) {
  if (!present.has(path)) {
    missing.push(`file ${path}`);
    continue;
  }
  const ids = RECORDS[path];
  if (!ids) continue;
  // Count, so that two records with one identity cannot silently become one.
  const left = new Map();
  for (const id of ids(load(newRef, path))) left.set(id, (left.get(id) ?? 0) + 1);
  for (const id of ids(load(liveRef, path))) {
    if (left.get(id)) left.set(id, left.get(id) - 1);
    else missing.push(id);
  }
}

if (missing.length) {
  console.error(`Publishing would remove ${missing.length} live record(s):`);
  for (const item of missing) console.error(`  - ${item}`);
  console.error('Merge origin/main site data first. A deliberate removal needs the owner\'s OK and --allow-removals.');
  process.exit(1);
}
