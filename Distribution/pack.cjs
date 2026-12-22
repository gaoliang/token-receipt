#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { identity, sourceFile, verifyManifest, verifyAsset, bundledFiles, digest, REGISTRY, MAX_ZIP } = require('./install.cjs');

const root = path.resolve(__dirname, '..');
// Two ZIPs, the manifest, installer, documentation and tar/gzip overhead.
const MAX_PACKAGE = 2 * MAX_ZIP + 1024 * 1024;
const json = data => JSON.stringify(data, null, 2) + '\n';
const tools = { PATH: process.env.PATH, HOME: os.homedir(), COPYFILE_DISABLE: '1' };
const exec = (command, args, cwd) => execFileSync(command, args, { cwd, env: tools, encoding: 'utf8' });
const read = file => fs.readFileSync(path.join(root, file));
const release = JSON.parse(read('Release.json'));

function copy(file, dir, target = file) {
  assert(fs.lstatSync(path.join(root, file)).isFile());
  const destination = path.join(dir, target);
  fs.mkdirSync(path.dirname(destination), { recursive: true });
  fs.copyFileSync(path.join(root, file), destination, fs.constants.COPYFILE_EXCL);
}

function sourceZip(config, dir, zip, releaseMode) {
  if (releaseMode) {
    assert(!exec('git', ['status', '--porcelain'], root).trim(), '请使用干净检出');
    assert.equal(exec('git', ['rev-parse', 'HEAD'], root).trim(), process.env.GITHUB_SHA);
  }
  const sources = ['Package.swift', 'Info.plist', 'Scripts/build-local.sh', 'LICENSE'];
  for (const folder of ['Sources', 'Tests']) {
    for (const entry of fs.readdirSync(path.join(root, folder), { recursive: true })) {
      const file = folder + '/' + entry;
      if (sourceFile(file)) sources.push(file);
      else if (/\.(swift|c|h)$/.test(entry)) throw new Error('Source file is missing from the archive policy: ' + file);
    }
  }
  for (const file of sources) {
    if (releaseMode) exec('git', ['ls-files', '--error-unmatch', file], root);
    copy(file, dir);
  }
  if (!releaseMode && config.bundleID.startsWith('local.tokenreceipt.integration.')) {
    const driver = 'Sources/TokenReceipt/App/UpdateRehearsal.swift';
    copy('Scripts/UpdateRehearsal.swift', dir, driver);
    sources.push(driver);
  }
  fs.writeFileSync(path.join(dir, 'Release.json'), json(config));
  exec('/usr/bin/zip', ['-Xq', zip, ...sources.sort(), 'Release.json'], dir);
}

function packageMetadata(config) {
  const { package: name, version, publicKey, ...receipt } = config;
  return {
    name, version, description: 'Token Receipt for macOS · Usage and subscription receipts', license: 'MIT',
    ...(config.website && { homepage: config.website }),
    repository: { type: 'git', url: 'git+https://github.com/' + config.repository + '.git' },
    os: ['darwin'], cpu: ['arm64', 'x64'], engines: { node: '>=24 <25' },
    bin: { 'token-receipt': 'install.cjs' }, publishConfig: { registry: REGISTRY, access: 'public' }, receipt
  };
}

function npmPackage(config, manifest, dir, out, requireNpm) {
  const payloads = bundledFiles(manifest);
  const files = ['package.json', 'install.cjs', 'UpdateKey.txt', 'README.md', 'LICENSE', ...payloads];
  copy('Distribution/install.cjs', dir, 'install.cjs');
  copy('Distribution/README.md', dir, 'README.md');
  copy('LICENSE', dir);
  fs.writeFileSync(path.join(dir, 'package.json'), json(packageMetadata(config)));
  fs.writeFileSync(path.join(dir, 'UpdateKey.txt'), config.publicKey + '\n');
  for (const file of payloads) {
    fs.copyFileSync(path.join(out, file), path.join(dir, file), fs.constants.COPYFILE_EXCL);
  }
  fs.chmodSync(path.join(dir, 'install.cjs'), 0o755);
  const tarball = path.join(out, 'candidate.tgz');
  let tool = 'npm pack';
  try {
    const [report] = JSON.parse(exec('npm', ['pack', '--offline', '--ignore-scripts', '--json', '--registry=' + REGISTRY], dir));
    assert.deepEqual(report.files.map(f => f.path).sort(), files.sort());
    assert(report.files.find(f => f.path === 'install.cjs').mode & 0o111);
    fs.renameSync(path.join(dir, report.filename), tarball);
  } catch (error) {
    if (error.code !== 'ENOENT' || requireNpm) throw error;
    // Keep the local structural check possible on a CLT-only Mac. This archive is never published.
    tool = 'tar (dry-run only, npm unavailable)';
    exec('/usr/bin/tar', ['-czf', tarball, ...files.map(f => 'package/' + f)], path.dirname(dir));
  }
  assert(fs.statSync(tarball).size <= MAX_PACKAGE);
  assert.deepEqual(exec('/usr/bin/tar', ['-tzf', tarball], dir).trim().split('\n').sort(), files.map(f => 'package/' + f).sort());
  const integrity = 'sha512-' + crypto.createHash('sha512').update(fs.readFileSync(tarball)).digest('base64');
  fs.writeFileSync(path.join(out, 'pack-report.json'), json({ tool, files, integrity }));
  console.log(tool, integrity);
}

