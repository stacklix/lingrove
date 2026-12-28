import { readFile, writeFile, mkdir, cp, rm, rename, mkdtemp, readdir, realpath } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { setTimeout as delay } from 'node:timers/promises';
import path from 'node:path';
import { moduleBuildVersion } from './build-version.mjs';
const root = path.resolve(import.meta.dirname, '..');
const siteBase = (process.env.MODULE_BASE_URL || 'https://lingrove.stackli.me').replace(/\/$/, '');
if (new URL(siteBase).protocol !== 'https:') throw new Error('MODULE_BASE_URL must use HTTPS');
const names = JSON.parse(await readFile(path.join(root, 'modules.json'), 'utf8'));
const modules = [];
const version = moduleBuildVersion();
const snapshot = process.env.MODULE_CHANNEL !== 'release';
const packageZip = !process.argv.includes('--no-zip');
if (!snapshot && !packageZip) throw new Error('Release builds require ZIP packages');
const outputRoot = path.join(root, 'dist', ...(snapshot ? ['snapshot'] : []));
const base = snapshot ? `${siteBase}/snapshot` : siteBase;
await mkdir(outputRoot, { recursive: true });
if (snapshot) await rename(path.join(root, 'dist/app'), path.join(outputRoot, 'app'));
await rm(path.join(root, 'ios/Lingrove/Resources/BuiltinModules'), {
  recursive: true,
  force: true,
});
if (packageZip) await mkdir(path.join(outputRoot, 'packages'), { recursive: true });
const builtinHashes = {};
for (const name of names) {
  const manifest = JSON.parse(
    await readFile(path.join(root, 'app', name, 'manifest.json'), 'utf8'),
  );
  manifest.version = version;
  if (!/^[a-z0-9][a-z0-9-]{0,63}$/.test(manifest.id)) throw new Error('Invalid module identity');
  if (manifest.id !== name) throw new Error('Module ID must match its directory name');
  const output = path.join(outputRoot, 'app', name);
  await writeFile(path.join(output, 'manifest.json'), JSON.stringify(manifest, null, 2));
  const metadata = {
    ...manifest,
    webUrl: `${base}/app/${name}/${manifest.entry}`,
  };
  if (packageZip) {
    const archive = `${manifest.id}-${manifest.version}.zip`;
    const zipPath = path.join(outputRoot, 'packages', archive);
    const result = spawnSync(
      process.env.PYTHON || 'python3',
      [path.join(root, 'scripts/stored-zip.py'), output, zipPath],
      {
        stdio: 'inherit',
      },
    );
    if (result.status !== 0) throw new Error('ZIP packaging failed');
    const data = await readFile(zipPath);
    Object.assign(metadata, {
      downloadUrl: `${base}/packages/${archive}`,
      size: data.length,
      sha256: createHash('sha256').update(data).digest('hex'),
    });
  }
  if (packageZip) builtinHashes[manifest.id] = metadata.sha256;
  modules.push(metadata);
  const builtin = path.join(root, 'ios/Lingrove/Resources/BuiltinModules', manifest.id);
  await rm(builtin, { recursive: true, force: true });
  await mkdir(path.dirname(builtin), { recursive: true });
  await cp(output, builtin, { recursive: true });
}
await writeFile(
  path.join(root, 'ios/Lingrove/Resources/BuiltinModuleHashes.json'),
  JSON.stringify(builtinHashes, null, 2),
);
await writeFile(
  path.join(outputRoot, snapshot ? 'catalog.snapshot.json' : 'catalog.json'),
  JSON.stringify({ modules }, null, 2),
);
// Remove obsolete generated artifacts from builds using the old catalog format.
await rm(path.join(root, 'dist/public-key.txt'), { force: true });
await rm(path.join(root, 'dist/catalog.preview.json'), { force: true });
const homepage = await readFile(path.join(root, 'index.html'), 'utf8');
await writeFile(
  path.join(outputRoot, 'index.html'),
  snapshot ? homepage.replaceAll('href="./ios/"', 'href="../ios/"') : homepage,
);
if (snapshot)
  await writeFile(
    path.join(root, 'dist/index.html'),
    '<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=./snapshot/"><title>Lingrove</title><a href="./snapshot/">Lingrove</a></html>\n',
  );
await writeFile(path.join(root, 'dist/.nojekyll'), '');
// GitHub project domains use their default hostname; custom domains need CNAME.
const hostname = new URL(base).hostname;
if (!hostname.endsWith('.github.io'))
  await writeFile(path.join(root, 'dist/CNAME'), hostname + '\n');

if (snapshot) {
  // Serve only completed snapshots while dist is being rebuilt.
  const cache = path.join(await realpath(root), 'build', 'debug-site');
  await mkdir(cache, { recursive: true });
  if (await realpath(cache) !== cache) throw new Error('Debug snapshot cache must be inside the project');
  const current = path.join(cache, 'current');
  const previous = await readFile(current, 'utf8').catch((error) => {
    if (error.code === 'ENOENT') return '';
    throw error;
  });
  const generation = await mkdtemp(path.join(cache, 'site-'));
  const name = path.basename(generation);
  const marker = path.join(cache, `${name}.tmp`);
  try {
    await cp(path.join(root, 'dist'), generation, { recursive: true });
    await writeFile(marker, name);
    for (let attempt = 0; ; attempt += 1) {
      try {
        await rename(marker, current);
        break;
      } catch (error) {
        if (attempt === 9 || !['EACCES', 'EBUSY', 'EPERM'].includes(error.code)) throw error;
        await delay(25);
      }
    }
  } catch (error) {
    await rm(marker, { force: true });
    if (await realpath(generation) === generation) await rm(generation, { recursive: true, force: true });
    throw error;
  }
  for (const entry of await readdir(cache, { withFileTypes: true })) {
    if (!entry.isDirectory() || !/^site-[a-zA-Z0-9]{6}$/.test(entry.name) ||
        entry.name === name || entry.name === previous) continue;
    const retired = path.join(cache, entry.name);
    if (await realpath(retired) !== retired) continue;
    // Windows can keep old files open until their requests finish.
    await rm(retired, { recursive: true, force: true }).catch((error) => {
      console.warn(`Could not remove old debug snapshot ${entry.name}: ${error.message}`);
    });
  }
}
console.log(
  `Built ${modules.length} module(s), static catalog${packageZip ? ', ZIP archives' : ''} and native bundled resources.`,
);
