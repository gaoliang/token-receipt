#!/usr/bin/env node
'use strict';

const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const https = require('node:https');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const chinese = Intl.DateTimeFormat().resolvedOptions().locale.startsWith('zh');
const text = (zh, en) => chinese ? zh : en;
const MAX_ZIP = 16 * 1024 * 1024;
const APP = 'Token Receipt.app';
const REGISTRY = 'https://registry.npmjs.org/';
const CDN = 'release-assets.githubusercontent.com';
const TOOL_ENV = { PATH: '/usr/bin:/bin:/usr/sbin:/sbin', LANG: 'en_US.UTF-8' };
const readJSON = file => JSON.parse(fs.readFileSync(file, 'utf8'));
const digest = data => crypto.createHash('sha256').update(data).digest('hex');
const positive = n => Number.isSafeInteger(n) && n > 0 && n <= 2147483647;

function version(s) {
  assert(typeof s === 'string' && s.length <= 32);
  const parts = s.split('.').map(Number);
  assert(parts.length === 3 && parts.every(n => n === 0 || positive(n)) && parts.join('.') === s, text('版本格式无效', 'Invalid version.'));
  return parts;
}

function compare(a, b) {
  const x = version(a), y = version(b);
  return x[0] - y[0] || x[1] - y[1] || x[2] - y[2];
}

function parse(args) {
  const flags = new Set(args);
  assert(flags.size === args.length && args.every(x => ['--help', '--build', '--binary', '--no-open'].includes(x)), text('参数重复或未知', 'Unknown or repeated option.'));
  assert(!(flags.has('--build') && flags.has('--binary')), text('不可同时指定 --build 与 --binary', 'Choose either --build or --binary.'));
  return {
    help: flags.has('--help'), noOpen: flags.has('--no-open'),
    requested: flags.has('--build') ? 'source' : flags.has('--binary') ? 'universal' : null
  };
}

function identity(config) {
  version(config.version);
  assert(positive(config.build) && config.minimumOS === '13.0');
  assert(/^[\w-]+\/[\w-][\w.-]*$/.test(config.repository));
  assert(/^@[a-z0-9_-]+\/token-receipt$/.test(config.package));
  assert(/^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$/.test(config.bundleID));
  const key = Buffer.from(config.publicKey, 'base64');
  assert(key.length === 32 && key.toString('base64') === config.publicKey);
  return config;
}

function verifyManifest(raw, sig, config) {
  identity(config);
  assert(raw.length <= 262144 && sig.length <= 1024);
  const encoded = sig.toString('utf8').replace(/\n$/, '');
  const bytes = Buffer.from(encoded, 'base64');
  assert(bytes.length === 64 && bytes.toString('base64') === encoded);
  const publicKey = crypto.createPublicKey({
    key: { kty: 'OKP', crv: 'Ed25519', x: Buffer.from(config.publicKey, 'base64').toString('base64url') },
    format: 'jwk'
  });
  assert(crypto.verify(null, raw, publicKey, bytes), text('清单签名无效', 'Invalid manifest signature.'));
  const manifest = JSON.parse(raw);
  for (const key of ['repository', 'package', 'bundleID', 'version', 'build', 'minimumOS']) {
    assert.equal(manifest[key], config[key], text('清单身份或版本不符', 'The manifest identity or version does not match.'));
  }
  assert(manifest.schema === 1 && manifest.tag === 'v' + config.version && manifest.channel === 'stable');
  assert(['source-only', 'universal-and-source'].includes(manifest.mode));
  assert.deepEqual(Object.keys(manifest.assets).sort(), manifest.mode === 'source-only' ? ['source'] : ['source', 'universal']);
  for (const [key, asset] of Object.entries(manifest.assets)) {
    assert.equal(asset.name, 'TokenReceipt-' + config.version + '-' + key + '.zip');
    assert(positive(asset.size) && asset.size <= MAX_ZIP && /^[\da-f]{64}$/.test(asset.sha256));
  }
  return manifest;
}

function allowed(url, hop = 0) {
  return hop <= 3 && url.protocol === 'https:' && !url.port && !url.username && !url.password && !url.hash &&
    (hop === 0 ? !url.search && url.hostname === 'github.com' : url.hostname === CDN);
}

