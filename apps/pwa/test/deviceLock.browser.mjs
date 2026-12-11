import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const require = process.env.GENIE_BROWSER_MODULES
  ? createRequire(resolve(process.env.GENIE_BROWSER_MODULES, '../package.json'))
  : createRequire(import.meta.url);
const { chromium } = require('playwright');
const dist = fileURLToPath(new URL('../dist', import.meta.url));
const storageKey = 'genie3d_paired_device';
const token = 'synthetic-desktop-pairing-token';
const heartbeats = [];
const server = createServer(async (request, response) => {
  const { pathname } = new URL(request.url, 'http://localhost');
  if (pathname === '/api/v1/session/heartbeat') {
    heartbeats.push(request.headers.authorization);
    response.writeHead(request.headers.authorization === `Bearer ${token}` ? 200 : 401).end();
    return;
  }
  if (pathname === '/api/v1/projects') {
    response.setHeader('content-type', 'application/json');
    response.end('[]');
    return;
  }
  const file = resolve(dist, pathname === '/' ? 'index.html' : `.${pathname}`);
  const contentType = { js: 'text/javascript', css: 'text/css', html: 'text/html', png: 'image/png' }[file.split('.').pop()];
  try {
    if (!file.startsWith(`${dist}${sep}`)) throw new Error('Invalid path');
    response.setHeader('content-type', contentType || 'application/octet-stream');
    response.end(await readFile(file));
  } catch {
    response.writeHead(404).end();
  }
});

