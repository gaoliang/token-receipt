'use strict';

// Run against local candidates only. Never print a matching string or a user path.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { sourceFile } = require('./install.cjs');
const { verifyPackage } = require('./verify.cjs');

const base = path.resolve(__dirname, '..');
const dir = path.resolve(process.env.RECEIPT_OUTPUT || path.join(base, 'dist', 'dry-run'));
const app = path.join(base, '.build', 'local', 'Token Receipt Dev.app', 'Contents');
const read = name => fs.readFileSync(path.join(dir, name));
const unpack = (tool, ...args) => execFileSync('/usr/bin/' + tool, args, { maxBuffer: 16 * 1024 * 1024 });
const list = bytes => bytes.toString().trim().split('\n').sort();
const config = JSON.parse(read('fixture.json'));
const { manifest } = verifyPackage(dir, config);
const releaseHosts = new Set(['github.com', 'api.github.com', 'registry.npmjs.org', 'release-assets.githubusercontent.com']);
const setupGuide = 'https://antigravity.google/docs/install/?tab=cli';
const creditEndpoint = 'https://ai-gateway.vercel.sh/v1/credits';

const binaryConfig = 'Token Receipt.app/Contents/Resources/Release.json';
const metadataFiles = new Set(['fixture.json', 'Release.json', 'package/package.json', binaryConfig]);

function inspect(name, data) {
  assert(!data.includes(base), 'Build path in ' + name);
  const text = data.toString('latin1');
  assert(!/(\/Users\/[^/]+\/|\/private\/var\/folders\/|BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{36}|npm_[A-Za-z0-9]{36})/.test(text),
    'Private content in ' + name);
  // The negative URL fixtures intentionally name destinations which must be rejected.
  if (name.startsWith('Tests/') || !/\.(swift|cjs|json)$/.test(name)) return;
  // The SVG namespace describes the inline XML. Keep checking all actual URLs.
  const content = name === 'Sources/TokenReceipt/Artwork/Brand.swift' ?
    text.replace('<svg xmlns="http://www.w3.org/2000/svg"', '<svg') : text;
  for (const [url, host] of content.matchAll(/https?:\/\/([\w.-]+)[^\s"'`<>]*/g)) {
    const isRelease = name.startsWith('Sources/ReleaseKit/') || name.startsWith('package/');
    const isProvider = name.startsWith('Sources/TokenReceipt/Plans/') || name.startsWith('Sources/ReceiptCore/');
    const projectPage = metadataFiles.has(name) &&
      url.startsWith('https://') && (url === config.help || url === config.website);
    assert((isRelease && releaseHosts.has(host)) || (isProvider && (url === creditEndpoint || url === setupGuide)) || projectPage,
      'Unexpected host in ' + name);
  }
}

const source = manifest.assets.source;
const zip = path.join(dir, source.name);
const files = list(unpack('unzip', '-Z1', zip));
assert(files.every(sourceFile));
for (const file of files) inspect(file, unpack('unzip', '-p', zip, file));
for (const name of ['fixture.json', 'manifest.json', 'pack-report.json']) inspect(name, read(name));

const tgz = path.join(dir, 'candidate.tgz');
const pkg = list(unpack('tar', '-tzf', tgz));
// verifyPackage matched every bundled ZIP byte for byte. Inspect the archive
// entries themselves instead of searching for patterns in compressed data.
for (const file of pkg) {
  if (!file.endsWith('.zip')) inspect(file, unpack('tar', '-xOf', tgz, file));
}
if (manifest.assets.universal) {
  const binary = path.join(dir, manifest.assets.universal.name);
  assert.deepEqual(JSON.parse(unpack('unzip', '-p', binary, binaryConfig)), config);
  for (const file of list(unpack('unzip', '-Z1', binary))) {
    if (!file.endsWith('/')) inspect(file, unpack('unzip', '-p', binary, file));
  }
}
const metadata = JSON.parse(unpack('tar', '-xOf', tgz, 'package/package.json'));
assert.equal(metadata.name, config.package);
assert.equal(metadata.version, config.version);
assert.equal(metadata.license, 'MIT');
assert.equal(metadata.scripts, undefined);
assert.equal(metadata.dependencies, undefined);
assert.deepEqual(metadata.bin, { 'token-receipt': 'install.cjs' });

const contents = fs.readdirSync(app, { recursive: true }).filter(f => !fs.lstatSync(path.join(app, f)).isDirectory());
assert.deepEqual(contents.sort(), [
  'Info.plist', 'MacOS/TokenReceipt', 'Resources/AppIcon.icns', 'Resources/Assets/Help.en.txt',
  'Resources/Assets/Help.txt',
  'Resources/Assets/Stock.png', 'Resources/LICENSE.txt', '_CodeSignature/CodeResources'
]);
assert.deepEqual(fs.readFileSync(path.join(app, 'Resources/LICENSE.txt')), fs.readFileSync(path.join(base, 'LICENSE')));
for (const name of contents) {
  const location = path.join(app, name);
  assert(fs.lstatSync(location).isFile());
  inspect(name, fs.readFileSync(location));
}
console.log('Checked %d source files, %d npm entries, %d app files', files.length, pkg.length, contents.length);
