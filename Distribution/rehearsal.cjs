'use strict';

const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { fixture } = require('./pack.cjs');

const home = os.homedir();
const env = { PATH: process.env.PATH, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: os.tmpdir() + '/' };
const app = path.join(home, 'Applications', 'Token Receipt.app');
const executable = path.join(app, 'Contents', 'MacOS', 'TokenReceipt');
const run = (cmd, args, options = {}) => execFileSync(cmd, args, {
  env, cwd: home, stdio: 'inherit', timeout: 720000, ...options
});
const read = file => fs.readFileSync(file, 'utf8');
const readJSON = file => JSON.parse(read(file));

function installPackage(signing, bundleID, version, build) {
  const out = path.join(home, 'releases', version);
  const config = fixture({ signing, bundleID, out, version, build, requireNpm: true });
  const prefix = path.join(home, 'npm', version);
  fs.mkdirSync(prefix, { recursive: true });
  run('npm', ['install', '--offline', '--prefix', prefix, '--ignore-scripts', '--no-audit', '--no-fund',
    path.join(out, 'candidate.tgz')]);
  const modules = path.join(prefix, 'node_modules');
  const installed = readJSON(path.join(modules, config.package, 'package.json'));
  assert.equal(installed.name, config.package);
  assert.equal(installed.version, version);
  const bin = path.join(modules, '.bin', 'token-receipt');
  assert(fs.lstatSync(bin).isSymbolicLink());
  run(bin, ['--help']);
  const transport = JSON.stringify(path.join(__dirname, 'fixture-transport.cjs'));
  const cli = { ...env, NODE_OPTIONS: '--require=' + transport, RECEIPT_TEST_RELEASE: out };
  const expectRefusal = (args, reason) => {
    const result = spawnSync(bin, [...args, '--no-open'], {
      cwd: home, env: cli, encoding: 'utf8', timeout: 30000
    });
    assert.equal(result.status, 1);
    assert.match(result.stderr, reason);
  };
  expectRefusal(['--binary'], /unavailable|指定渠道/i);
  return {
    config,
    install: () => run(bin, ['--no-open'], { env: cli }),
    refuseDowngrade: () => expectRefusal([], /downgrade|降级/i)
  };
}

function validate(config) {
  run('/usr/bin/codesign', ['--verify', '--deep', '--strict', '--all-architectures', app]);
  assert.deepEqual(readJSON(path.join(app, 'Contents', 'Resources', 'Release.json')), config);
  assert.deepEqual(fs.readdirSync(path.dirname(app)).sort(), ['.token-receipt.lock', path.basename(app)]);
  return fs.statSync(app).ino;
}

function update(mode) {
  fs.writeFileSync(path.join(home, 'mode'), mode);
  run(executable, ['--exercise-update']);
}

async function main() {
  assert.match(path.basename(home), /^token-receipt-rehearsal-/,
    'Run Scripts/test-npm-update.sh to provision a private temporary home.');
  assert.equal(process.env.CFFIXED_USER_HOME, home);
  assert.deepEqual(fs.readdirSync(path.dirname(app)), []);
  assert.equal(process.versions.node.split('.')[0], '24');
  run('npm', ['--version']);
  const { privateKey } = crypto.generateKeyPairSync('ed25519');
  const bundleID = 'local.tokenreceipt.integration.' + crypto.randomUUID().toLowerCase();
  fs.writeFileSync(path.join(home, 'owner'), bundleID, { flag: 'wx' });
  const old = installPackage(privateKey, bundleID, '0.0.1', 1);
  const next = installPackage(privateKey, bundleID, '0.0.2', 2);
  if (process.argv.includes('--packages-only')) return;

  console.log('Installing 0.0.1 from the npm bin');
  old.install();
  const initial = validate(old.config);
  const saved = path.join(home, 'saved.app');
  run('/usr/bin/ditto', [app, saved]);
  console.log('Upgrading via npm and checking repeat install and downgrade');
  next.install();
  const upgraded = validate(next.config);
  assert.notEqual(upgraded, initial);
  next.install();
  old.refuseDowngrade();
  assert.equal(validate(next.config), upgraded);

  fs.renameSync(app, path.join(home, 'upgraded.app'));
  fs.renameSync(saved, app);
  const before = validate(old.config);
  console.log('Rejecting handoff from the new app and verifying atomic rollback');
  update('rollback');
  assert.equal(read(path.join(home, 'rejected')), next.config.version);
  assert.equal(validate(old.config), before);

  console.log('Checking, installing, and handing off to the new app');
  update('upgrade');
  const marker = path.join(home, 'ready');
  for (let i = 0; i < 100 && !fs.existsSync(marker); i++) await delay(100);
  assert.equal(read(marker), next.config.version);
  assert.notEqual(validate(next.config), before);
  console.log('Verified npm and in-app upgrades, downgrade rejection and rollback.');
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