await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const base = `http://localhost:${server.address().port}/`;
let browser;
try {
  browser = await chromium.launch({ channel: process.env.GENIE_BROWSER_CHANNEL || 'msedge' });
  const context = await browser.newContext({ viewport: { width: 393, height: 852 } });
  const page = await context.newPage();
  page.setDefaultTimeout(10_000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  const webAuthnErrors = [];
  await page.exposeFunction('recordWebAuthnError', error => webAuthnErrors.push(error));
  await page.addInitScript(() => {
    const get = navigator.credentials.get.bind(navigator.credentials);
    navigator.credentials.get = async options => {
      try {
        return await get(options);
      } catch (error) {
        await window.recordWebAuthnError(`${error.name}: ${error.message}`);
        throw error;
      }
    };
  });
  const cdp = await context.newCDPSession(page);
  await cdp.send('WebAuthn.enable');
  const authenticator = (hasPrf = true) => cdp.send('WebAuthn.addVirtualAuthenticator', {
    options: {
      protocol: 'ctap2', ctap2Version: 'ctap2_1', transport: 'internal', hasResidentKey: true,
      hasUserVerification: true, isUserVerified: true, automaticPresenceSimulation: true, hasPrf,
    },
  });
  const readPairing = () => page.evaluate(key => localStorage.getItem(key), storageKey);
  const writePairing = value => page.evaluate(([key, data]) => localStorage.setItem(key, data), [storageKey, value]);
  const openSettings = () => page.locator('.bottom-nav [data-tab="settings"]').click();
  const button = name => page.getByRole('button', { name, exact: true });
  const locked = () => page.getByRole('heading', { name: 'Companion is locked' }).waitFor();
  const online = async () => {
    try {
      await page.getByText('Remote online', { exact: true }).waitFor();
    } catch (error) {
      const state = await page.locator('#status-text, #connection-check-details, #device-lock-unlock-status').allTextContents();
      throw new Error(`The fixture desktop did not reconnect. ${state.concat(webAuthnErrors).join(' | ')}`, { cause: error });
    }
  };

  const unsupported = await authenticator(false);
  await page.goto(base);
  const pairing = JSON.stringify({ deviceId: 'fixture', deviceName: 'Fixture desktop', desktopEndpoint: base.slice(0, -1),
    desktopFingerprint: 'local-fixture', accessToken: token, pairedAt: 1 });
  await writePairing(pairing);
  await page.reload();
  await online();
  await openSettings();
  await button('Set up device lock').click();
  await page.getByText('This passkey provider does not support encrypted device lock.').waitFor();
  assert.equal(await readPairing(), pairing);
  await cdp.send('WebAuthn.removeVirtualAuthenticator', unsupported);

  const registered = await authenticator();
  await button('Set up device lock').click();
  await button('Confirm device lock').waitFor();
  assert.equal(await readPairing(), pairing);
  await button('Confirm device lock').click();
  await button('Lock now').waitFor();
  const sealed = await readPairing();
  assert.equal(JSON.parse(sealed).protection, 'genie3d-passkey-v1');
  assert.ok(!sealed.includes(token) && !sealed.includes('Fixture desktop'));

  await button('Lock now').click();
  await locked();
  await page.keyboard.press('Escape');
  await locked();
  assert.equal(await page.locator('#app-shell').isVisible(), false);
  const heartbeatCount = heartbeats.length;
  await page.reload();
  await locked();
  assert.equal(heartbeats.length, heartbeatCount);
  const savedCredentials = await cdp.send('WebAuthn.getCredentials', registered);
  assert.equal(savedCredentials.credentials.length, 1);
  assert.equal(JSON.parse(sealed).credentialId, savedCredentials.credentials[0].credentialId);
  await button('Unlock Companion').click();
  await online();
  await page.reload();
  await locked();
  const verifiedHeartbeatCount = heartbeats.length;

  await cdp.send('WebAuthn.setAutomaticPresenceSimulation', { ...registered, enabled: false });
  // Cancel the unanswered system prompt immediately instead of waiting for its timeout.
  await page.evaluate(() => {
    const get = navigator.credentials.get.bind(navigator.credentials);
    navigator.credentials.get = options => {
      navigator.credentials.get = get;
      return get({ ...options, signal: AbortSignal.timeout(500) });
    };
  });
  await button('Unlock Companion').click();
  await page.getByText('Could not unlock Companion.', { exact: false }).waitFor();
  await locked();
  assert.equal(heartbeats.length, verifiedHeartbeatCount);
  await cdp.send('WebAuthn.setAutomaticPresenceSimulation', { ...registered, enabled: true });
  await button('Unlock Companion').click();
  await online();

  // Exercise the visibilitychange handler without relying on headless tab activation behavior.
  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { value: true, configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
    Reflect.deleteProperty(document, 'hidden');
  });
  await locked();
  await button('Unlock Companion').click();
  await online();

  // With the shell cached, device verification and decryption work offline.
  await page.evaluate(async () => { await navigator.serviceWorker.ready; });
  await page.waitForFunction(() => !!navigator.serviceWorker.controller);
  await context.setOffline(true);
  await page.reload();
  await locked();
  await button('Unlock Companion').click();
  await page.locator('#app-shell').waitFor();
  await context.setOffline(false);

  const tampered = JSON.parse(sealed);
  tampered.ciphertext = (tampered.ciphertext[0] === 'A' ? 'B' : 'A') + tampered.ciphertext.slice(1);
  await writePairing(JSON.stringify(tampered));
  await page.reload();
  await locked();
  await button('Unlock Companion').click();
  await page.getByText('Could not unlock Companion.', { exact: false }).waitFor();
  await locked();

  await writePairing(sealed);
  await page.reload();
  await locked();
  await button('Unlock Companion').click();
  await online();
  await openSettings();
  await button('Forget Desktop').click();
  await locked();
  await button('Unlock Companion').click();
  await page.getByText('Unpaired', { exact: true }).waitFor();
  assert.equal(JSON.parse(await readPairing()).protection, 'genie3d-passkey-v1');

  await openSettings();
  await button('Pair Desktop').click();
  await page.getByText('Existing local pairing link').click();
  await page.getByLabel('Connection link or JSON').fill(`${base}?token=${token}`);
  await button('Connect locally').click();
  await online();
  assert.ok(!(await readPairing()).includes(token));
  await page.reload();
  await locked();
  await button('Unlock Companion').click();
  await online();
  await openSettings();
  await button('Turn off').click();
  assert.equal(JSON.parse(await readPairing()).accessToken, token);

  await writePairing(sealed);
  await page.reload();
  await locked();
  page.once('dialog', dialog => dialog.dismiss());
  await button('Reset lock and pair again').click();
  await locked();
  assert.equal(await readPairing(), sealed);
  page.once('dialog', dialog => dialog.accept());
  await button('Reset lock and pair again').click();
  await page.getByText('Unpaired', { exact: true }).waitFor();
  assert.equal(await readPairing(), null);
  assert.deepEqual(errors, []);
  console.log('PASS: existing pairing, unsupported PRF, enrollment, encrypted storage, lock and reload, verification retry, background lock, offline unlock, tamper rejection, forget, re-pair, disable, reset.');
} finally {
  await browser?.close();
  await new Promise(resolve => server.close(resolve));
}
