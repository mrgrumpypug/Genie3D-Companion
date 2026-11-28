import { test } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { build } from '../apps/pwa/node_modules/esbuild/lib/main.js';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));

const bundled = await build({
  stdin: {
    contents: `
      export {
        PREVIEW_3D_CACHE_MAX_ENTRIES,
        PREVIEW_3D_CACHE_MAX_BYTES,
        LRUPolicy,
        IndexedDbPreview3DCache,
      } from './apps/pwa/src/services/preview3dCache';
      export {
        PREVIEW_3D_MAX_BYTES,
        DEFAULT_PREVIEW_EDIT_STATE,
      } from './packages/pairing-client/workspace';
      export {
        fetchPreview3d,
        sendPreviewEdit,
      } from './packages/pairing-client/workspaceClient';
    `,
    resolveDir: root,
  },
  bundle: true,
  platform: 'node',
  format: 'esm',
  write: false,
  plugins: [
    {
      name: 'mock-transport-boundary',
      setup(builder) {
        builder.onResolve({ filter: /(\/|\\|\.)client$/ }, args => {
          if (args.path === './client' || args.path.endsWith('pairing-client/client')) {
            return { path: 'mock-client', namespace: 'test' };
          }
          return undefined;
        });
        builder.onLoad({ filter: /.*/, namespace: 'test' }, () => ({
          contents: `
            export const remoteCommand = async (...args) => globalThis.__previewCacheTransport.command(...args);
            export const uploadRemote = async () => ({ transfer: 'noop' });
            export const getDeviceRoute = () => globalThis.__previewCacheRoute || 'direct_p2p';
          `,
        }));
      },
    },
  ],
});

const {
  PREVIEW_3D_CACHE_MAX_ENTRIES,
  PREVIEW_3D_CACHE_MAX_BYTES,
  LRUPolicy,
  IndexedDbPreview3DCache,
  PREVIEW_3D_MAX_BYTES,
  DEFAULT_PREVIEW_EDIT_STATE,
  fetchPreview3d,
  sendPreviewEdit,
} = await import('data:text/javascript;base64,' + Buffer.from(bundled.outputFiles[0].contents).toString('base64'));

function createMemoryIdbFactory() {
  const stores = new Map();
  const makeRequest = executor => {
    const req = { result: undefined, error: null, onsuccess: null, onerror: null, onupgradeneeded: null };
    queueMicrotask(() => {
      try {
        req.result = executor(req);
        req.onsuccess?.();
      } catch (err) {
        req.error = err;
        req.onerror?.();
      }
    });
    return req;
  };

  return {
    open(name) {
      const req = { result: undefined, error: null, onsuccess: null, onerror: null, onupgradeneeded: null };
      queueMicrotask(() => {
        if (!stores.has(name)) {
          stores.set(name, new Map());
        }
        const storeMap = stores.get(name);
        const db = {
          objectStoreNames: { contains: () => true },
          createObjectStore: () => ({ createIndex: () => {} }),
          transaction: () => {
            const tx = { oncomplete: null, onerror: null, onabort: null };
            const finish = () => queueMicrotask(() => tx.oncomplete?.());
            return {
              ...tx,
              set oncomplete(fn) {
                tx.oncomplete = fn;
                finish();
              },
              get oncomplete() {
                return tx.oncomplete;
              },
              objectStore: () => ({
                get: key => makeRequest(() => storeMap.get(key)),
                put: val => makeRequest(() => { storeMap.set(val.sha256, val); }),
                delete: key => makeRequest(() => { storeMap.delete(key); }),
                clear: () => makeRequest(() => { storeMap.clear(); }),
                getAll: () => makeRequest(() => [...storeMap.values()]),
              }),
            };
          },
        };
        req.result = db;
        req.onupgradeneeded?.();
        req.onsuccess?.();
      });
      return req;
    },
  };
}

function sha256Hex(bytes) {
  return crypto.createHash('sha256').update(bytes).digest('hex');
}

function makeMeta(sha256, size) {
  return {
    id: 'mesh-1',
    revision: 1,
    sha256,
    size,
    triangles: 4200,
    format: 'glb',
    editState: { ...DEFAULT_PREVIEW_EDIT_STATE },
  };
}

test('LRUPolicy & IndexedDbPreview3DCache enforce 32-entry and 64-MiB limits and reject >3.5MiB entries', async () => {
  assert.equal(PREVIEW_3D_CACHE_MAX_ENTRIES, 32);
  assert.equal(PREVIEW_3D_CACHE_MAX_BYTES, 64 * 1024 * 1024);

  const evictCount = LRUPolicy.selectEvictions(
    [
      { sha256: 'a'.repeat(64), size: 100, lastAccessedAt: 10 },
      { sha256: 'b'.repeat(64), size: 100, lastAccessedAt: 20 },
      { sha256: 'c'.repeat(64), size: 100, lastAccessedAt: 30 },
    ],
    { sha256: 'd'.repeat(64), size: 100 },
    3,
    1024,
  );
  assert.deepEqual(evictCount, ['a'.repeat(64)]);

  const evictBytes = LRUPolicy.selectEvictions(
    [
      { sha256: 'a'.repeat(64), size: 400, lastAccessedAt: 10 },
      { sha256: 'b'.repeat(64), size: 400, lastAccessedAt: 20 },
    ],
    { sha256: 'c'.repeat(64), size: 500 },
    10,
    1000,
  );
  assert.deepEqual(evictBytes, ['a'.repeat(64)]);

  const cache = new IndexedDbPreview3DCache({
    maxEntries: 3,
    maxBytes: 1024,
    indexedDBFactory: createMemoryIdbFactory(),
  });

  const oversized = new Uint8Array(PREVIEW_3D_MAX_BYTES + 1);
  await assert.rejects(
    cache.set(sha256Hex(oversized), oversized, makeMeta(sha256Hex(oversized), oversized.byteLength)),
    /exceeds allowed limit/,
  );

  const entries = [1, 2, 3].map(n => {
    const bytes = new Uint8Array(256).fill(n);
    return { bytes, sha: sha256Hex(bytes) };
  });
  for (let i = 0; i < entries.length; i++) {
    await cache.set(entries[i].sha, entries[i].bytes, makeMeta(entries[i].sha, 256));
    await new Promise(r => setTimeout(r, 5));
  }
  // Touch entry 0 so entry 1 becomes LRU
  assert.ok(await cache.get(entries[0].sha));
  await new Promise(r => setTimeout(r, 5));

  const bytes4 = new Uint8Array(256).fill(4);
  const sha4 = sha256Hex(bytes4);
  await cache.set(sha4, bytes4, makeMeta(sha4, 256));

  const stats = await cache.stats();
  assert.equal(stats.backend, 'indexeddb');
  assert.equal(stats.count, 3);
  assert.ok(await cache.get(entries[0].sha));
  assert.equal(await cache.get(entries[1].sha), null);
  assert.ok(await cache.get(sha4));

  await cache.clear();
  assert.equal((await cache.stats()).count, 0);
});