// Redirects are validated before a new socket is opened. Never echo a signed URL.
function download(url, max, hop = 0, deadline = Date.now() + 60000) {
  assert(allowed(url, hop), text('拒绝未知更新地址', 'Unknown update URL.'));
  return new Promise((resolve, reject) => {
    const fail = () => reject(new Error(text('无法下载发行资产，请检查网络和版本', 'Download failed. Check the connection and release version.')));
    const req = https.get(url, { agent: false, timeout: 15000 }, res => {
      if ([301, 302, 303, 307, 308].includes(res.statusCode)) {
        res.resume();
        try {
          const dest = new URL(res.headers.location, url);
          resolve(download(dest, max, hop + 1, deadline));
        } catch { fail(); }
        return;
      }
      if (res.statusCode !== 200) { res.destroy(); fail(); return; }
      const chunks = [];
      let length = 0;
      res.on('data', chunk => {
        length += chunk.length;
        if (length > max) { req.destroy(); fail(); } else chunks.push(chunk);
      });
      res.once('end', () => resolve(Buffer.concat(chunks)));
      res.once('error', fail);
    });
    const timer = setTimeout(() => { req.destroy(); fail(); }, Math.max(1, deadline - Date.now()));
    req.on('close', () => clearTimeout(timer));
    req.on('timeout', () => { req.destroy(); fail(); });
    req.on('error', fail);
  });
}

function sourceFile(name) {
  return [
    'Package.swift', 'Info.plist', 'Release.json', 'LICENSE', 'Scripts/build-local.sh',
    'Sources/TokenReceipt/Assets/Stock.png', 'Sources/TokenReceipt/Assets/Help.txt',
    'Sources/TokenReceipt/Assets/Help.en.txt'
  ].includes(name) ||
    /^(Sources\/(TokenReceipt|ReleaseKit|ReceiptCore|Thermal|Localizations)|Tests\/ReceiptCoreTests)\/([a-zA-Z]+\/)*[\w-]+\.(swift|c|h)$/.test(name);
}

function inspectZip(data, channel) {
  assert(data.length <= MAX_ZIP && data.length >= 22);
  const u16 = i => data.readUInt16LE(i), u32 = i => data.readUInt32LE(i);
  const end = data.length - 22, seen = new Set();
  assert(u32(end) === 0x06054b50 && u32(end + 4) === 0 && u16(end + 20) === 0);
  const count = u16(end + 10), start = u32(end + 16);
  assert(count > 0 && count <= 2048 && u16(end + 8) === count && start + u32(end + 12) === end);
  let offset = start, total = 0;
  for (let i = 0; i < count; i++) {
    assert(u32(offset) === 0x02014b50);
    const length = u16(offset + 28), local = u32(offset + 42), mode = u16(offset + 40) & 0xf000;
    total += u32(offset + 24);
    assert(total <= 128 * 1024 * 1024 && length > 0 && length <= 512 && local + 30 <= start);
    assert(u32(local) === 0x04034b50 && u16(local + 26) === length && !(u16(offset + 8) & 1));
    assert([0, 8].includes(u16(offset + 10)) && u16(local + 8) === u16(offset + 10));
    assert(local + 30 + length + u16(local + 28) + u32(offset + 20) <= start);
    const bytes = data.subarray(offset + 46, offset + 46 + length);
    assert(bytes.equals(data.subarray(local + 30, local + 30 + length)));
    const original = bytes.toString('latin1'), directory = original.endsWith('/');
    const name = directory ? original.slice(0, -1) : original;
    assert(!mode || mode === (directory ? 0x4000 : 0x8000));
    assert(!/[^a-zA-Z0-9_./ -]/.test(name) && name.split('/').every(x => x && x !== '.' && x !== '..'));
    assert(!seen.has(name.toLowerCase()));
    seen.add(name.toLowerCase());
    if (channel === 'source') assert(!directory && sourceFile(name), text('不支持的源码文件', 'Unsupported file in the source archive.'));
    else assert(name === APP || name === APP + '/Contents' || name.startsWith(APP + '/Contents/'));
    offset += 46 + length + u16(offset + 30) + u16(offset + 32);
  }
  assert.equal(offset, end);
}

