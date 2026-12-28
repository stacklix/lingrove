#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const usage = `构建并安装当前 Lingrove 到 iPhone/iPad（Debug）。

用法：
  npm run ios:install
  npm run ios:install -- --list
  npm run ios:install -- --device <设备名称、UDID 或 Identifier>
  npm run ios:install -- --team <Apple Development Team ID>

需要可用的 xcodebuild、xcrun devicectl 命令、开发签名和已配对设备。
默认先编译，再查询设备；没有匹配设备或查询超时时保留 Debug App 并跳过安装。
多台已配对设备时请使用 --device。--list 只查询设备，不编译。
构建会自动更新内置子应用；产物保留在 build/ios-device/。`;

export function main(argv = process.argv.slice(2), {
  projectRoot = root, spawn = spawnSync, log = console.log,
} = {}) {
  let deviceQuery;
  let team;
  let listOnly = false;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') { log(usage); return; }
    if (arg === '--list') listOnly = true;
    else if (arg === '--device' || arg === '--team') {
      const value = argv[++i];
      if (!value || value.startsWith('--')) throw new Error(`${arg} 缺少参数。`);
      if (arg === '--device') deviceQuery = value;
      else team = value;
    } else throw new Error(`未知参数：${arg}\n${usage}`);
  }
  function run(command, args, timeout) {
    const result = spawn(command, args, { cwd: projectRoot, stdio: 'inherit',
      ...(timeout === undefined ? {} : { timeout }) });
    if (result.error) {
      const error = new Error(`无法运行 ${command}：${result.error.message}`);
      error.code = result.error.code;
      throw error;
    }
    if (result.status !== 0) throw new Error(`${command} 执行失败（${result.signal ?? result.status}），已停止后续操作。`);
  }
  const tempRoot = realpathSync(tmpdir());
  const temp = mkdtempSync(join(tempRoot, 'lingrove-install-'));
  try {
    const derivedData = join(projectRoot, 'build', 'ios-device');
    const app = join(derivedData, 'Build', 'Products', 'Debug-iphoneos', 'Lingrove.app');
    if (!listOnly) {
      log('\n正在编译 Lingrove（Debug），无需连接设备…');
      run('python3', ['scripts/build-number.py', '--local']);
      run('xcodebuild', ['-project', join(projectRoot, 'ios', 'Lingrove.xcodeproj'), '-scheme', 'Lingrove',
        '-configuration', 'Debug', '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS', '-derivedDataPath', derivedData,
        '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration',
        ...(team ? [`DEVELOPMENT_TEAM=${team}`] : []), 'build']);
      if (!existsSync(app)) throw new Error(`未找到构建产物：${app}`);
      log(`\n已编译 Lingrove（Debug）。\nApp：${app}`);
    }
    const devicesFile = join(temp, 'devices.json');
    try {
      run('xcrun', ['devicectl', 'list', 'devices', '--timeout', '30', '--json-output', devicesFile], 30_000);
    } catch (error) {
      if (!listOnly && error.code === 'ETIMEDOUT') {
        log('设备检查超时，已跳过安装；编译产物已保留。');
        return;
      }
      throw error;
    }
    const payload = JSON.parse(readFileSync(devicesFile, 'utf8'));
    const devices = (payload.result?.devices ?? []).filter((device) =>
      ['iPhone', 'iPad'].includes(device.hardwareProperties?.deviceType) &&
      device.hardwareProperties?.reality === 'physical' && device.connectionProperties?.pairingState === 'paired');
    if (listOnly) return;
    const matches = deviceQuery ? devices.filter((device) =>
      [device.identifier, device.hardwareProperties.udid, device.deviceProperties?.name].includes(deviceQuery)) : devices;
    if (!matches.length) {
      log('没有匹配的已配对 iPhone/iPad，已跳过安装；编译产物已保留。');
      return;
    }
    if (matches.length > 1) throw new Error('有多台匹配设备，请用 --device 指定唯一 Identifier。');
    const device = matches[0];
    if (device.deviceProperties?.developerModeStatus === 'disabled') throw new Error('请在手机上开启开发者模式。');
    const udid = device.hardwareProperties.udid;
    if (!udid) throw new Error('设备缺少 UDID，请重新连接设备后重试。');
    log(`\n正在安装 Debug 应用到 ${device.deviceProperties?.name ?? udid}…`);
    run('xcrun', ['devicectl', 'device', 'install', 'app', '--device', device.identifier, app, '--timeout', '120']);
    log(`\n已安装 Lingrove（Debug）到 ${device.deviceProperties?.name ?? udid}。\n产物：${app}`);
  } finally {
    const actual = realpathSync(temp);
    if (dirname(actual) !== tempRoot || !basename(actual).startsWith('lingrove-install-')) throw new Error('临时目录路径异常，已停止清理。');
    rmSync(actual, { recursive: true, force: true });
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { main(); }
  catch (error) { console.error(`\n安装失败：${error.message}`); process.exitCode = 1; }
}
