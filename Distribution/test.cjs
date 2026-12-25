'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const cli = require('./install.cjs');
const { fixture, packageMetadata } = require('./pack.cjs');
const { allowed, verifyPackage } = require('./verify.cjs');

test('node version requirement accepts Node 20+ and rejects older versions', () => {
  for (const ok of ['20.0.0', '20.18.1', '22.14.0', '24.2.0', 'v25.0.0']) {
    assert.equal(cli.supportedNode(ok), true, ok);
  }
  for (const bad of ['18.20.4', '19.9.0', '16.0.0', 'invalid', '', null]) {
    assert.equal(cli.supportedNode(bad), false, String(bad));
  }
  const meta = packageMetadata({
    package: '@gaoliangim/token-receipt',
    version: '0.1.0',
    build: 1,
    minimumOS: '13.0',
    repository: 'gaoliang/token-receipt',
    bundleID: 'me.gaoliang.tokenreceipt',
    teamID: '',
    publicKey: crypto.randomBytes(32).toString('base64')
  });
  assert.deepEqual(meta.engines, { node: '>=20' });
});

test('command help follows the locale without requiring an installed app', () => {
  const usage = locale => execFileSync(process.execPath, [path.join(__dirname, 'install.cjs'), '--help'], {
    encoding: 'utf8', env: { LANG: locale, LC_ALL: locale }
  });
  assert.match(usage('zh_CN.UTF-8'), /命令行工具/);
  assert.match(usage('en_US.UTF-8'), /command line tools/);
});

test('CLI flags, versions and downgrade checks', () => {
  for (const args of [['--build', '--binary'], ['--build', '--build'], ['--remote']]) {
    assert.throws(() => cli.parse(args));
  }
  assert(cli.parse(['--binary', '--no-open']).noOpen);
  assert(cli.compare('1.10.0', '1.9.9') > 0);
  for (const x of ['1.0', '01.0.1', '1.1.2-beta', '-1.1.1', '1.0.0+3', '2147483648.0.0']) assert.throws(() => cli.version(x));
  const manifest = { assets: { source: {} }, version: '1.0.0', build: 1, mode: 'source-only' };
  assert.equal(cli.choose(manifest), 'source');
  assert.throws(() => cli.choose(manifest, null, 'universal'));
  assert.throws(() => cli.choose(manifest, { version: '1.1.0', build: 2, channel: 'source' }));
  assert.throws(() => cli.choose(manifest, { version: '0.9.0', build: 1, channel: 'universal' }));
  const dual = { ...manifest, mode: 'universal-and-source', assets: { source: {}, universal: {} } };
  const old = { version: '1.0.0', build: 1, channel: 'source' };
  assert.equal(cli.choose(dual), 'universal');
  assert.equal(cli.choose(dual, old), null);
  assert.equal(cli.choose(dual, old, 'universal'), 'universal');
});

test('legacy source installs switch once while explicit source builds stay pinned', () => {
  const dual = { version: '0.0.3', build: 3, assets: { source: {}, universal: {} } };
  for (const build of [1, 2]) {
    const old = { version: '0.0.' + build, build, channel: 'source' };
    assert.equal(cli.choose(dual, old), 'universal');
    assert.equal(cli.choose(dual, old, 'source'), 'source');
    assert.throws(() => cli.choose({ ...dual, build }, old));
  }
  const source = { version: '0.0.3', build: 3, channel: 'source' };
  const next = { ...dual, version: '0.0.4', build: 4 };
  assert.equal(cli.choose(dual, { ...source, legacySource: true }), 'universal');
  assert.equal(cli.choose(next, { ...source, legacySource: true }), 'universal');
  assert.equal(cli.choose(next, source), 'source');
  assert.equal(cli.choose(next, source, 'universal'), 'universal');
  assert.equal(cli.choose(dual, { ...source, channel: 'universal' }, 'source'), 'source');
  assert.equal(cli.choose(dual, { ...source, channel: 'universal' }), null);
});