function verifyAsset(data, asset, channel) {
  assert(data.length === asset.size && digest(data) === asset.sha256, text('安装包校验失败', 'Installer verification failed.'));
  inspectZip(data, channel);
}

function run(binary, args, home, timeout = 30000) {
  return execFileSync(binary, args, {
    env: { ...TOOL_ENV, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home + '/' },
    cwd: home, timeout, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 16 * 1024 * 1024
  }).trim();
}

function checkTree(dir) {
  assert(fs.lstatSync(dir).isDirectory());
  for (const file of fs.readdirSync(dir, { withFileTypes: true })) {
    if (file.isDirectory()) checkTree(path.join(dir, file.name));
    else assert(file.isFile());
  }
}

function sameIdentity(metadata, config) {
  identity(metadata);
  for (const field of ['repository', 'package', 'bundleID', 'teamID', 'publicKey', 'minimumOS']) {
    assert.equal(metadata[field], config[field], text('更新公钥或发行身份不符', 'The update key or release identity does not match.'));
  }
}

function verifyApp(app, config, home) {
  checkTree(app);
  const contents = path.join(app, 'Contents'), resources = path.join(contents, 'Resources');
  const metadata = readJSON(path.join(resources, 'Release.json'));
  sameIdentity(metadata, config);
  assert.equal(fs.readFileSync(path.join(resources, 'UpdateKey.txt'), 'utf8'), config.publicKey + '\n');
  const info = JSON.parse(run('/usr/bin/plutil', ['-convert', 'json', '-o', '-', path.join(contents, 'Info.plist')], home));
  assert(info.CFBundleIdentifier === config.bundleID && info.CFBundleExecutable === 'TokenReceipt' && info.CFBundlePackageType === 'APPL');
  assert(info.CFBundleShortVersionString === metadata.version && info.CFBundleVersion === String(metadata.build));
  assert(info.LSMinimumSystemVersion === config.minimumOS);
  const marker = path.join(resources, 'SourceBuild.txt'), source = fs.existsSync(marker);
  const executable = path.join(contents, 'MacOS', 'TokenReceipt');
  fs.accessSync(executable, fs.constants.X_OK);
  const head = fs.readFileSync(executable);
  run('/usr/bin/codesign', ['--verify', '--deep', '--strict', '--all-architectures', app], home);
  if (source) {
    assert.equal(fs.readFileSync(marker, 'utf8'), '1\n');
    assert(head.readUInt32LE(0) === 0xfeedfacf && head.readUInt32LE(4) === (process.arch === 'arm64' ? 0x100000c : 0x1000007));
  } else {
    assert(head.readUInt32BE(0) === 0xcafebabe && head.readUInt32BE(4) === 2);
    assert.deepEqual([head.readUInt32BE(8), head.readUInt32BE(28)].sort(), [0x1000007, 0x100000c]);
    assert(/^[A-Z0-9]{10}$/.test(config.teamID));
    const requirement = 'anchor apple generic and certificate leaf[subject.OU] = "' + config.teamID +
      '" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists';
    run('/usr/bin/codesign', ['--verify', '-R=' + requirement, app], home);
    run('/usr/sbin/spctl', ['--assess', '--type', 'execute', app], home);
  }
  return { ...metadata, channel: source ? 'source' : 'universal', executable };
}

function choose(manifest, old, requested) {
  const channel = requested || old?.channel || (manifest.mode === 'source-only' ? 'source' : 'universal');
  assert(manifest.assets[channel], text('此版本没有指定渠道，未更改当前安装', 'The requested channel is unavailable. The current app is unchanged.'));
  if (old) {
    const delta = compare(manifest.version, old.version);
    assert(delta >= 0 && (delta ? manifest.build > old.build : manifest.build === old.build), text('拒绝降级', 'Downgrade refused.'));
    if (!delta && old.channel === channel) return null;
  }
  return channel;
}

