'use strict';
const cli = require('./install.cjs');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { packageMetadata } = require('./pack.cjs');

// Recompute the public package contents from the reviewed checkout on every
// runner. The digest and the uploaded tarball travel through the same artifact.
function verifyPackage(dir, config) {
  const file = path.join(dir, 'candidate.tgz');
  const report = JSON.parse(fs.readFileSync(path.join(dir, 'pack-report.json')));
  const bytes = fs.readFileSync(file);
  assert(bytes.length < 128 * 1024);
  assert.equal('sha512-' + crypto.createHash('sha512').update(bytes).digest('base64'), report.integrity);
  const list = execFileSync('/usr/bin/tar', ['-tzf', file], { encoding: 'utf8' }).trim().split('\n').sort();
  const read = name => execFileSync('/usr/bin/tar', ['-xOf', file, 'package/' + name]);
  const paths = { 'install.cjs': 'install.cjs', 'README.md': 'README.md', LICENSE: '../LICENSE' };
  assert.deepEqual(list, [...Object.keys(paths), 'UpdateKey.txt', 'package.json'].map(f => 'package/' + f).sort());
  for (const [name, source] of Object.entries(paths)) {
    assert(read(name).equals(fs.readFileSync(path.join(__dirname, source))), 'Unexpected npm file: ' + name);
  }
  assert.equal(read('UpdateKey.txt').toString(), config.publicKey + '\n');
  assert.deepEqual(JSON.parse(read('package.json')), packageMetadata(config));
  return report;
}

// Newly published tags and registry metadata may take a few seconds to propagate.
async function afterPublication(read) {
  for (const wait of [2000, 4000, 8000, 16000]) {
    try { return await read(); } catch { await delay(wait); }
  }
  return read();
}

async function verify() {
  const args = process.argv.slice(2);
  const dir = path.resolve('dist/release');
  const read = f => fs.readFileSync(path.join(dir, f));
  const config = cli.identity(JSON.parse(fs.readFileSync('Release.json')));
  const report = verifyPackage(dir, config);
  assert.equal(report.tool, 'npm pack');
  const manifest = cli.verifyManifest(read('manifest.json'), read('manifest.json.sig'), config);
  for (const [channel, asset] of Object.entries(manifest.assets)) cli.verifyAsset(read(asset.name), asset, channel);
  if (args.includes('--public')) {
    const base = 'https://github.com/' + config.repository + '/releases/download/v' + config.version + '/';
    const files = ['manifest.json', 'manifest.json.sig', ...Object.values(manifest.assets).map(a => a.name)];
    const assets = new Map(files.map(file => [file, file]));
    assets.set('token-receipt-' + config.version + '.tgz', 'candidate.tgz');
    for (const [name, local] of assets) {
      const expected = read(local);
      const remote = await afterPublication(() => cli.download(new URL(base + name), expected.length));
      assert(remote.equals(expected), 'Unexpected contents in release asset ' + name);
    }
  }
  if (args.includes('--registry')) {
    const url = cli.REGISTRY + config.package.replace('/', '%2F') + '/latest';
    const get = async address => {
      const result = await fetch(address, { redirect: 'error', signal: AbortSignal.timeout(15000) });
      assert.equal(result.status, 200);
      return result;
    };
    const metadata = await afterPublication(async () => {
      const current = await (await get(url)).json();
      assert.equal(current.name, config.package);
      assert.equal(current.version, config.version);
      return current;
    });
    assert.equal(metadata.dist.integrity, report.integrity);
    const tarball = new URL(metadata.dist.tarball);
    assert.equal(tarball.origin, new URL(cli.REGISTRY).origin);
    const remote = await afterPublication(async () => Buffer.from(await (await get(tarball)).arrayBuffer()));
    assert(remote.equals(read('candidate.tgz')), 'The npm tarball differs from the signed release candidate.');
  }
  console.log(manifest.tag, report.integrity);
}
module.exports = { verifyPackage };

if (require.main === module) verify().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