test('--build pins a marked source app at the same version exactly once', () => {
  const dual = { version: '0.0.3', build: 3, assets: { source: {}, universal: {} } };
  const pinned = { version: dual.version, build: dual.build, channel: 'source', legacySource: false };
  const legacy = { ...pinned, legacySource: true };
  const options = cli.parse(['--build', '--no-open']);
  assert.equal(cli.choose(dual, legacy, options.requested), 'source');
  assert.deepEqual(cli.installerArguments(options, legacy, pinned),
    ['--install-verified', '--no-open', '--switch-channel']);
  assert.equal(cli.choose(dual, pinned, options.requested), null);
  assert.equal(cli.choose(dual, pinned), null);
  assert.throws(() => cli.choose({ ...dual, build: 2 }, legacy, options.requested));
  assert.throws(() => cli.choose({ ...dual, version: '0.0.2' }, legacy, options.requested));

  const switches = (flags, old, next) =>
    cli.installerArguments(cli.parse(flags), old, next).includes('--switch-channel');
  assert(!switches([], legacy, pinned));
  assert(!switches(['--build'], legacy, legacy));
  assert(!switches(['--build'], pinned, pinned));
  assert(!switches(['--build'], null, pinned));
  assert(!switches(['--build'], legacy, { ...pinned, version: '0.0.4', build: 4 }));
  assert(switches([], legacy, { ...pinned, channel: 'universal' }));
});

test('automatic source markers are exclusive, valid and present only on source builds', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'receipt-markers-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const mark = (file, contents = '1\n') => fs.writeFileSync(path.join(dir, file), contents);
  assert.deepEqual(cli.sourceMarkers(dir), { source: false, legacySource: false, automaticSource: false });
  mark('AutomaticSource.txt');
  assert.throws(() => cli.sourceMarkers(dir));
  mark('SourceBuild.txt');
  assert.deepEqual(cli.sourceMarkers(dir), { source: true, legacySource: false, automaticSource: true });
  mark('AutomaticSource.txt', '0\n');
  assert.throws(() => cli.sourceMarkers(dir));
  mark('AutomaticSource.txt');
  mark('LegacySource.txt');
  assert.throws(() => cli.sourceMarkers(dir));
});

// Only the execution and staging callbacks are replaced here. The installer
// still decides which channel to use, when to compile and what to pass on.
function scenario({ flags = [], old, teamID = '', sourceOnly = false } = {}) {
  const options = cli.parse(flags);
  const manifest = {
    version: '0.0.4', build: 4, assets: sourceOnly ? { source: {} } : { source: {}, universal: {} },
    universalSigning: sourceOnly || teamID ? undefined : 'adhoc'
  };
  const prepared = [], launched = [];
  const next = cli.prepareInstall({ teamID }, manifest, old, options.requested, mode => {
    prepared.push(mode);
    return {
      version: manifest.version, build: manifest.build, channel: mode === 'universal' ? 'universal' : 'source',
      automaticSource: mode === 'source-fallback', executable: '/test/' + mode
    };
  });
  const run = (...errors) => cli.install(next, old, options, (executable, argv) => {
    launched.push({ executable, argv });
    const failure = errors.shift();
    if (failure) throw failure;
  });
  return { next, prepared, launched, run };
}

test('the successful universal path never stages source, and source-only upgrades remain automatic', () => {
  const fresh = scenario();
  assert(fresh.run());
  assert.deepEqual(fresh.prepared, ['universal']);
  const old = { version: '0.0.3', build: 3, channel: 'universal' };
  const fallback = scenario({ old, sourceOnly: true });
  assert(fallback.run());
  assert.deepEqual(fallback.prepared, ['source-fallback']);
  assert(fallback.launched[0].argv.includes('--switch-channel'));
  assert.throws(() => scenario({ old, sourceOnly: true, flags: ['--binary'] }));
  assert.deepEqual(scenario({ old: { ...old, channel: 'source' } }).prepared, ['source-pinned']);
  assert.deepEqual(scenario({ flags: ['--build'] }).prepared, ['source-pinned']);
});

test('automatic fallback retries the binary on a later release, and --build can pin it immediately', () => {
  const old = { version: '0.0.4', build: 4, channel: 'source', automaticSource: true };
  assert.equal(scenario({ old }).next, null);
  const pinned = scenario({ old, flags: ['--build'] });
  assert(pinned.run());
  assert.deepEqual(pinned.prepared, ['source-pinned']);
  assert(pinned.launched[0].argv.includes('--switch-channel'));
  const later = scenario({ old: { ...old, version: '0.0.3', build: 3 } });
  assert(later.run());
  assert.deepEqual(later.prepared, ['universal']);
  assert(later.launched[0].argv.includes('--switch-channel'));
});

test('missing Swift gives actionable guidance before invoking the build script', () => {
  const unavailable = [];
  assert.throws(() => cli.compileSource('/tree', '/staging', 'source-fallback', (tool, args) => {
    unavailable.push([tool, args]);
    throw Object.assign(new Error('No developer tools'), { status: 72 });
  }), /Swift 5\.9.*xcode-select --install/);
  assert.deepEqual(unavailable, [['/usr/bin/xcrun', ['--find', 'swift']]]);

  for (const mode of ['source-fallback', 'source-pinned']) {
    const commands = [];
    cli.compileSource('/tree', '/staging', mode, (tool, args) => commands.push([tool, args]));
    assert.deepEqual(commands[1], ['/bin/bash', ['/tree/Scripts/build-local.sh', mode, '/tree']]);
  }
});