async function stage(config, get, dir, old, requested) {
  const base = 'https://github.com/' + config.repository + '/releases/download/v' + config.version + '/';
  const raw = await get(new URL(base + 'manifest.json'), 262144);
  const signature = await get(new URL(base + 'manifest.json.sig'), 1024);
  const manifest = verifyManifest(raw, signature, config);
  const channel = choose(manifest, old, requested);
  if (!channel) return null;
  const asset = manifest.assets[channel], zip = path.join(dir, 'payload.zip'), tree = path.join(dir, 'tree');
  const data = await get(new URL(base + asset.name), asset.size);
  verifyAsset(data, asset, channel);
  fs.writeFileSync(zip, data, { flag: 'wx', mode: 0o600 });
  run('/usr/bin/ditto', ['-x', '-k', zip, tree], dir);
  checkTree(tree);
  if (channel === 'source') {
    const metadata = readJSON(path.join(tree, 'Release.json'));
    sameIdentity(metadata, config);
    assert(metadata.version === config.version && metadata.build === config.build);
    console.log(text('正在本机编译源码，需要 Swift 5.9+ 和 macOS 命令行工具。', 'Building locally. Swift 5.9+ and the macOS command line tools are required.'));
    run('/usr/bin/xcrun', ['--find', 'swift'], dir);
    run('/bin/bash', [path.join(tree, 'Scripts', 'build-local.sh'), 'source', tree], dir, 600000);
  }
  const next = verifyApp(path.join(tree, APP), config, dir);
  assert(next.version === config.version && next.build === config.build && next.channel === channel);
  return next;
}

async function main(args) {
  const options = parse(args);
  if (options.help) {
    return console.log('token-receipt [--build | --binary] [--no-open]\nmacOS 13+ · Node.js 24.x\n' +
      text('默认使用现有渠道。首次从源码安装需要 Swift 5.9+ 和命令行工具。',
        'Keeps your current channel. Source installs require Swift 5.9+ and the command line tools.'));
  }
  assert(process.platform === 'darwin' && parseInt(os.release(), 10) >= 22 && ['arm64', 'x64'].includes(process.arch),
    text('需要 macOS 13 或更高版本。', 'macOS 13 or later is required.'));
  assert(+process.versions.node.split('.')[0] === 24, text('请使用 Node 24.x', 'Use Node.js 24.x.'));
  const pkg = readJSON(path.join(__dirname, 'package.json'));
  const config = identity({ ...pkg.receipt, version: pkg.version, package: pkg.name,
    publicKey: fs.readFileSync(path.join(__dirname, 'UpdateKey.txt'), 'utf8').trim() });
  const target = path.join(os.homedir(), 'Applications', APP);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'token-receipt-'));
  fs.chmodSync(dir, 0o700);
  try {
    const old = fs.lstatSync(target, { throwIfNoEntry: false }) ? verifyApp(target, config, dir) : null;
    const next = await stage(config, download, dir, old, options.requested);
    if (!next) return console.log(text('已安装相同版本。', 'This version is already installed.'));
    const argv = ['--install-verified'];
    if (options.noOpen) argv.push('--no-open');
    if (options.requested) argv.push('--switch-channel');
    execFileSync(next.executable, argv, { env: { ...TOOL_ENV, HOME: os.homedir() }, stdio: 'inherit' });
    console.log(options.noOpen
      ? text('安装与校验完成，未启动。', 'Installed and verified. The app was left closed.')
      : text('已安装并启动 Token 小票。', 'Installed and opened Token Receipt.'));
  } finally {
    fs.rmSync(dir, { force: true, recursive: true });
  }
}

module.exports = { parse, compare, identity, version, verifyManifest, verifyAsset, inspectZip, allowed, choose,
  stage, download, sourceFile, digest, REGISTRY, MAX_ZIP };
if (require.main === module) main(process.argv.slice(2)).catch(error => {
  console.error(error.code === 'ERR_ASSERTION' && error.generatedMessage
    ? text('安装校验失败。请检查参数、渠道和发行配置。', 'Installation failed. Check the options, channel and release settings.')
    : error.message);
  process.exitCode = 1;
});
