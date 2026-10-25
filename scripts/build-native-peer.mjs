import { build } from '../apps/pwa/node_modules/esbuild/lib/main.js';
import { mkdir, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const result = await build({ entryPoints: [resolve(root, 'packages/pairing-client/native.ts')], bundle: true, minify: true, write: false, format: 'iife', platform: 'browser', target: ['safari17', 'chrome100'] });
for (const output of ['apps/ios/Genie3DCompanion/PeerAssets', 'apps/android/app/src/main/assets/peer']) {
  const directory = resolve(root, output); await mkdir(directory, { recursive: true });
  await writeFile(resolve(directory, 'peer.js'), result.outputFiles[0].contents);
  await writeFile(resolve(directory, 'index.html'), '<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'self\'; connect-src https: wss://relay.damus.io wss://nos.lol wss://relay.primal.net;"></head><body><script src="peer.js"></script></body></html>');
}
console.log('Shared private peer engine bundled into existing iOS/Android assets.');
