import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createPairingService } from '../src/pairing-server.mjs';
import { generateKeyPairSync } from 'node:crypto';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const pub = () => {
  const jwk = generateKeyPairSync('ec', { namedCurve: 'prime256v1' }).publicKey.export({ format: 'jwk' });
  return Buffer.concat([Buffer.from([4]), Buffer.from(jwk.x, 'base64url'), Buffer.from(jwk.y, 'base64url')]).toString('base64');
};
async function fixture(t, options = {}) {
  const server = createPairingService(options);
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const call = async (path, token = '', body, method, extra = {}) => {
    const response = await fetch(base + path, { method: method || (body ? 'POST' : 'GET'), headers: {
      ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}), ...extra,
    }, body: body ? JSON.stringify(body) : undefined });
    return { status: response.status, body: response.status === 204 ? null : await response.json() };
  };
  const desktop = (await call('/v2/desktops', '', {})).body;
  const dp = `/v2/desktops/${desktop.desktopId}`;
  const code = (await call(`${dp}/codes`, desktop.desktopToken, { publicKey: pub() })).body.code;
  const request = async name => (await call('/v2/requests', '', { code, deviceName: name || 'Phone', publicKey: pub() }));
  return { call, desktop, dp, code, request };
}
test('approval is required; tokens are isolated; one code cannot approve a second device; revoke clears queued data', async t => {
  const { call, desktop: d, dp, request } = await fixture(t);
  const a = (await request('A')).body; const b = (await request('B')).body;
  const ap = `/v2/devices/${a.requestId}`;
  assert.equal((await call(`${dp}/requests`, a.deviceToken)).status, 401);
  assert.equal((await call(`${ap}/messages`, a.deviceToken, { id: 'abcdefghabcdefgh', payload: 'cipher' })).status, 403);
  assert.equal((await call(`${dp}/requests/${a.requestId}/decision`, d.desktopToken, { approved: true })).status, 200);
  assert.equal((await call(`/v2/requests/${b.requestId}`, b.deviceToken)).body.status, 'rejected');
  assert.equal((await request()).status, 404);
  assert.equal((await call(`${dp}/requests/${a.requestId}/decision`, d.desktopToken, { approved: true })).status, 200);
  assert.equal((await call(`${dp}/requests/${a.requestId}/decision`, d.desktopToken, { approved: false })).status, 409);
  assert.equal((await call(`${ap}/status`, b.deviceToken)).status, 401);
  assert.equal((await call(`${ap}/status`, a.deviceToken)).body.connected, true);
  const msg = { id: 'abcdefghabcdefgh', payload: 'opaque ciphertext' };
  assert.equal((await call(`${ap}/messages`, a.deviceToken, msg)).status, 201);
  assert.equal((await call(`${ap}/messages`, a.deviceToken, msg)).status, 200);
  assert.equal((await call(`${dp}/messages`, d.desktopToken)).body[0].payload, msg.payload);
  assert.equal((await call(`${dp}/messages/${msg.id}`, d.desktopToken, { payload: 'encrypted reply' })).status, 200);
  assert.equal((await call(`${dp}/messages/${msg.id}`, d.desktopToken, { payload: 'encrypted reply' })).status, 200);
  assert.equal((await call(`${dp}/messages/${msg.id}`, d.desktopToken, { payload: 'different reply' })).status, 409);
  assert.equal((await call(`${ap}/messages/${msg.id}`, a.deviceToken)).body.payload, 'encrypted reply');
  assert.equal((await call(`${ap}/messages/${msg.id}`, a.deviceToken)).body.payload, 'encrypted reply');
  await call(`${ap}/messages/${msg.id}`, a.deviceToken, undefined, 'DELETE');
  assert.equal((await call(`${ap}/messages/${msg.id}`, a.deviceToken)).status, 404);
  await call(`${dp}/devices/${a.requestId}`, d.desktopToken, undefined, 'DELETE');
  assert.equal((await call(`${ap}/status`, a.deviceToken)).status, 401);
});
test('expiry, code rotation, name/key validation and attempts are bounded', async t => {
  let at = 1000000;
  const { call, dp, desktop: d, request } = await fixture(t, { now: () => at, codeTtl: 1000 });
  assert.equal((await call('/v2/requests', '', { code: 'bad', publicKey: pub(), deviceName: 'A' })).status, 404);
  const pending = (await request()).body;
  at += 1001;
  assert.equal((await request()).status, 404);
  assert.equal((await call(`/v2/requests/${pending.requestId}`, pending.deviceToken)).status, 401);
  const c = (await call(`${dp}/codes`, d.desktopToken, { publicKey: pub() })).body.code;
  assert.equal((await call('/v2/requests', '', { code: c, publicKey: 'invalid', deviceName: 'A' })).status, 400);
  for (let n = 0; n < 12; n++) await call('/v2/requests', '', { code: 'bad', publicKey: pub(), deviceName: 'A' });
  assert.equal((await call('/v2/requests', '', { code: c, publicKey: pub(), deviceName: 'A' })).status, 429);
});
test('credential hashes and approved trust survive service restart; origin restrictions apply', async t => {
  const dir = mkdtempSync(join(tmpdir(), 'genie-pairing-'));
  const database = join(dir, 'test.sqlite');
  const server = createPairingService({ database });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const d = await (await fetch(base + '/v2/desktops', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' })).json();
  const post = async (path, body, token = '') => (await fetch(base + path, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: JSON.stringify(body) })).json();
  const code = (await post(`/v2/desktops/${d.desktopId}/codes`, { publicKey: pub() }, d.desktopToken)).code;
  const device = await post('/v2/requests', { code, deviceName: 'Phone', publicKey: pub() });
  await post(`/v2/desktops/${d.desktopId}/requests/${device.requestId}/decision`, { approved: true }, d.desktopToken);
  await new Promise(resolve => server.close(resolve));
  const second = createPairingService({ database, origins: ['https://phone.example'] });
  await new Promise(resolve => second.listen(0, '127.0.0.1', resolve));
  try {
    const url = `http://127.0.0.1:${second.address().port}/v2/desktops/${d.desktopId}/devices`;
    assert.equal((await fetch(url, { headers: { Authorization: `Bearer ${d.desktopToken}` } })).status, 200);
    const statusUrl = `http://127.0.0.1:${second.address().port}/v2/devices/${device.requestId}/status`;
    assert.equal((await fetch(statusUrl, { headers: { Authorization: `Bearer ${device.deviceToken}` } })).status, 200);
    assert.equal((await fetch(url, { headers: { Origin: 'https://evil.example' } })).status, 403);
    assert.equal((await fetch(url, { headers: { Origin: 'https://phone.example', Authorization: `Bearer ${d.desktopToken}` } })).headers.get('Access-Control-Allow-Origin'), 'https://phone.example');
  } finally { await new Promise(resolve => second.close(resolve)); rmSync(dir, { recursive: true }); }
});

test('mailbox backpressure, TTL and public-key validation hold', async t => {
  let at = Date.now();
  const { call, desktop: d, dp, request } = await fixture(t, { now: () => at, messageTtl: 1000 });
  assert.equal((await call(`${dp}/codes`, d.desktopToken, { publicKey: Buffer.concat([Buffer.from([4]), Buffer.alloc(64)]).toString('base64') })).status, 400);
  const device = (await request()).body;
  await call(`${dp}/requests/${device.requestId}/decision`, d.desktopToken, { approved: true });
  const path = `/v2/devices/${device.requestId}/messages`;
  assert.equal((await call(path, device.deviceToken, { id: 'a'.repeat(20), payload: 'cipher' })).status, 201);
  assert.equal((await call(path, device.deviceToken, { id: 'b'.repeat(20), payload: 'cipher' })).status, 201);
  assert.equal((await call(path, device.deviceToken, { id: 'c'.repeat(20), payload: 'cipher' })).status, 429);
  at += 1001;
  assert.deepEqual((await call(`${dp}/messages`, d.desktopToken)).body, []);
  assert.equal((await call(path, device.deviceToken, { id: 'c'.repeat(20), payload: 'cipher' })).status, 201);
  assert.equal((await call(path, device.deviceToken, { id: 'd'.repeat(20), payload: 'x'.repeat(790001) })).status, 400);
});
