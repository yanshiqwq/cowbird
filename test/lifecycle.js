'use strict';
const { test, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const home = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'cowbird-test-'));
process.env.COWBIRD_HOME = home;
after(() => fs.rmSync(home, { recursive: true, force: true }));
const cfg = require('../lib/config');
const { Keepalive } = require('../lib/platform/workbuddy/lib/keepalive');
const { Acp } = require('../lib/platform/workbuddy/lib/acp');

test('readConfig isolates nested defaults', () => {
  const first = cfg.readConfig();
  const original = first.renew.always;
  first.renew.always = !original;
  assert.equal(cfg.readConfig().renew.always, original);
});

test('invalid input never becomes an empty writable config', () => {
  for (const bad of ['{', 'null', '[]']) {
    fs.writeFileSync(cfg.PATHS.config, bad);
    assert.throws(() => cfg.writeConfig({ platform: 'test' }), /cowbird.json/);
    assert.equal(fs.readFileSync(cfg.PATHS.config, 'utf8'), bad);
  }
  fs.unlinkSync(cfg.PATHS.config);
});

test('newContext failure closes the launched browser', async t => {
  const failure = new Error('context failed');
  const close = t.mock.fn(async () => {});
  process.env.COWBIRD_BROWSER = process.execPath;
  process.env.COWBIRD_PW_MODULE = __filename;
  module.exports.chromium = { launch: async () => ({
    newContext: async () => { throw failure; }, close,
  }) };
  await assert.rejects(require('../lib/browser').launchEphemeral(), failure);
  assert.equal(close.mock.callCount(), 1);
});

function stub(t, connect) {
  const kp = new Keepalive({ sessionId: 'local' });
  const loop = t.mock.method(Acp.prototype, 'loop', async () => kp.stop());
  const close = t.mock.method(Acp.prototype, 'close', async () => {});
  t.mock.method(Acp.prototype, 'connect', connect);
  return { kp, loop, close };
}

test('stop during connect aborts and never enters loop', async t => {
  let aborted;
  const { kp, loop, close } = stub(t, async function () {
    this._ac = new AbortController();
    kp.stop();
    aborted = this._ac.signal.aborted;
    this.connId = 'late';
    return {};
  });
  await kp.start();
  assert.equal(loop.mock.callCount(), 0);
  assert.equal(aborted, true);
  assert.equal(close.mock.callCount(), 1);
});

test('stop during reload prevents connect', async t => {
  const { kp } = stub(t, async () => ({ status: 200 }));
  kp.opts.reload = async () => { kp.stop(); };
  kp.opts.reconnectMs = 1;
  await kp.start();
  assert.equal(Acp.prototype.connect.mock.callCount(), 0);
});

test('missing connection id counts and closes once', async t => {
  const { kp, close } = stub(t, async () => ({ status: 200 }));
  kp.backoffMs = () => { kp.stop(); return 1; };
  await kp.start();
  assert.equal(close.mock.callCount(), 1);
  assert.equal(kp._shortSessions, 1);
});

const read = file => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');

test('Compose delegates orphan reaping to init', () => {
  const daemon = read('docker-compose.yml').split(/^  daemon:$/m)[1].split(/^  \S/m)[0];
  assert.match(daemon, /^    init: true$/m);
});

test('full installs and verifies the optional browser driver', () => {
  const full = read('Dockerfile').split(/^FROM base AS full$/m)[1];
  assert.match(full, /npm ci .*--include=optional/);
  assert.match(full, /require\('playwright-core'\)/);
});
