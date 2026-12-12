import { test } from 'node:test';
import assert from 'node:assert/strict';
import { build } from '../apps/pwa/node_modules/esbuild/lib/main.js';
import { fileURLToPath } from 'node:url';

// Exercise the real PWA API wrappers and state machine, replacing only the transport boundary.
// Shared crypto/receiver tests independently cover that boundary's encrypted protocol.
const root = fileURLToPath(new URL('../', import.meta.url));
const bundled = await build({
  stdin: { contents: "export { ApiService } from './apps/pwa/src/services/api'; export { ConnectionStateMachine } from './apps/pwa/src/services/stateMachine';", resolveDir: root },
  bundle: true, platform: 'node', format: 'esm', write: false,
  plugins: [{ name: 'controlled-peer-transport', setup(builder) {
    builder.onResolve({ filter: /pairing-client\/client$/ }, () => ({ path: 'transport', namespace: 'test' }));
    builder.onLoad({ filter: /.*/, namespace: 'test' }, () => ({ contents: `
      export const remoteCommand = (...args) => globalThis.__pwaTransport.command(...args);
      export const uploadRemote = (...args) => globalThis.__pwaTransport.upload(...args);
      export const getDeviceRoute = () => 'direct_p2p';
    ` }));
  } }],
});
const { ApiService, ConnectionStateMachine } = await import('data:text/javascript;base64,' + Buffer.from(bundled.outputFiles[0].contents).toString('base64'));
const record = service => ({ deviceId: 'phone', deviceName: 'Computer', desktopEndpoint: service,
  desktopFingerprint: 'pinned-key', accessToken: '', pairedAt: Date.now(),
  remote: { service, deviceId: 'phone', desktopPublicKey: 'pinned-key', identity: {}, deviceToken: '', name: 'Computer' } });

function setup(t) {
  const originalWindow = globalThis.window, originalDriver = globalThis.__pwaTransport;
  const timers = new Map(); let serial = 0;
  globalThis.window = { setInterval: callback => { const id = ++serial; timers.set(id,callback); return id; } };
  // Production stopHeartbeat uses the browser-global clearInterval.
  const originalClear = globalThis.clearInterval;
  globalThis.clearInterval = id => timers.delete(id);
  const calls = []; let online = true;
  globalThis.__pwaTransport = {
    command: async (device, command) => {
      calls.push({ device, command });
      if (!online) throw new Error('Computer unreachable');
      if (command.type === 'ping') return { connected: true };
      if (command.type === 'start_generation') return { jobId: 'actual-command-job' };
      return { jobId: command.jobId, state: 'running', progressPercent: 37.5 };
    },
    upload: async (device, file, progress, options) => { calls.push({ device, file, options }); progress?.(100); return { transfer: 'verified-receipt' }; },
  };
  t.after(() => { globalThis.window = originalWindow; globalThis.__pwaTransport = originalDriver; globalThis.clearInterval = originalClear; });
  return { calls, setOnline(value) { online = value; }, tick: async () => { for (const callback of [...timers.values()]) await callback(); } };
}

test('saved peer pairing reaches encrypted heartbeat, upload and generation through actual PWA service wrappers', async t => {
  const control = setup(t); const device = record('peer://genie3d-v1');
  const machine = new ConnectionStateMachine(device); t.after(() => machine.disconnect());
  let lastMessage;
  machine.addListener((_status,message) => { lastMessage = message; });
  assert.equal(machine.getStatus(), 'paired_offline');
  await machine.connect();
  assert.equal(machine.getStatus(), 'connected_remote');
  assert.equal(control.calls[0].command.type, 'ping');
  assert.equal(control.calls[0].device, device.remote);
  const file = new File(['photo'], 'photo.jpg', { type: 'image/jpeg' });
  assert.deepEqual(await ApiService.uploadImage(device, 'session', file, 'hash'), { photoId: 'verified-receipt', status: 'stored' });
  assert.equal((await ApiService.startRemoteGeneration(device, ['verified-receipt'])).jobId, 'actual-command-job');
  assert.equal((await ApiService.fetchJobStatus(device, 'actual-command-job')).progressPercent, 37.5);
  control.setOnline(false); await control.tick(); assert.equal(machine.getStatus(), 'reconnecting');
  assert.equal(lastMessage, 'Computer unreachable');
  await control.tick(); assert.equal(machine.getStatus(), 'paired_offline');
  control.setOnline(true); await control.tick(); assert.equal(machine.getStatus(), 'connected_remote');
  assert.equal(lastMessage, undefined);
});

