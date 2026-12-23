#!/usr/bin/env node
'use strict';
// Zero-dependency launcher: download official Coderation release, verify sha256, cache, exec.
const fs = require('fs');
const os = require('os');
const path = require('path');
const https = require('https');
const http = require('http');
const crypto = require('crypto');
const { spawnSync } = require('child_process');

const REPO = 'dwagwd/coderation';
const CHECK_EVERY_MS = 24 * 60 * 60 * 1000;
const MSG = {
  en: { fail: 'Coderation could not be downloaded or started', mac: 'Coderation on macOS ships as an app. Install it with:\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: 'Unsupported platform', sha: 'Checksum mismatch, refusing to run the download', dl: 'Downloading Coderation' },
  'zh-Hant': { fail: '無法下載或啟動 Coderation', mac: 'macOS 版 Coderation 以 App 形式提供，請安裝：\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: '不支援的平台', sha: '校驗碼不符，拒絕執行下載內容', dl: '正在下載 Coderation' },
  'zh-Hans': { fail: '无法下载或启动 Coderation', mac: 'macOS 版 Coderation 以 App 形式提供，请安装：\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: '不支持的平台', sha: '校验码不符，拒绝运行下载内容', dl: '正在下载 Coderation' },
  ja: { fail: 'Coderation をダウンロードまたは起動できません', mac: 'macOS 版 Coderation はアプリとして提供されます。次でインストールしてください:\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: '未対応のプラットフォーム', sha: 'チェックサム不一致のため実行しません', dl: 'Coderation をダウンロード中' },
  ko: { fail: 'Coderation을 다운로드하거나 시작할 수 없습니다', mac: 'macOS용 Coderation은 앱으로 제공됩니다. 다음으로 설치하세요:\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: '지원하지 않는 플랫폼', sha: '체크섬이 일치하지 않아 실행하지 않습니다', dl: 'Coderation 다운로드 중' },
  es: { fail: 'No se pudo descargar o iniciar Coderation', mac: 'Coderation para macOS se distribuye como app. Instálalo con:\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: 'Plataforma no compatible', sha: 'La suma de verificación no coincide; no se ejecuta la descarga', dl: 'Descargando Coderation' },
  fr: { fail: 'Impossible de télécharger ou de lancer Coderation', mac: 'Coderation pour macOS est fourni sous forme d\u2019app. Installez-le avec :\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: 'Plateforme non prise en charge', sha: 'Somme de contrôle invalide, exécution refusée', dl: 'Téléchargement de Coderation' },
  de: { fail: 'Coderation konnte nicht heruntergeladen oder gestartet werden', mac: 'Coderation für macOS wird als App ausgeliefert. Installation:\n  brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot', unsupported: 'Nicht unterstützte Plattform', sha: 'Prüfsumme stimmt nicht, Download wird nicht ausgeführt', dl: 'Coderation wird heruntergeladen' },
};

function pickLang(env) {
  let raw = (env.LC_ALL || env.LC_MESSAGES || env.LANG || '').toLowerCase();
  if (!raw) { try { raw = Intl.DateTimeFormat().resolvedOptions().locale.toLowerCase(); } catch (e) { raw = ''; } }
  if (raw.startsWith('zh')) return !/hans/.test(raw) && /tw|hk|mo|hant/.test(raw) ? 'zh-Hant' : 'zh-Hans';
  const two = raw.slice(0, 2);
  return MSG[two] ? two : 'en';
}

function assetFor(platform, arch) {
  if (platform === 'linux' && arch === 'x64') return { name: 'quotapilot-linux-x64.tar.gz', exe: 'quotapilot' };
  if (platform === 'linux' && arch === 'arm64') return { name: 'quotapilot-linux-arm64.tar.gz', exe: 'quotapilot' };
  if (platform === 'win32' && arch === 'x64') return { name: 'quotapilot-windows-x64.zip', exe: 'quotapilot.exe' };
  return null;
}

function cacheRoot(env) {
  if (env.QUOTAPILOT_NPX_CACHE) return env.QUOTAPILOT_NPX_CACHE;
  if (process.platform === 'win32') return path.join(env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local'), 'quotapilot-npx');
  return path.join(env.XDG_CACHE_HOME || path.join(os.homedir(), '.cache'), 'quotapilot-npx');
}

// Overrides below work only in the test suite, which sets QUOTAPILOT_NPX_TEST=1.
const testing = (env) => env.QUOTAPILOT_NPX_TEST === '1';
// A local server that stands in for github.com. Any other address is ignored.
function origin(env) {
  const t = (testing(env) && env.QUOTAPILOT_NPX_TEST_ORIGIN) || '';
  return /^http:\/\/127\.0\.0\.1:\d+$/.test(t) ? t : 'https://github.com';
}
function tagUrl(env, tag) { return `${origin(env)}/${REPO}/releases/download/${tag}`; }
function entryDir(env, base, asset) {
  const key = crypto.createHash('sha256').update(`${base}|${asset.name}`).digest('hex').slice(0, 12);
  return path.join(cacheRoot(env), key);
}

const MAX_ARCHIVE = 200 * 1024 * 1024, MAX_SUM = 4096, TIMEOUT_MS = 60000;
const LOOP = ['127.0.0.1', 'localhost', '[::1]'];
const GH_HOSTS = /^(github\.com|objects\.githubusercontent\.com|release-assets\.githubusercontent\.com)$/;
function allowedUrl(u, loopbackOk) {
  let x; try { x = new URL(u); } catch (e) { return false; }
  if (loopbackOk) return LOOP.includes(x.hostname) && x.protocol === 'http:';
  return x.protocol === 'https:' && GH_HOSTS.test(x.hostname);
}
function fetchBuf(url, limit, redirects = 5, loopbackOk = false) {
  return new Promise((resolve, reject) => {
    if (redirects === 5) { try { loopbackOk = testing(process.env) && LOOP.includes(new URL(url).hostname) && url.startsWith('http:'); } catch (e) {} }
    if (!allowedUrl(url, loopbackOk)) return reject(new Error('refusing non-HTTPS download URL'));
    const lib = url.startsWith('https:') ? https : http;
    const req = lib.get(url, { headers: { 'User-Agent': 'coderation-npx' }, timeout: TIMEOUT_MS }, (res) => {
      if ([301, 302, 303, 307, 308].includes(res.statusCode) && res.headers.location) {
        res.resume();
        if (redirects <= 0) return reject(new Error('too many redirects'));
        let next; try { next = new URL(res.headers.location, url).toString(); } catch (e) { return reject(new Error('bad redirect')); }
        return resolve(fetchBuf(next, limit, redirects - 1, loopbackOk));
      }
      if (res.statusCode !== 200) { res.resume(); return reject(new Error(`HTTP ${res.statusCode} for ${url}`)); }
      const chunks = []; let n = 0;
      res.on('data', (c) => { n += c.length; if (n > limit) { req.destroy(new Error('download too large')); return; } chunks.push(c); });
      res.on('end', () => resolve(Buffer.concat(chunks)));
      res.on('error', reject);
    });
    req.on('timeout', () => req.destroy(new Error('download timed out')));
    const wall = setTimeout(() => req.destroy(new Error('download deadline exceeded')), 5 * 60000); wall.unref();
    req.on('close', () => clearTimeout(wall));
    req.on('error', reject);
  });
}

function findFile(dir, name) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isSymbolicLink()) continue;
    if (e.isDirectory()) { const r = findFile(p, name); if (r) return r; }
    else if (e.isFile() && e.name === name) return p;
  }
  return null;
}

function run(exe, args) {
  const r = spawnSync(exe, args, { stdio: 'inherit' });
  if (r.error) { console.error(r.error.message); return 1; }
  return r.status === null ? 128 + (os.constants.signals[r.signal] || 0) : r.status;
}

function sha256File(f) { return crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex'); }
// One hash over every extracted file, so a changed or missing library is noticed too.
function sha256Tree(dir) {
  const all = [];
  const walk = (d, rel) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      if (e.isDirectory()) walk(path.join(d, e.name), `${rel}${e.name}/`);
      else all.push(`${rel}${e.name}\0${sha256File(path.join(d, e.name))}`);
    }
  };
  walk(dir, '');
  return crypto.createHash('sha256').update(all.sort().join('\n')).digest('hex');
}
function hasLink(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.isSymbolicLink()) return true;
    if (e.isDirectory() && hasLink(path.join(dir, e.name))) return true;
  }
  return false;
}
function tarCmd() {
  if (process.platform === 'win32') {
    const sys = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe');
    if (fs.existsSync(sys)) return sys;
    throw new Error('Windows System32 tar.exe not found');
  }
  return 'tar';
}

function validEntry(dir, asset) {
  try {
    const st = fs.lstatSync(dir);
    if (!st.isDirectory() || hasLink(dir)) return null;
    const exe = findFile(path.join(dir, 'x'), asset.exe);
    const marker = path.join(dir, '.verified');
    if (exe && fs.existsSync(marker) && fs.readFileSync(marker, 'utf8').trim() === sha256Tree(path.join(dir, 'x'))) return exe;
  } catch (e) { /* miss */ }
  return null;
}

// The newest release's tag, read from where releases/latest redirects to. Nothing is downloaded.
// A renamed repository redirects to its new address first, so a few steps are followed, on github.com only.
function latestTag(env, url = `${origin(env)}/${REPO}/releases/latest`, left = 5) {
  return new Promise((resolve, reject) => {
    if (!allowedUrl(url, origin(env).startsWith('http:'))) return reject(new Error('version check left github.com'));
    const lib = url.startsWith('https:') ? https : http;
    const req = lib.request(url, { method: 'HEAD', headers: { 'User-Agent': 'coderation-npx' }, timeout: 10000 }, (res) => {
      res.resume();
      let next = null;
      try { if (res.headers.location) next = new URL(res.headers.location, url).toString(); } catch (e) { /* no usable address */ }
      const hit = /\/releases\/tag\/(v\d+\.\d+\.\d+)$/.exec(next || '');
      if (hit) return resolve(hit[1]);
      if (next && left > 0) return resolve(latestTag(env, next, left - 1));
      reject(new Error(`cannot read the latest version (HTTP ${res.statusCode})`));
    });
    req.on('timeout', () => req.destroy(new Error('version check timed out')));
    req.on('error', reject);
    req.end();
  });
}

function readState(file) {
  try {
    const s = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (/^v\d+\.\d+\.\d+$/.test(s.tag) && Number.isFinite(s.checkedAt)) return s;
  } catch (e) { /* no state yet */ }
  return null;
}

function writeState(root, state) {
  try {
    const tmp = path.join(root, `.latest-${process.pid}`);
    fs.writeFileSync(tmp, JSON.stringify(state));
    fs.renameSync(tmp, path.join(root, 'latest.json'));
    return true;
  } catch (e) { return false; /* the next run checks again */ }
}

// Newest version, looked up at most once a day; offline or on a failed update the version already here keeps working.
async function ensureLatest(env, asset, m) {
  const root = cacheRoot(env);
  const file = path.join(root, 'latest.json');
  const old = readState(file);
  const oldBin = old && validEntry(entryDir(env, tagUrl(env, old.tag), asset), asset);
  const age = old ? Date.now() - old.checkedAt : -1;
  if (oldBin && age >= 0 && age < CHECK_EVERY_MS) return oldBin;
  let tag, bin;
  try {
    tag = await latestTag(env);
    bin = await ensureBinary(env, tagUrl(env, tag), asset, m);
  } catch (e) {
    if (!oldBin || e.message === m.sha) throw e;
    // Try again in an hour, not on every command.
    writeState(root, { ...old, checkedAt: Date.now() - CHECK_EVERY_MS + 60 * 60 * 1000 });
    return oldBin;
  }
  const changed = old && old.tag !== tag;
  const previous = changed ? old.tag : (old && old.previous) || null;
  // Keep the version before this one (it may still be running); drop the one before that.
  if (writeState(root, { tag, checkedAt: Date.now(), previous }) && changed
    && /^v\d+\.\d+\.\d+$/.test(old.previous || '') && ![tag, previous].includes(old.previous)) {
    try { fs.rmSync(entryDir(env, tagUrl(env, old.previous), asset), { recursive: true, force: true }); } catch (e) { /* in use */ }
  }
  return bin;
}

function binaryFor(env, asset, m) {
  if (env.QUOTAPILOT_NPX_BASE_URL) return ensureBinary(env, env.QUOTAPILOT_NPX_BASE_URL.replace(/\/+$/, ''), asset, m);
  const v = env.QUOTAPILOT_NPX_VERSION;
  if (!v) return ensureLatest(env, asset, m);
  if (!/^v?\d+\.\d+\.\d+$/.test(v)) throw new Error('QUOTAPILOT_NPX_VERSION must look like 0.11.2');
  return ensureBinary(env, tagUrl(env, `v${v.replace(/^v/, '')}`), asset, m);
}

async function ensureBinary(env, base, asset, m) {
  const root = cacheRoot(env);
  const dir = entryDir(env, base, asset);
  const key = path.basename(dir);
  const hit = validEntry(dir, asset);
  if (hit) return hit;
  const url = `${base}/${asset.name}`;
  console.error(`${m.dl} (${asset.name})...`);
  const [data, sumText] = await Promise.all([fetchBuf(url, MAX_ARCHIVE), fetchBuf(`${url}.sha256`, MAX_SUM)]);
  const expected = sumText.toString('utf8').trim().split(/\s+/)[0].toLowerCase();
  const actual = crypto.createHash('sha256').update(data).digest('hex');
  if (!/^[0-9a-f]{64}$/.test(expected) || expected !== actual) throw new Error(m.sha);
  fs.mkdirSync(root, { recursive: true, mode: 0o700 });
  for (const n of fs.readdirSync(root)) { // left behind by an interrupted run
    const p = path.join(root, n);
    try { if (/^\.(stage|pub)-/.test(n) && Date.now() - fs.statSync(p).mtimeMs > CHECK_EVERY_MS) fs.rmSync(p, { recursive: true, force: true }); } catch (e) { /* in use */ }
  }
  const tmp = fs.mkdtempSync(path.join(root, '.stage-'));
  try {
    const file = path.join(tmp, asset.name);
    fs.writeFileSync(file, data);
    const out = path.join(tmp, 'x');
    fs.mkdirSync(out);
    const t = spawnSync(tarCmd(), ['-xf', file, '-C', out], { stdio: 'inherit', env: { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot } });
    if (t.error) throw new Error(`cannot run tar: ${t.error.message}`);
    if (t.status !== 0) throw new Error('extract failed');
    if (hasLink(out)) throw new Error('archive contains links, refusing');
    const bin = findFile(out, asset.exe);
    if (!bin) throw new Error(`${asset.exe} not found in archive`);
    if (process.platform !== 'win32') fs.chmodSync(bin, 0o755);
    fs.writeFileSync(path.join(tmp, '.verified'), sha256Tree(out));
    fs.rmSync(file);
    const stage = path.join(root, `.pub-${process.pid}-${key}`);
    fs.renameSync(tmp, stage);
    try { fs.renameSync(stage, dir); }
    catch (e) {
      const ok = validEntry(dir, asset);
      if (ok) { fs.rmSync(stage, { recursive: true, force: true }); return ok; }
      try { fs.rmSync(dir, { recursive: true, force: true }); fs.renameSync(stage, dir); }
      catch (e2) { throw new Error(`cannot replace ${dir}, close the running copy and try again: ${e2.code || e2.message}`); }
    }
    return findFile(path.join(dir, 'x'), asset.exe);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

async function main() {
  const env = process.env;
  const args = process.argv.slice(2);
  const m = MSG[pickLang(env)];
  const platform = (testing(env) && env.QUOTAPILOT_NPX_PLATFORM) || process.platform;
  const arch = (testing(env) && env.QUOTAPILOT_NPX_ARCH) || process.arch;
  if (platform === 'darwin') {
    // Fixed places only: npx puts node_modules/.bin on PATH, and the npm package "quotapilot" is somebody else's.
    const app = 'Applications/QuotaPilot.app/Contents/Helpers/quotapilot', brew = 'opt/quotapilot/bin/quotapilot';
    const places = testing(env) && env.QUOTAPILOT_NPX_MAC_APP ? [env.QUOTAPILOT_NPX_MAC_APP]
      : [`/${app}`, path.join(os.homedir(), app), `/opt/homebrew/${brew}`, `/usr/local/${brew}`];
    const found = places.find((p) => fs.existsSync(p));
    if (found) return run(found, args);
    console.error(m.mac);
    return 1;
  }
  const asset = assetFor(platform, arch);
  if (!asset) { console.error(`${m.unsupported}: ${platform}/${arch}`); return 1; }
  const bin = await binaryFor(env, asset, m);
  return run(bin, args);
}

main().then((c) => process.exit(c), (e) => { const m = MSG[pickLang(process.env)]; console.error(`coderation: ${e.message === m.sha ? e.message : `${m.fail} (${e.message})`}`); process.exit(1); });