function build({ config, signing, out, releaseMode = false, universalZip, requireNpm = true }) {
  assert.equal(signing.asymmetricKeyType, 'ed25519');
  identity(config);
  assert.equal(publicKey(signing), config.publicKey);
  if (releaseMode) {
    assert(!config.bundleID.startsWith('local.tokenreceipt.'), 'Development identifiers cannot be released');
    assert.equal(process.env.GITHUB_REPOSITORY, config.repository);
    assert.equal(process.env.RELEASE_TAG, 'v' + config.version);
    assert.match(read('LICENSE').toString(), /MIT License/i, 'Package metadata and LICENSE must match.');
  }
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'receipt-pack-'));
  fs.mkdirSync(out, { recursive: true });
  try {
    const assets = {};
    for (const channel of (universalZip ? ['source', 'universal'] : ['source'])) {
      const name = 'TokenReceipt-' + config.version + '-' + channel + '.zip';
      const zip = path.join(work, name);
      if (channel === 'source') sourceZip(config, path.join(work, 'src'), zip, releaseMode);
      else fs.copyFileSync(universalZip, zip);
      const data = fs.readFileSync(zip);
      assets[channel] = { name, size: data.length, sha256: digest(data) };
      verifyAsset(data, assets[channel], channel);
      fs.copyFileSync(zip, path.join(out, name));
    }
    const { repository, package: packageName, bundleID, version, build, minimumOS } = config;
    const bytes = Buffer.from(json({
      schema: 1, repository, package: packageName, bundleID, version, build,
      tag: 'v' + version, channel: 'stable', mode: assets.universal ? 'universal-and-source' : 'source-only',
      universalSigning: assets.universal && !config.teamID ? 'adhoc' : undefined, minimumOS, assets
    }));
    const sig = Buffer.from(crypto.sign(null, bytes, signing).toString('base64') + '\n');
    const manifest = verifyManifest(bytes, sig, config);
    fs.writeFileSync(path.join(out, 'manifest.json'), bytes);
    fs.writeFileSync(path.join(out, 'manifest.json.sig'), sig);
    if (!releaseMode) fs.writeFileSync(path.join(out, 'fixture.json'), json(config));
    npmPackage(config, manifest, path.join(work, 'package'), out, requireNpm);
    console.log(releaseMode ? 'Verified candidate' : 'Offline rehearsal', out);
  } finally {
    fs.rmSync(work, { force: true, recursive: true });
  }
}

function publicKey(signing) {
  const jwk = crypto.createPublicKey(signing).export({ format: 'jwk' });
  return Buffer.from(jwk.x, 'base64url').toString('base64');
}

// Rehearsals share one ephemeral signing key across both releases. Never write it to disk.
function fixture({ out, version = release.version, build: number = release.build,
  bundleID = 'local.tokenreceipt.fixture', signing = crypto.generateKeyPairSync('ed25519').privateKey,
  universalZip, requireNpm = false }) {
  assert(bundleID.startsWith('local.tokenreceipt.'));
  const config = {
    ...release, version, build: number, publicKey: publicKey(signing), bundleID,
    repository: 'offline-demo/token-receipt', help: '', teamID: ''
  };
  build({ config, signing, out, universalZip, requireNpm });
  return config;
}

module.exports = { fixture, packageMetadata, MAX_PACKAGE };

if (require.main === module) {
  const releaseMode = process.argv.includes('--release');
  const universal = process.argv.includes('--universal');
  const notarized = process.argv.includes('--notarized');
  assert(!notarized || universal, '--notarized requires --universal');
  assert(!universal || releaseMode, '--universal requires --release');
  const out = path.resolve(process.env.RECEIPT_OUTPUT || path.join(root, 'dist', releaseMode ? 'release' : 'dry-run'));
  if (releaseMode) {
    const signing = crypto.createPrivateKey(process.env.RECEIPT_SIGNING_KEY);
    let universalZip;
    if (universal) {
      assert.equal(Boolean(release.teamID), notarized, 'Developer ID builds require both a team ID and --notarized.');
      universalZip = path.join(root, 'dist', notarized ? 'notarized' : 'universal',
        'TokenReceipt-' + release.version + '-universal.zip');
    }
    build({ config: release, signing, out, releaseMode, universalZip });
  } else {
    fixture({ out });
  }
}