test('fetchPreview3d caches verified GLB on miss and serves 0-RPC hit on revisit', async t => {
  const origTransport = globalThis.__previewCacheTransport;
  const origRoute = globalThis.__previewCacheRoute;
  t.after(() => {
    globalThis.__previewCacheTransport = origTransport;
    globalThis.__previewCacheRoute = origRoute;
  });

  const glb = new Uint8Array(30000);
  glb.set([0x67, 0x6c, 0x54, 0x46], 0); // "glTF"
  for (let i = 4; i < glb.length; i++) glb[i] = i & 0xff;
  const sha = sha256Hex(glb);
  const preview = makeMeta(sha, glb.byteLength);

  let rpcCalls = 0;
  globalThis.__previewCacheRoute = 'direct_p2p';
  globalThis.__previewCacheTransport = {
    command: async (_device, cmd) => {
      rpcCalls++;
      assert.equal(cmd.type, 'workspace_preview_3d');
      const slice = glb.subarray(cmd.offset, cmd.offset + cmd.length);
      return {
        asset: {
          bytes: Buffer.from(slice).toString('base64'),
          offset: cmd.offset,
          total: glb.byteLength,
          mime: 'model/gltf-binary',
          sha256: sha,
        },
      };
    },
  };

  const cache = new IndexedDbPreview3DCache({ indexedDBFactory: null }); // exercise memory fallback too
  const device = { service: 'peer://genie3d-v1', deviceId: 'd1', desktopPublicKey: 'pk', identity: {}, deviceToken: '', name: 'PC' };

  const miss = await fetchPreview3d(device, preview, { cache });
  assert.equal(miss.fromCache, false);
  assert.equal(miss.sha256, sha);
  assert.deepEqual(miss.bytes, glb);
  assert.ok(rpcCalls >= 2);

  const callsAfterMiss = rpcCalls;
  const hit = await fetchPreview3d(device, preview, { cache });
  assert.equal(hit.fromCache, true);
  assert.deepEqual(hit.bytes, glb);
  assert.equal(rpcCalls, callsAfterMiss);
});

test('sendPreviewEdit validates all 10 PreviewEditOp payloads and handles conflict recovery', async t => {
  const origTransport = globalThis.__previewCacheTransport;
  t.after(() => {
    globalThis.__previewCacheTransport = origTransport;
  });

  const seenEdits = [];
  let conflictMode = false;

  globalThis.__previewCacheTransport = {
    command: async (_device, cmd) => {
      assert.equal(cmd.type, 'workspace_action');
      assert.equal(cmd.action, 'preview_edit');
      const parsed = JSON.parse(cmd.value);
      seenEdits.push(parsed);
      return {
        conflict: conflictMode,
        message: conflictMode ? 'Workspace changed' : undefined,
        workspace: {
          protocol: 1,
          revision: 'epoch:2',
          project: 'Test',
          mode: 'Single',
          stage: 'Result',
          prompt: '',
          inputs: [],
          fields: [],
          actions: [],
          notice: '',
          busy: false,
          preview3d: makeMeta('a'.repeat(64), 1024),
        },
      };
    },
  };

  const device = { service: 'peer://genie3d-v1', deviceId: 'd1', desktopPublicKey: 'pk', identity: {}, deviceToken: '', name: 'PC' };
  const ops = [
    { op: 'rotate_x', degrees: 15 },
    { op: 'rotate_y', degrees: 90 },
    { op: 'rotate_z', degrees: -90 },
    { op: 'auto_level' },
    { op: 'reset_orientation' },
    { op: 'toggle_textures', enabled: false },
    { op: 'toggle_wireframe', enabled: true },
    { op: 'toggle_spin', enabled: true },
    { op: 'set_lighting', lighting: 'dramatic' },
    { op: 'set_material', materialPreset: 'clay', tintHex: '#60A5FA' },
  ];

  for (const edit of ops) {
    const reply = await sendPreviewEdit(device, { revision: 'epoch:1', selectedIds: [], edit });
    assert.equal(reply.conflict, false);
  }
  assert.equal(seenEdits.length, 10);

  conflictMode = true;
  const conflictReply = await sendPreviewEdit(device, {
    revision: 'epoch:1',
    selectedIds: [],
    edit: { op: 'set_lighting', lighting: 'soft' },
  });
  assert.equal(conflictReply.conflict, true);
  assert.equal(conflictReply.workspace.revision, 'epoch:2');
});
