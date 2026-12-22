'use strict';
const cli = require('./install.cjs');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const crypto = require('node:crypto');
const https = require('node:https');
const { execFileSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { packageMetadata, MAX_PACKAGE } = require('./pack.cjs');
const CDN = 'release-assets.githubusercontent.com';

function allowed(url, hop = 0) {
  return hop <= 3 && url.protocol === 'https:' && !url.port && !url.username && !url.password && !url.hash &&
    (hop === 0 ? !url.search && url.hostname === 'github.com' : url.hostname === CDN);
}

// Redirects are validated before a new socket is opened. Never echo a signed URL.
function download(url, max, hop = 0, deadline = Date.now() + 60000) {
  assert(allowed(url, hop), 'Unknown update URL.');
  return new Promise((resolve, reject) => {
    const fail = () => reject(new Error('Download failed. Check the connection and release version.'));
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

// Recompute the public package contents from the reviewed checkout on every
// runner. The digest and the uploaded tarball travel through the same artifact.
function verifyPackage(dir, config) {
  const file = path.join(dir, 'candidate.tgz');
  const report = JSON.parse(fs.readFileSync(path.join(dir, 'pack-report.json')));
  assert(fs.statSync(file).size <= MAX_PACKAGE);
  const bytes = fs.readFileSync(file);
  assert.equal('sha512-' + crypto.createHash('sha512').update(bytes).digest('base64'), report.integrity);
  const { manifest } = cli.readBundle(dir, config);
  const payloads = cli.bundledFiles(manifest);
  const list = execFileSync('/usr/bin/tar', ['-tzf', file], { encoding: 'utf8' }).trim().split('\n').sort();
  const read = name => execFileSync('/usr/bin/tar', ['-xOf', file, 'package/' + name], { maxBuffer: cli.MAX_ZIP });
  const paths = { 'install.cjs': 'install.cjs', 'README.md': 'README.md', LICENSE: '../LICENSE' };
  const expected = [...Object.keys(paths), 'UpdateKey.txt', 'package.json', ...payloads];
  assert.deepEqual(list, expected.map(f => 'package/' + f).sort());
  for (const name of payloads) {
    assert(read(name).equals(fs.readFileSync(path.join(dir, name))), 'Unexpected bundled asset: ' + name);
  }
  for (const [name, source] of Object.entries(paths)) {
    assert(read(name).equals(fs.readFileSync(path.join(__dirname, source))), 'Unexpected npm file: ' + name);
  }
  assert.equal(read('UpdateKey.txt').toString(), config.publicKey + '\n');
  assert.deepEqual(JSON.parse(read('package.json')), packageMetadata(config));
  return { report, manifest };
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
  const dir = path.resolve(process.env.RECEIPT_OUTPUT || 'dist/release');
  const read = f => fs.readFileSync(path.join(dir, f));
  const config = cli.identity(JSON.parse(fs.readFileSync('Release.json')));
  const { report, manifest } = verifyPackage(dir, config);
  assert.equal(report.tool, 'npm pack');
  if (args.includes('--public')) {
    const base = 'https://github.com/' + config.repository + '/releases/download/v' + config.version + '/';
    const assets = new Map(cli.bundledFiles(manifest).map(file => [file, file]));
    assets.set('token-receipt-' + config.version + '.tgz', 'candidate.tgz');
    for (const [name, local] of assets) {
      const expected = read(local);
      const remote = await afterPublication(() => download(new URL(base + name), expected.length));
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
module.exports = { allowed, verifyPackage };

if (require.main === module) verify().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
