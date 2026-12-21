'use strict';

// Preloaded only in the npm-installed bin processes. Keep the real command,
// argument parser, download limits, signature checks and installer unchanged.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const https = require('node:https');
const path = require('node:path');
const { EventEmitter } = require('node:events');
const { PassThrough } = require('node:stream');

const root = process.env.RECEIPT_TEST_RELEASE;
const config = JSON.parse(fs.readFileSync(path.join(root, 'fixture.json')));
assert.equal(config.repository, 'offline-demo/token-receipt');
assert.equal(config.bundleID, fs.readFileSync(path.join(process.env.HOME, 'owner'), 'utf8'));
const base = 'https://github.com/' + config.repository + '/releases/download/v' + config.version + '/';
const names = ['manifest.json', 'manifest.json.sig', 'TokenReceipt-' + config.version + '-source.zip'];

https.get = (url, _options, receive) => {
  const file = path.basename(url.pathname);
  assert(names.includes(file) && url.href === base + file);
  const request = new EventEmitter();
  const response = new PassThrough();
  request.destroy = () => response.destroy();
  response.statusCode = 200;
  response.once('close', () => request.emit('close'));
  queueMicrotask(() => {
    receive(response);
    response.end(fs.readFileSync(path.join(root, file)));
  });
  return request;
};
