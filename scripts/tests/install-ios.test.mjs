import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { test } from 'node:test';
import { main } from '../install-ios.mjs';

const phone = { identifier: 'DEVICE-ID', hardwareProperties: {
  deviceType: 'iPhone', reality: 'physical', udid: '00008110-0011223344556677',
}, connectionProperties: { pairingState: 'paired' }, deviceProperties: { name: 'Fixture Phone' } };

function fixture(t) {
  const tempRoot = realpathSync(tmpdir());
  const projectRoot = mkdtempSync(join(tempRoot, 'lingrove-install-test-'));
  t.after(() => {
    const actual = realpathSync(projectRoot);
    assert.equal(dirname(actual), tempRoot);
    assert.ok(basename(actual).startsWith('lingrove-install-test-'));
    rmSync(actual, { recursive: true, force: true });
  });
  const app = join(projectRoot, 'build', 'ios-device', 'Build', 'Products', 'Debug-iphoneos', 'Lingrove.app');
  const calls = [], output = [];
  const state = { devices: [phone], buildFailure: false, missingApp: false, timeout: false, installFailure: false };
  const spawn = (command, args, options) => {
    calls.push({ command, args, options });
    if (command === 'python3') {
      assert.deepEqual(args, ['scripts/build-number.py', '--local']);
    } else if (command === 'xcodebuild') {
      if (state.buildFailure) return { status: 65 };
      if (!state.missingApp) mkdirSync(app, { recursive: true });
    } else if (command === 'xcrun' && args[1] === 'list') {
      if (state.timeout) return { error: Object.assign(new Error('timed out'), { code: 'ETIMEDOUT' }) };
      writeFileSync(args[args.indexOf('--json-output') + 1], JSON.stringify({ result: { devices: state.devices } }));
    } else if (command === 'xcrun' && args[1] === 'device' && args[2] === 'install') {
      if (state.installFailure) return { status: 1 };
    } else throw new Error(`Unexpected command: ${command} ${args.join(' ')}`);
    return { status: 0 };
  };
  return { app, state, calls, output, context: { projectRoot, spawn, log: (value) => output.push(value) } };
}

test('compiles for generic iOS before querying devices and installing', (t) => {
  const f = fixture(t);
  main(['--device', phone.deviceProperties.name, '--team', 'TEAM'], f.context);
  assert.deepEqual(f.calls.map((c) => c.command), ['python3', 'xcodebuild', 'xcrun', 'xcrun']);
  assert.ok(f.calls[1].args.includes('generic/platform=iOS'));
  assert.ok(f.calls[1].args.includes('DEVELOPMENT_TEAM=TEAM'));
  assert.ok(f.calls[1].args.includes('Debug'));
  assert.ok(f.calls[3].args.includes(phone.identifier));
  assert.ok(f.output.some((line) => line.includes('已安装 Lingrove')));
});

test('no matching device preserves the compiled App and skips installation', (t) => {
  const f = fixture(t);
  for (const devices of [[], [{ ...phone, deviceProperties: { name: 'Another Phone' } }],
    [{ ...phone, connectionProperties: { pairingState: 'unpaired' } }]]) {
    f.calls.length = 0;
    f.state.devices = devices;
    main(['--device', phone.deviceProperties.name], f.context);
    assert.deepEqual(f.calls.map((c) => c.command), ['python3', 'xcodebuild', 'xcrun']);
    assert.ok(existsSync(f.app));
  }
  assert.ok(f.output.some((line) => line.includes('已跳过安装')));
});

test('device query timeout preserves compilation, while list-only timeout remains an error', (t) => {
  const f = fixture(t);
  f.state.timeout = true;
  main([], f.context);
  assert.ok(existsSync(f.app));
  assert.equal(f.calls[2].options.timeout, 30_000);
  assert.ok(f.output.some((line) => line.includes('设备检查超时')));
  assert.ok(!f.output.some((line) => line.includes('已安装 Lingrove')));
  assert.throws(() => main(['--list'], f.context), /无法运行/);
});

test('build failure or missing App stops before device discovery', (t) => {
  const f = fixture(t);
  f.state.buildFailure = true;
  assert.throws(() => main([], f.context), /执行失败/);
  assert.equal(f.calls.length, 2);
  f.calls.length = 0;
  f.state.buildFailure = false;
  f.state.missingApp = true;
  assert.throws(() => main([], f.context), /未找到构建产物/);
  assert.equal(f.calls.length, 2);
});

test('list-only does not compile, and ambiguous devices never install', (t) => {
  const f = fixture(t);
  main(['--list'], f.context);
  assert.deepEqual(f.calls.map((c) => c.command), ['xcrun']);
  f.state.devices = [phone, { ...phone, identifier: 'SECOND-ID' }];
  f.calls.length = 0;
  assert.throws(() => main([], f.context), /多台/);
  assert.equal(f.calls.length, 3);
});

test('failed installation does not print success, and invalid arguments run no commands', (t) => {
  const f = fixture(t);
  f.state.installFailure = true;
  assert.throws(() => main([], f.context), /执行失败/);
  assert.ok(!f.output.some((line) => line.includes('已安装 Lingrove')));
  f.calls.length = 0;
  assert.throws(() => main(['--device'], f.context), /缺少参数/);
  assert.throws(() => main(['--profile-id', 'OLD-ADAPTER-ID'], f.context), /未知参数/);
  assert.equal(f.calls.length, 0);
});