test('only an incompatible executable or a confirmed rollback retries source once', () => {
  const spawn = { syscall: 'spawnSync /test/universal', path: '/test/universal', status: null };
  for (const failure of [
    { status: 69, signal: null },
    { ...spawn, code: 'ENOEXEC' }, { ...spawn, code: 'EBADARCH' },
    { ...spawn, code: 'Unknown system error -86', errno: -86 }
  ]) {
    const automatic = scenario();
    assert(automatic.run(failure));
    assert.deepEqual(automatic.prepared, ['universal', 'source-fallback']);
    assert.equal(automatic.launched.length, 2);
    for (const restricted of [{ flags: ['--binary'] }, { flags: ['--build'] }, { teamID: 'ABCDE12345' }]) {
      const strict = scenario(restricted);
      assert.throws(() => strict.run(failure), error => error === failure);
      assert.equal(strict.prepared.length, 1);
    }
  }
  const failed = scenario();
  const retryFailure = { status: 69 };
  assert.throws(() => failed.run({ status: 69 }, retryFailure), error => error === retryFailure);
  assert.equal(failed.launched.length, 2);
  const legacy = scenario({ old: { version: '0.0.4', build: 4, channel: 'source', legacySource: true } });
  assert.equal(legacy.run({ status: 69 }), false);
  assert.deepEqual(legacy.prepared, ['universal']);
});

test('permissions, missing files, signals, ordinary installer errors and verification failures stop', () => {
  for (const failure of [
    { status: 1 }, { status: 126 }, { status: 127 }, { status: 69, signal: 'SIGKILL' },
    { signal: 'SIGTRAP' }, { status: 69, code: 'EACCES' },
    { code: 'EBADARCH', path: '/other/tool', syscall: 'spawnSync /other/tool' },
    ...['EACCES', 'EPERM', 'ENOENT', 'EISDIR', 'EBUSY', 'ETIMEDOUT', 'ENOSPC'].map(code => ({
      code, syscall: 'spawnSync /test/universal', path: '/test/universal'
    }))
  ]) {
    const candidate = scenario();
    assert.throws(() => candidate.run(failure), error => error === failure);
    assert.deepEqual(candidate.prepared, ['universal']);
  }
  assert.throws(() => scenario({ flags: ['--no-open'] }).run({ status: 69 }));
  const manifest = { assets: { universal: {}, source: {} }, universalSigning: 'adhoc' };
  const attempts = [];
  assert.throws(() => cli.prepareInstall({ teamID: '' }, manifest, null, null, mode => {
    attempts.push(mode);
    throw Object.assign(new Error('Signature verification failed'), { status: 69 });
  }), /Signature verification failed/);
  assert.deepEqual(attempts, ['universal']);
});

test('public verification pins download destinations on every hop', () => {
  for (const url of ['http://github.com/x', 'https://evil.example', 'https://github.com:444/',
    'https://u@github.com', 'https://github.com/?u', 'https://github.com/#x']) assert(!allowed(new URL(url)));
  const asset = new URL('https://release-assets.githubusercontent.com/demo?t=1');
  assert(allowed(asset, 1) && !allowed(asset, 4));
  assert(!allowed(new URL('https://github.com.evil.example'), 1));
});