test('direct HTTPS still delegates, unsupported old broker records remain offline without any transport call', async t => {
  const control = setup(t);
  assert.equal(await ApiService.verifyHeartbeat(record('direct:https://computer.example')), true);
  const count = control.calls.length;
  for (const service of ['https://old-broker.example', 'peer://unrecognized', 'http://insecure.example']) {
    const device = record(service);
    assert.equal(await ApiService.verifyHeartbeat(device), false);
    await assert.rejects(ApiService.startRemoteGeneration(device, ['one']), /Pair|unsupported|disabled/i);
    await assert.rejects(ApiService.uploadImage(device, '', new File(['x'], 'x.jpg'), ''), /Pair|unsupported|disabled/i);
  }
  assert.equal(control.calls.length, count);
});

test('heartbeat and upload do not pass directOnly: true so cellular tunnel works and transferId forwards', async t => {
  const control = setup(t);
  const device = record('peer://genie3d-v1');
  assert.equal(await ApiService.verifyHeartbeat(device), true);
  const pingCall = control.calls.find(c => c.command?.type === 'ping');
  assert.ok(pingCall);
  assert.notEqual(pingCall.command.directOnly, true);

  const file = new File(['photo'], 'cell.jpg', { type: 'image/jpeg' });
  await ApiService.uploadImage(device, 'session', file, 'hash', undefined, { transferId: 'tx-cellular-1' });
  const uploadCall = control.calls.find(c => c.file === file);
  assert.ok(uploadCall);
  assert.notEqual(uploadCall.options?.directOnly, true);
  assert.equal(uploadCall.options?.transferId, 'tx-cellular-1');
});

test('network exception in connect() transitions to paired_offline (never stuck in connection_failed) and auto-recovers', async t => {
  const control = setup(t);
  const device = record('peer://genie3d-v1');
  const originalVerify = ApiService.verifyHeartbeat;
  let throwOnConnect = true;
  ApiService.verifyHeartbeat = async (...args) => {
    if (throwOnConnect) throw new Error('Network request failed');
    return originalVerify(...args);
  };
  t.after(() => { ApiService.verifyHeartbeat = originalVerify; });

  const machine = new ConnectionStateMachine(device);
  t.after(() => machine.disconnect());
  const seen = [];
  let lastMessage;
  machine.addListener((status, message) => { seen.push(status); lastMessage = message; });

  await machine.connect();
  assert.equal(machine.getStatus(), 'paired_offline');
  assert.equal(seen.includes('connection_failed'), false);
  assert.equal(lastMessage, 'Network request failed');

  throwOnConnect = false;
  control.setOnline(true);
  await control.tick();
  assert.equal(machine.getStatus(), 'connected_remote');
  assert.equal(lastMessage, undefined);
});

test('environment online and visibilitychange listeners reconnect from paired_offline and clean up on disconnect', async t => {
  const control = setup(t);
  const windowListeners = new Map();
  const docListeners = new Map();
  const originalDoc = globalThis.document;
  globalThis.window.addEventListener = (type, fn) => windowListeners.set(type, fn);
  globalThis.window.removeEventListener = (type, fn) => { if (windowListeners.get(type) === fn) windowListeners.delete(type); };
  globalThis.document = {
    hidden: false,
    addEventListener: (type, fn) => docListeners.set(type, fn),
    removeEventListener: (type, fn) => { if (docListeners.get(type) === fn) docListeners.delete(type); },
  };
  t.after(() => { globalThis.document = originalDoc; });

  const device = record('peer://genie3d-v1');
  const machine = new ConnectionStateMachine(device);
  control.setOnline(false);
  await machine.connect();
  assert.equal(machine.getStatus(), 'paired_offline');

  control.setOnline(true);
  await windowListeners.get('online')?.();
  // Wait microtasks for async connect() triggered by event listener
  await new Promise(r => setTimeout(r, 10));
  assert.equal(machine.getStatus(), 'connected_remote');

  machine.disconnect();
  assert.equal(windowListeners.size, 0);
  assert.equal(docListeners.size, 0);
});


test('expired or locked sessions block reconnect and periodic heartbeat before sending', async t => {
  const control = setup(t);
  let permitted = false, verified = 0;
  const machine = new ConnectionStateMachine(record('peer://genie3d-v1'), {
    permitsConnection: () => permitted,
    onContact: () => verified++,
  });
  t.after(() => machine.disconnect());
  await machine.connect();
  assert.equal(control.calls.length, 0);
  permitted = true;
  await machine.connect();
  assert.equal(verified, 1);
  permitted = false;
  await control.tick();
  assert.equal(control.calls.length, 1);
});
