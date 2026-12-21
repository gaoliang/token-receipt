'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');
const cli = require('./install.cjs');
const { verifyPackage } = require('./verify.cjs');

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

test('network destinations are pinned on every hop', () => {
  for (const url of ['http://github.com/x', 'https://evil.example', 'https://github.com:444/',
    'https://u@github.com', 'https://github.com/?u', 'https://github.com/#x']) assert(!cli.allowed(new URL(url)));
  const asset = new URL('https://release-assets.githubusercontent.com/demo?t=1');
  assert(cli.allowed(asset, 1) && !cli.allowed(asset, 4));
  assert(!cli.allowed(new URL('https://github.com.evil.example'), 1));
});

test('authenticated source-only manifest, bytes and archive policy', async t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'receipt-test-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const root = path.resolve(process.env.RECEIPT_FIXTURES || path.join(__dirname, '..', 'dist', 'dry-run'));
  if (!process.env.RECEIPT_FIXTURES) execFileSync(process.execPath, [path.join(__dirname, 'pack.cjs'), '--dry-run']);
  const read = file => fs.readFileSync(path.join(root, file));
  const config = JSON.parse(read('fixture.json')), bytes = read('manifest.json'), sig = read('manifest.json.sig');
  verifyPackage(root, config);
  const manifest = cli.verifyManifest(bytes, sig, config);
  const source = manifest.assets.source, zip = read(source.name);
  cli.verifyAsset(zip, source, 'source');
  for (const payload of [Buffer.concat([bytes, Buffer.from('\n')]), bytes.subarray(1), Buffer.alloc(262145)]) {
    assert.throws(() => cli.verifyManifest(payload, sig, config));
  }
  assert.throws(() => cli.verifyManifest(bytes, sig.subarray(1), config));
  assert.throws(() => cli.verifyManifest(bytes, sig, { ...config, publicKey: crypto.randomBytes(32).toString('base64') }));
  const key = crypto.generateKeyPairSync('ed25519');
  const pub = Buffer.from(key.publicKey.export({ format: 'jwk' }).x, 'base64url').toString('base64');
  for (const overrides of [{ tag: manifest.tag + '-invalid' }, { schema: 2 }, { mode: 'universal-and-source' },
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
  await assert.rejects(cli.stage(config, async url => url.pathname.endsWith('.zip') ? corrupted : read(path.basename(url.pathname)), dir));
  assert.deepEqual(fs.readdirSync(dir), [], 'unauthenticated payload must never reach the builder');
  if (process.env.RECEIPT_BUILD_TEST === '1') {
    const result = await cli.stage(config, async url => read(path.basename(url.pathname)), dir);
    assert.equal(result.channel, 'source');
    assert.equal(result.version, config.version);
  }
});
