#!/usr/bin/env node
'use strict';

const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');

const chinese = Intl.DateTimeFormat().resolvedOptions().locale.startsWith('zh');
const text = (zh, en) => chinese ? zh : en;
const MAX_ZIP = 16 * 1024 * 1024;
const MAX_MANIFEST = 256 * 1024;
const MAX_SIGNATURE = 1024;
const APP = 'Token Receipt.app';
const REGISTRY = 'https://registry.npmjs.org/';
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
  assert(config.teamID === '' || (typeof config.teamID === 'string' && /^[A-Z0-9]{10}$/.test(config.teamID)));
  const key = Buffer.from(config.publicKey, 'base64');
  assert(key.length === 32 && key.toString('base64') === config.publicKey);
  return config;
}

function verifyManifest(raw, sig, config) {
  identity(config);
  assert(raw.length <= MAX_MANIFEST && sig.length <= MAX_SIGNATURE);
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
  // A missing field keeps the original Developer ID requirement. An ad-hoc
  // binary must be explicitly authorized by the signed manifest and the app.
  const adHoc = manifest.mode === 'universal-and-source' && config.teamID === '';
  assert.equal(manifest.universalSigning, adHoc ? 'adhoc' : undefined,
    text('通用版签名类型与发行配置不符。', 'The universal signing policy does not match the release.'));
  for (const [key, asset] of Object.entries(manifest.assets)) {
    assert.equal(asset.name, 'TokenReceipt-' + config.version + '-' + key + '.zip');
    assert(positive(asset.size) && asset.size <= MAX_ZIP && /^[\da-f]{64}$/.test(asset.sha256));
  }
  return manifest;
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

function bundledFiles(manifest) {
  return ['manifest.json', 'manifest.json.sig', ...Object.values(manifest.assets).map(asset => asset.name)];
}

function readFile(dir, name, limit) {
  const file = path.join(dir, name);
  const entry = fs.lstatSync(file, { throwIfNoEntry: false });
  assert(entry?.isFile() && entry.size > 0 && entry.size <= limit,
    text('缺少安装文件或文件无效，请重新安装 npm 包。', 'Missing or invalid installer file. Reinstall the npm package.'));
  return fs.readFileSync(file);
}

// Validate every bundled channel before choosing one. A damaged installation
// must fail closed even when the other ZIP is intact or the app is up to date.
function readBundle(dir, config) {
  const raw = readFile(dir, 'manifest.json', MAX_MANIFEST);
  const sig = readFile(dir, 'manifest.json.sig', MAX_SIGNATURE);
  const manifest = verifyManifest(raw, sig, config);
  const payloads = {};
  for (const [channel, asset] of Object.entries(manifest.assets)) {
    const bytes = readFile(dir, asset.name, asset.size);
    verifyAsset(bytes, asset, channel);
    payloads[channel] = bytes;
  }
  return { manifest, payloads };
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

function verifyUniversal(app, config, home) {
  if (config.teamID) {
    const requirement = 'anchor apple generic and certificate leaf[subject.OU] = "' + config.teamID +
      '" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists';
    run('/usr/bin/codesign', ['--verify', '--all-architectures', '-R=' + requirement, app], home);
    run('/usr/sbin/spctl', ['--assess', '--type', 'execute', app], home);
    return;
  }
  for (const arch of ['arm64', 'x86_64']) {
    const result = spawnSync('/usr/bin/codesign', ['-dvv', '--arch', arch, app], {
      env: { ...TOOL_ENV, HOME: home }, cwd: home, timeout: 30000, encoding: 'utf8'
    });
    assert(result.status === 0 && /^Signature=adhoc$/m.test(result.stderr) &&
      /^TeamIdentifier=not set$/m.test(result.stderr),
      text('通用版的临时签名无效。', 'Invalid ad-hoc signature on the universal app.'));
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
  const { source, legacySource, automaticSource } = sourceMarkers(resources);
  const executable = path.join(contents, 'MacOS', 'TokenReceipt');
  fs.accessSync(executable, fs.constants.X_OK);
  const head = fs.readFileSync(executable);
  run('/usr/bin/codesign', ['--verify', '--deep', '--strict', '--all-architectures', app], home);
  if (source) {
    assert(head.readUInt32LE(0) === 0xfeedfacf && head.readUInt32LE(4) === (process.arch === 'arm64' ? 0x100000c : 0x1000007));
  } else {
    assert(head.readUInt32BE(0) === 0xcafebabe && head.readUInt32BE(4) === 2);
    assert.deepEqual([head.readUInt32BE(8), head.readUInt32BE(28)].sort(), [0x1000007, 0x100000c]);
    verifyUniversal(app, config, home);
  }
  return { ...metadata, channel: source ? 'source' : 'universal', legacySource, automaticSource, executable };
}

function sourceMarkers(resources) {
  const marked = name => {
    const file = path.join(resources, name);
    if (!fs.existsSync(file)) return false;
    assert.equal(fs.readFileSync(file, 'utf8'), '1\n');
    return true;
  };
  const source = marked('SourceBuild.txt');
  const legacySource = marked('LegacySource.txt');
  const automaticSource = marked('AutomaticSource.txt');
  assert(!legacySource || source);
  assert(!automaticSource || (source && !legacySource));
  return { source, legacySource, automaticSource };
}

function markedSource(app) {
  return app?.channel === 'source' && (app.legacySource || app.automaticSource);
}

function pinnedSource(old) {
  // The first two releases offered no choice, even on an unmarked source app.
  return old?.channel === 'source' && !markedSource(old) && !['0.0.1', '0.0.2'].includes(old.version);
}

function choose(manifest, old, requested) {
  const preferred = manifest.assets.universal && !pinnedSource(old) ? 'universal' : 'source';
  const channel = requested || preferred;
  assert(manifest.assets[channel], text('此版本没有指定渠道，未更改当前安装', 'The requested channel is unavailable. The current app is unchanged.'));
  if (old) {
    const delta = compare(manifest.version, old.version);
    assert(delta >= 0 && (delta ? manifest.build > old.build : manifest.build === old.build), text('拒绝降级', 'Downgrade refused.'));
    // A working automatic source install retries the binary on the next release.
    if (!delta && !requested && old.automaticSource) return null;
    const pin = requested === 'source' && markedSource(old);
    if (!delta && old.channel === channel && !pin) return null;
  }
  return channel;
}

function compileSource(tree, dir, mode, execute = run) {
  try {
    execute('/usr/bin/xcrun', ['--find', 'swift'], dir);
  } catch (error) {
    if (error.code && error.code !== 'ENOENT') throw error;
    throw new Error(text(
      '未找到 Swift。请安装带有 Swift 5.9 或更高版本的 Xcode 命令行工具（xcode-select --install），再重试。',
      'Swift was not found. Install the Xcode Command Line Tools with Swift 5.9 or later (xcode-select --install), then retry.'));
  }
  try {
    execute('/bin/bash', [path.join(tree, 'Scripts', 'build-local.sh'), mode, tree], dir, 600000);
  } catch {
    throw new Error(text(
      '源码编译失败。请检查 Swift 版本（需 5.9 或更高版本）与可用磁盘空间，再重试。',
      'Source build failed. Check your Swift version (5.9 or later) and available disk space, then retry.'));
  }
}

function prepare(config, payloads, root, mode) {
  // Never reuse an extracted tree across the binary and source attempts.
  const dir = fs.mkdtempSync(path.join(root, 'candidate-'));
  const channel = mode === 'universal' ? 'universal' : 'source';
  const zip = path.join(dir, 'payload.zip'), tree = path.join(dir, 'tree');
  fs.writeFileSync(zip, payloads[channel], { flag: 'wx', mode: 0o600 });
  run('/usr/bin/ditto', ['-x', '-k', zip, tree], dir);
  checkTree(tree);
  if (channel === 'source') {
    const metadata = readJSON(path.join(tree, 'Release.json'));
    sameIdentity(metadata, config);
    assert(metadata.version === config.version && metadata.build === config.build);
    console.log(mode === 'source-fallback'
      ? text('通用版不可用，将尝试本机编译。', 'The universal app is unavailable. Trying a local build.')
      : text('正在从已验证的内置源码编译。', 'Building the verified, bundled source.'));
    compileSource(tree, dir, mode);
  }
  const next = verifyApp(path.join(tree, APP), config, dir);
  assert(next.version === config.version && next.build === config.build && next.channel === channel);
  assert(!next.legacySource && next.automaticSource === (mode === 'source-fallback'),
    text('安装包的来源标记异常。', 'Unexpected app build markers.'));
  return next;
}

function stage(config, packageDir, dir, old, requested) {
  const { manifest, payloads } = readBundle(packageDir, config);
  return prepareInstall(config, manifest, old, requested, mode => prepare(config, payloads, dir, mode));
}

function prepareInstall(config, manifest, old, requested, build) {
  const channel = choose(manifest, old, requested);
  if (!channel) return null;
  const sourceMode = requested === 'source' || pinnedSource(old) ? 'source-pinned' : 'source-fallback';
  const next = build(channel === 'universal' ? 'universal' : sourceMode);
  const automatic = !requested && channel === 'universal' && config.teamID === '' &&
    manifest.universalSigning === 'adhoc' && manifest.assets.source;
  return { ...next, fallback: automatic ? () => build('source-fallback') : null };
}

function installerArguments(options, old, next) {
  const argv = ['--install-verified'];
  if (options.noOpen) argv.push('--no-open');
  const pin = options.requested === 'source' && markedSource(old) && next.channel === 'source' &&
    !markedSource(next) && old.version === next.version && old.build === next.build;
  if (old && (old.channel !== next.channel || pin)) argv.push('--switch-channel');
  return argv;
}

// Darwin can return Mach-O errors that libuv exposes only as negative errno.
const executableErrors = new Set(['ENOEXEC', 'EBADEXEC', 'EBADARCH', 'EBADMACHO']);
const machErrors = new Set([-85, -86, -88]); // EBADEXEC, EBADARCH, EBADMACHO
const EX_UNAVAILABLE = 69; // Native helper completed rollback after failed handoff.

function cannotLaunch(error, executable, noOpen) {
  if (error.signal) return false;
  if (error.status != null) return error.status === EX_UNAVAILABLE && !error.code && !noOpen;
  if (error.path !== executable || error.syscall !== 'spawnSync ' + executable) return false;
  return executableErrors.has(error.code) || (machErrors.has(error.errno) &&
    (error.code === 'UNKNOWN' || error.code === 'Unknown system error ' + error.errno));
}

function install(next, old, options, execute = execFileSync) {
  const launch = candidate => execute(candidate.executable, installerArguments(options, old, candidate), {
    env: { ...TOOL_ENV, HOME: os.homedir() }, stdio: 'inherit'
  });
  try {
    launch(next);
    return true;
  } catch (error) {
    // Only the candidate process is inside this catch. Errors from signature
    // checks, extraction, and source compilation can never trigger a retry.
    if (!next.fallback || !cannotLaunch(error, next.executable, options.noOpen)) throw error;
    if (old?.channel === 'source' && old.version === next.version && old.build === next.build) return false;
  }
  launch(next.fallback());
  return true;
}

function supportedNode(raw = process.versions.node) {
  if (typeof raw !== 'string') return false;
  const match = /^v?(\d+)\.\d+\.\d+/.exec(raw.trim());
  return Boolean(match && Number(match[1]) >= 20);
}

async function main(args) {
  const options = parse(args);
  if (options.help) {
    return console.log('token-receipt [--build] [--no-open]\nmacOS 13+ · Node.js 20+\n' +
      text('优先使用内置通用版。无法启动时自动尝试编译，需要 Swift 5.9+ 和命令行工具。--build 指定持续使用源码。',
        'Tries the universal app first. A local build requires Swift 5.9+ and the command line tools. Use --build to stay on source builds.'));
  }
  assert(process.platform === 'darwin' && parseInt(os.release(), 10) >= 22 && ['arm64', 'x64'].includes(process.arch),
    text('需要 macOS 13 或更高版本。', 'macOS 13 or later is required.'));
  assert(supportedNode(process.versions.node), text('需要 Node.js 20 或更高版本。', 'Node.js 20 or later is required.'));
  const pkg = readJSON(path.join(__dirname, 'package.json'));
  const config = identity({ ...pkg.receipt, version: pkg.version, package: pkg.name,
    publicKey: readFile(__dirname, 'UpdateKey.txt', 128).toString('utf8').trim() });
  const target = path.join(os.homedir(), 'Applications', APP);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'token-receipt-'));
  fs.chmodSync(dir, 0o700);
  try {
    const old = fs.lstatSync(target, { throwIfNoEntry: false }) ? verifyApp(target, config, dir) : null;
    const next = stage(config, __dirname, dir, old, options.requested);
    if (!next) return console.log(text('已安装相同版本。', 'This version is already installed.'));
    if (!install(next, old, options)) {
      return console.log(text('通用版无法启动，已保留同版本源码应用。',
        'The universal app could not start. Your existing source build of this version was kept.'));
    }
    console.log(options.noOpen
      ? text('安装与校验完成，未启动。', 'Installed and verified. The app was left closed.')
      : text('已安装并启动 Token 小票。', 'Installed and opened Token Receipt.'));
  } finally {
    fs.rmSync(dir, { force: true, recursive: true });
  }
}

module.exports = { parse, compare, identity, version, supportedNode, verifyManifest, verifyAsset, inspectZip, choose, installerArguments,
  sourceMarkers, compileSource, prepareInstall, install, stage, readBundle, bundledFiles, sourceFile, digest, REGISTRY, MAX_ZIP };
if (require.main === module) main(process.argv.slice(2)).catch(error => {
  console.error(error.code === 'ERR_ASSERTION' && error.generatedMessage
    ? text('安装校验失败。请检查参数、渠道和发行配置。', 'Installation failed. Check the options, channel and release settings.')
    : error.message);
  process.exitCode = 1;
});