test('signed release, local payloads and archive policy', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'receipt-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const root = path.resolve(process.env.RECEIPT_FIXTURES || process.env.RECEIPT_OUTPUT ||
    path.join(__dirname, '..', 'dist', 'dry-run'));
  if (!process.env.RECEIPT_FIXTURES) execFileSync(process.execPath, [path.join(__dirname, 'pack.cjs'), '--dry-run']);
  const read = file => fs.readFileSync(path.join(root, file));
  const config = JSON.parse(read('fixture.json')), bytes = read('manifest.json'), sig = read('manifest.json.sig');
  const { manifest } = verifyPackage(root, config);
  const source = manifest.assets.source, zip = read(source.name);
  cli.verifyAsset(zip, source, 'source');
  for (const payload of [Buffer.concat([bytes, Buffer.from('\n')]), bytes.subarray(1), Buffer.alloc(262145)]) {
    assert.throws(() => cli.verifyManifest(payload, sig, config));
  }
  assert.throws(() => cli.verifyManifest(bytes, sig.subarray(1), config));
  assert.throws(() => cli.verifyManifest(bytes, sig, { ...config, publicKey: crypto.randomBytes(32).toString('base64') }));
  const key = crypto.generateKeyPairSync('ed25519');
  const pub = Buffer.from(key.publicKey.export({ format: 'jwk' }).x, 'base64url').toString('base64');
  const otherMode = manifest.assets.universal ? 'source-only' : 'universal-and-source';
  for (const overrides of [{ tag: manifest.tag + '-invalid' }, { schema: 2 }, { mode: otherMode },
    { universalSigning: 'unknown' }, { assets: { ...manifest.assets, other: source } },
    { assets: { source: { ...source, size: cli.MAX_ZIP + 1 } } }]) {
    const altered = Buffer.from(JSON.stringify({ ...manifest, ...overrides }));
    const signed = Buffer.from(crypto.sign(null, altered, key.privateKey).toString('base64'));
    assert.throws(() => cli.verifyManifest(altered, signed, { ...config, publicKey: pub }));
  }
  const corrupted = Buffer.from(zip);
  corrupted[100] ^= 1;
  assert.throws(() => cli.verifyAsset(corrupted, source, 'source'));
  const traversal = Buffer.from(zip);
  for (let i = traversal.indexOf('Package.swift'); i >= 0; i = traversal.indexOf('Package.swift', i + 1)) {
    traversal.write('../evil.swift', i);
  }
  assert.throws(() => cli.inspectZip(traversal, 'source'));
  const link = Buffer.from(zip);
  link.writeUInt16LE(0xa000, link.readUInt32LE(link.length - 6) + 40);
  assert.throws(() => cli.inspectZip(link, 'source'));
  if (process.env.RECEIPT_BUILD_TEST === '1') {
    for (const channel of Object.keys(manifest.assets)) {
      const staging = path.join(dir, channel);
      fs.mkdirSync(staging);
      const result = cli.stage(config, root, staging, null, channel);
      assert.equal(result.channel, channel);
      assert.equal(result.version, config.version);
      assert.equal(result.legacySource, false);
      assert.equal(result.automaticSource, false);
    }
  }
});

test('dual-channel npm bundle authenticates both ZIPs before extracting either', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'receipt-dual-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const out = path.join(root, 'release');
  const staging = path.join(root, 'staging');
  fs.mkdirSync(staging);
  // This data-only ZIP exercises the tar reader beyond its default 1 MiB
  // buffer. Actual app and code-signature checks run with RECEIPT_BUILD_TEST.
  const resource = 'Token Receipt.app/Contents/Resources/sample';
  fs.mkdirSync(path.join(root, path.dirname(resource)), { recursive: true });
  fs.writeFileSync(path.join(root, resource), crypto.randomBytes(1200000));
  const universalZip = path.join(root, 'binary.zip');
  execFileSync('/usr/bin/zip', ['-Xq', universalZip, resource], { cwd: root });
  const { privateKey: signing } = crypto.generateKeyPairSync('ed25519');
  const config = fixture({ out, signing, universalZip });
  const { manifest } = verifyPackage(out, config);
  assert.equal(manifest.universalSigning, 'adhoc');

  const verifyPolicy = (universalSigning, teamID) => {
    const raw = Buffer.from(JSON.stringify({ ...manifest, universalSigning }));
    const sig = Buffer.from(crypto.sign(null, raw, signing).toString('base64'));
    return cli.verifyManifest(raw, sig, { ...config, teamID });
  };
  assert.throws(() => verifyPolicy(undefined, ''));
  assert.throws(() => verifyPolicy('adhoc', 'ABCDE12345'));
  assert.throws(() => verifyPolicy(null, ''));
  assert.equal(verifyPolicy(undefined, 'ABCDE12345').mode, 'universal-and-source');

  const extracted = path.join(root, 'package');
  execFileSync('/usr/bin/tar', ['-xzf', path.join(out, 'candidate.tgz')], { cwd: root });
  assert.deepEqual(cli.readBundle(extracted, config).manifest, manifest);
  for (const name of cli.bundledFiles(manifest)) {
    const target = path.join(extracted, name);
    const original = fs.readFileSync(target);
    const damaged = Buffer.from(original);
    damaged[0] ^= 1;
    fs.writeFileSync(target, damaged);
    assert.throws(() => cli.stage(config, extracted, staging, null, 'source'));
    fs.unlinkSync(target);
    assert.throws(() => cli.stage(config, extracted, staging, null, 'universal'));
    fs.symlinkSync(path.join(out, name), target);
    assert.throws(() => cli.readBundle(extracted, config));
    fs.unlinkSync(target);
    fs.writeFileSync(target, original);
  }
  assert.deepEqual(fs.readdirSync(staging), [], 'Unverified data must never reach the extractor.');
});
