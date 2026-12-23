#!/usr/bin/env node
'use strict';
// Repeatable verification for the npx launcher. Run: node packaging/npm/test/verify.js
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { spawnSync, spawn } = require('child_process');

const BIN = path.join(__dirname, '..', 'bin', 'coderation.js');
const work = fs.mkdtempSync(path.join(os.tmpdir(), 'qp-npx-test-'));
let pass = 0, fail = 0;
const check = (name, ok, detail = '') => { (ok ? pass++ : fail++); console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${ok ? '' : '  -> ' + detail}`); };

// fake release: tar.gz with a shell script "quotapilot" + LICENSE
const stage = path.join(work, 'stage'); fs.mkdirSync(stage);
fs.writeFileSync(path.join(stage, 'quotapilot'), '#!/bin/sh\necho "args:$*"\nexit ${QP_EXIT:-0}\n', { mode: 0o755 });
fs.writeFileSync(path.join(stage, 'LICENSE'), 'MIT\n');
const good = path.join(work, 'quotapilot-linux-x64.tar.gz');
spawnSync('tar', ['-czf', good, '-C', stage, 'quotapilot', 'LICENSE']);
const goodBuf = fs.readFileSync(good);
const goodSum = crypto.createHash('sha256').update(goodBuf).digest('hex');

let hits = 0; let mode = 'good'; let latest = 'v1.0.0'; let moved = false; const seen = [];
const server = http.createServer((req, res) => {
  hits++;
  if (req.url.endsWith('/releases/latest')) {
    if (latest === 'loop') { res.statusCode = 302; res.setHeader('Location', req.url); return res.end(); }
    if (moved && !req.url.startsWith('/new/')) { res.statusCode = 301; res.setHeader('Location', '/new/name/releases/latest'); return res.end(); }
    if (latest === 'down') { res.statusCode = 503; return res.end(); }
    res.statusCode = 302; res.setHeader('Location', `/dwagwd/coderation/releases/tag/${latest}`); return res.end();
  }
  if (req.url.includes('/releases/download/')) seen.push(req.url);
  if (req.url.endsWith('.tar.gz')) return res.end(goodBuf);
  if (req.url.endsWith('.sha256')) return res.end(`${mode === 'good' ? goodSum : 'f'.repeat(64)}  quotapilot-linux-x64.tar.gz\n`);
  res.statusCode = 404; res.end();
});

function qp(args, env = {}) {
  return new Promise((resolve) => {
    const p = spawn(process.execPath, [BIN, ...args], { env: { ...process.env, ...env }, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '', err = '';
    p.stdout.on('data', (d) => out += d); p.stderr.on('data', (d) => err += d);
    p.on('close', (code) => resolve({ code, out, err }));
  });
}

server.listen(0, '127.0.0.1', async () => {
  const base = `http://127.0.0.1:${server.address().port}`;
  const cache = path.join(work, 'cache');
  const env = { QUOTAPILOT_NPX_BASE_URL: base, QUOTAPILOT_NPX_CACHE: cache, QUOTAPILOT_NPX_PLATFORM: 'linux', QUOTAPILOT_NPX_ARCH: 'x64', LANG: 'en_US.UTF-8', LC_ALL: '', QUOTAPILOT_NPX_TEST: '1' };

  let r = await qp(['status', '--json'], { ...env, QP_EXIT: '7' });
  check('A1 download+verify+run passes args', r.out.includes('args:status --json'), JSON.stringify(r));
  check('A2 exit code passthrough (7)', r.code === 7, `code=${r.code}`);
  const afterFirst = hits;
  r = await qp(['version'], env);
  check('A3 cache hit makes no network requests', hits === afterFirst && r.out.includes('args:version'), `hits ${afterFirst}->${hits}`);

  mode = 'bad';
  const cache2 = path.join(work, 'cache2');
  r = await qp(['x'], { ...env, QUOTAPILOT_NPX_CACHE: cache2 });
  check('B1 checksum mismatch refuses to run (exit 1)', r.code === 1 && !r.out.includes('args:'), JSON.stringify(r));
  check('B2 mismatch leaves nothing cached', !fs.existsSync(cache2) || fs.readdirSync(cache2).length === 0);
  mode = 'good';

  r = await qp(['x'], { ...env, QUOTAPILOT_NPX_PLATFORM: 'freebsd' });
  check('C1 unsupported platform exits 1 with message', r.code === 1 && /freebsd/.test(r.err), r.err);

  const mac = { ...env, QUOTAPILOT_NPX_PLATFORM: 'darwin', QUOTAPILOT_NPX_MAC_APP: path.join(work, 'nope'), PATH: '/usr/bin:/bin' };
  r = await qp(['x'], mac);
  check('D1 macOS without CLI prints brew guidance, exit 1', r.code === 1 && r.err.includes('brew install dwagwd/quotapilot/quotapilot') && !r.err.includes('--cask'), r.err);
  const fakeApp = path.join(work, 'fakeapp'); fs.copyFileSync(path.join(stage, 'quotapilot'), fakeApp); fs.chmodSync(fakeApp, 0o755);
  r = await qp(['hello'], { ...mac, QUOTAPILOT_NPX_MAC_APP: fakeApp });
  check('D2 macOS uses installed app CLI', r.out.includes('args:hello') && r.code === 0, JSON.stringify(r));

  // F: cache tamper, non-HTTPS refusal
  const tcache = path.join(work, 'tamper'); const tenv = { ...env, QUOTAPILOT_NPX_CACHE: tcache };
  r = await qp(['one'], tenv);
  check('G1 first run installs and runs', r.code === 0 && r.out.includes('args:one'), JSON.stringify(r));
  const cachedExe = (function f(d){ for (const e of fs.readdirSync(d,{withFileTypes:true})) { const q=path.join(d,e.name); if (e.isDirectory()) { const x=f(q); if (x) return x; } else if (e.name==='quotapilot') return q; } return null; })(tcache);
  fs.writeFileSync(cachedExe, '#!/bin/sh\necho TAMPERED\n');
  r = await qp(['two'], tenv);
  check('G2 tampered cache entry is not executed', !r.out.includes('TAMPERED') && r.out.includes('args:two'), JSON.stringify(r));
  r = await qp(['x'], { ...env, QUOTAPILOT_NPX_BASE_URL: 'http://example.invalid/x', QUOTAPILOT_NPX_CACHE: path.join(work, 'c-http') });
  check('G3 non-loopback HTTP refused', r.code === 1 && /non-HTTPS/.test(r.err), r.err);

  r = await qp(['x'], { ...env, QUOTAPILOT_NPX_BASE_URL: 'http://127.0.0.1:1/none', QUOTAPILOT_NPX_CACHE: path.join(work, 'c-fail'), LANG: 'ja_JP.UTF-8' });
  check('H1 generic failure is localized (ja)', r.code === 1 && r.err.includes('起動できません'), r.err);

  // U: following the newest release
  const ucache = path.join(work, 'latest'); const state = path.join(ucache, 'latest.json');
  const uenv = { ...env, QUOTAPILOT_NPX_BASE_URL: '', QUOTAPILOT_NPX_TEST_ORIGIN: base, QUOTAPILOT_NPX_CACHE: ucache };
  const dirs = () => fs.readdirSync(ucache).filter((n) => /^[0-9a-f]{12}$/.test(n)).length;
  const expire = () => { const s = JSON.parse(fs.readFileSync(state, 'utf8')); s.checkedAt -= 25 * 3600 * 1000; fs.writeFileSync(state, JSON.stringify(s)); };
  r = await qp(['a'], uenv);
  check('U1 first run gets the tag the latest release points to', r.out.includes('args:a') && seen.some((u) => u.includes('/dwagwd/coderation/releases/download/v1.0.0/quotapilot-linux-x64.tar.gz')), JSON.stringify([r, seen]));
  latest = 'v1.0.1'; let before = hits;
  r = await qp(['b'], uenv);
  check('U2 no network again within a day', r.out.includes('args:b') && hits === before, `hits ${before}->${hits}`);
  expire(); r = await qp(['c'], uenv);
  check('U3 after a day the new release is fetched', r.out.includes('args:c') && seen.some((u) => u.includes('/v1.0.1/')) && dirs() === 2, JSON.stringify([r, seen]));
  expire(); latest = 'down'; r = await qp(['d'], uenv);
  check('U4 failed check keeps the version already here', r.code === 0 && r.out.includes('args:d'), JSON.stringify(r));
  before = hits; r = await qp(['d2'], uenv);
  check('U9 a failed check is not repeated on the next command', r.out.includes('args:d2') && hits === before, `hits ${before}->${hits}`);
  expire(); latest = 'v1.0.2'; mode = 'bad'; r = await qp(['e'], uenv);
  check('U5 a bad checksum on an update runs nothing', r.code === 1 && !r.out.includes('args:'), JSON.stringify(r));
  mode = 'good'; r = await qp(['f'], uenv);
  check('U6 only the newest and the one before stay', r.out.includes('args:f') && dirs() === 2, `dirs ${dirs()}`);
  r = await qp(['g'], { ...uenv, QUOTAPILOT_NPX_VERSION: '1.0.9' });
  check('U7 a chosen version is used as given', r.out.includes('args:g') && seen.some((u) => u.includes('/v1.0.9/')), JSON.stringify(r));
  r = await qp(['h'], { ...uenv, QUOTAPILOT_NPX_VERSION: '../../x' });
  check('U8 a malformed version is refused', r.code === 1 && !r.out.includes('args:'), JSON.stringify(r));

  expire(); moved = true; latest = 'v1.0.3'; r = await qp(['i'], uenv);
  check('U10 a renamed repository is followed to the tag', r.out.includes('args:i') && seen.some((u) => u.includes('/v1.0.3/')), JSON.stringify(r));
  latest = 'loop'; r = await qp(['j'], { ...uenv, QUOTAPILOT_NPX_CACHE: path.join(work, 'loop') });
  check('U11 endless redirects stop with an error', r.code === 1 && /latest version/.test(r.err), r.err);
  moved = false; latest = 'v1.0.3';

  // S: safety
  const nm = path.join(work, 'node_modules', '.bin'); fs.mkdirSync(nm, { recursive: true });
  fs.writeFileSync(path.join(nm, 'quotapilot'), '#!/bin/sh\necho stranger\n', { mode: 0o755 });
  r = await qp(['x'], { ...mac, PATH: `${nm}:/usr/bin:/bin` });
  check('S1 macOS never runs a quotapilot found on PATH', !r.out.includes('stranger') && r.code === 1, JSON.stringify(r));
  const dcache = path.join(work, 'dll'); await qp(['x'], { ...env, QUOTAPILOT_NPX_CACHE: dcache });
  const entry = fs.readdirSync(dcache).find((n) => /^[0-9a-f]{12}$/.test(n));
  fs.appendFileSync(path.join(dcache, entry, 'x', 'LICENSE'), 'x'); before = hits;
  r = await qp(['k'], { ...env, QUOTAPILOT_NPX_CACHE: dcache });
  check('S2 any changed file in the cache is replaced', r.out.includes('args:k') && hits > before, `hits ${before}->${hits}`);
  r = await qp(['x'], { ...env, QUOTAPILOT_NPX_TEST: '', QUOTAPILOT_NPX_CACHE: path.join(work, 'notest'), QUOTAPILOT_NPX_VERSION: 'bad', QUOTAPILOT_NPX_PLATFORM: 'freebsd', QUOTAPILOT_NPX_MAC_APP: fakeApp });
  check('S3 test overrides do nothing without the test switch', !r.out.includes('args:') && !/freebsd/.test(r.err), JSON.stringify(r));
  const killer = path.join(work, 'killer'); fs.writeFileSync(killer, '#!/bin/sh\nkill -TERM $$\n', { mode: 0o755 });
  r = await qp([], { ...mac, QUOTAPILOT_NPX_MAC_APP: killer });
  check('S4 death by signal gives 128 + signal', r.code === 143, `code=${r.code}`);
  const old = path.join(dcache, '.stage-old'); fs.mkdirSync(old); fs.utimesSync(old, 1, 1); fs.rmSync(path.join(dcache, entry), { recursive: true });
  await qp(['x'], { ...env, QUOTAPILOT_NPX_CACHE: dcache });
  check('S5 leftovers of an interrupted run are removed', !fs.existsSync(old));

  for (const [loc, needle] of [['zh_TW.UTF-8', '校驗碼'], ['ja_JP.UTF-8', 'チェックサム'], ['de_DE.UTF-8', 'Prüfsumme']]) {
    mode = 'bad';
    r = await qp(['x'], { ...env, QUOTAPILOT_NPX_CACHE: path.join(work, 'c-' + loc), LANG: loc });
    check(`E ${loc} localized error`, r.err.includes(needle), r.err);
    mode = 'good';
  }

  const pkg = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'package.json'), 'utf8'));
  check('F1 zero dependencies', !pkg.dependencies && !pkg.devDependencies && !pkg.scripts?.postinstall && !pkg.scripts?.install);
  const pack = spawnSync('npm', ['pack', '--dry-run', '--json'], { cwd: path.join(__dirname, '..'), encoding: 'utf8' });
  let files = [];
  try { files = JSON.parse(pack.stdout)[0].files.map((f) => f.path).sort(); } catch (e) { /* reported below */ }
  check('F2 npm pack contains only bin/README/LICENSE/package.json', JSON.stringify(files) === JSON.stringify(['LICENSE', 'README.md', 'bin/coderation.js', 'package.json']), JSON.stringify(files) + pack.stderr.slice(0, 200));

  server.close(); fs.rmSync(work, { recursive: true, force: true });
  console.log(`\n${pass} passed, ${fail} failed`);
  process.exit(fail ? 1 : 0);
});
