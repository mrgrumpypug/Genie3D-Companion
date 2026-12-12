import { test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';

const testsDir = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(testsDir, '..');
const distDir = path.join(repoRoot, 'apps', 'pwa', 'dist');

async function loadPlaywright() {
  for (const candidate of [
    'playwright',
    process.env.GENIE_PLAYWRIGHT_MODULE,
    path.join(repoRoot, 'apps', 'pwa', 'node_modules', 'playwright', 'index.js'),
    process.env.APPDATA
      ? path.join(process.env.APPDATA, 'npm', 'node_modules', '@playwright', 'cli', 'node_modules', 'playwright', 'index.js')
      : '',
  ].filter(Boolean)) {
    try {
      const target = candidate === 'playwright' ? candidate : pathToFileURL(candidate).href;
      const imported = await import(target);
      const pw = imported?.chromium ? imported : imported?.default;
      if (pw?.chromium) return pw;
    } catch {
      // try next candidate
    }
  }
  return null;
}

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
};

function startDistServer() {
  const server = http.createServer(async (req, res) => {
    try {
      const url = new URL(req.url || '/', 'http://127.0.0.1');
      let pathname = decodeURIComponent(url.pathname);
      if (pathname.startsWith('/Genie3D-Companion-Pages')) {
        pathname = pathname.slice('/Genie3D-Companion-Pages'.length) || '/';
      }
      if (pathname === '/') pathname = '/index.html';
      const resolved = path.normalize(path.join(distDir, pathname));
      if (!resolved.startsWith(distDir)) {
        res.writeHead(403).end('Forbidden');
        return;
      }
      const bytes = await fs.readFile(resolved);
      const ext = path.extname(resolved).toLowerCase();
      res.writeHead(200, { 'Content-Type': MIME_TYPES[ext] || 'application/octet-stream' });
      res.end(bytes);
    } catch {
      res.writeHead(404).end('Not Found');
    }
  });
  return new Promise(resolve => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({ server, port: addr.port });
    });
  });
}

function buildMinimalGlb() {
  const jsonObj = {
    asset: { version: '2.0', generator: 'genie3d-test' },
    scene: 0,
    scenes: [{ nodes: [0] }],
    nodes: [{ mesh: 0 }],
    meshes: [{ primitives: [{ attributes: { POSITION: 0 } }] }],
    buffers: [{ byteLength: 36 }],
    bufferViews: [{ buffer: 0, byteOffset: 0, byteLength: 36, target: 34962 }],
    accessors: [
      {
        bufferView: 0,
        componentType: 5126,
        count: 3,
        type: 'VEC3',
        min: [-1, 0, 0],
        max: [1, 1, 0],
      },
    ],
  };
  const jsonRaw = Buffer.from(JSON.stringify(jsonObj), 'utf8');
  const jsonPad = (4 - (jsonRaw.length % 4)) % 4;
  const jsonBuf = Buffer.concat([jsonRaw, Buffer.alloc(jsonPad, 0x20)]);

  const binBuf = Buffer.alloc(36);
  const floats = new Float32Array([-1, 0, 0, 1, 0, 0, 0, 1, 0]);
  Buffer.from(floats.buffer).copy(binBuf);

  const totalLen = 12 + 8 + jsonBuf.length + 8 + binBuf.length;
  const out = Buffer.alloc(totalLen);
  out.writeUInt32LE(0x46546c67, 0); // glTF
  out.writeUInt32LE(2, 4);
  out.writeUInt32LE(totalLen, 8);
  out.writeUInt32LE(jsonBuf.length, 12);
  out.writeUInt32LE(0x4e4f534a, 16); // JSON
  jsonBuf.copy(out, 20);
  const binOff = 20 + jsonBuf.length;
  out.writeUInt32LE(binBuf.length, binOff);
  out.writeUInt32LE(0x004e4942, binOff + 4); // BIN
  binBuf.copy(out, binOff + 8);
  return new Uint8Array(out);
}

const subtle = crypto.webcrypto.subtle;
const utf8 = new TextEncoder();
const toB64 = u8 => Buffer.from(u8).toString('base64');
const fromB64 = text => new Uint8Array(Buffer.from(text, 'base64'));

async function createIdentity() {
  const keys = await subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
  return {
    privateKey: await subtle.exportKey('jwk', keys.privateKey),
    publicKey: toB64(new Uint8Array(await subtle.exportKey('raw', keys.publicKey))),
  };
}

async function deriveAesKey(identity, peerPubB64, deviceId, messageId, direction) {
  const own = await subtle.importKey('jwk', identity.privateKey, { name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
  const other = await subtle.importKey('raw', fromB64(peerPubB64), { name: 'ECDH', namedCurve: 'P-256' }, false, []);
  const bits = await subtle.deriveBits({ name: 'ECDH', public: other }, own, 256);
  const material = await subtle.importKey('raw', bits, 'HKDF', false, ['deriveKey']);
  return subtle.deriveKey(
    { name: 'HKDF', hash: 'SHA-256', salt: utf8.encode(deviceId), info: utf8.encode(`genie3d-v2:${direction}`) },
    material,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt'],
  );
}

async function decryptMsg(identity, peerPubB64, deviceId, messageId, direction, payloadB64) {
  const packed = fromB64(payloadB64);
  const key = await deriveAesKey(identity, peerPubB64, deviceId, messageId, direction);
  const aad = utf8.encode(`genie3d-v2:${deviceId}:${messageId}:${direction}`);
  const plain = await subtle.decrypt({ name: 'AES-GCM', iv: packed.slice(0, 12), additionalData: aad }, key, packed.slice(12));
  return JSON.parse(new TextDecoder().decode(plain));
}

async function encryptMsg(identity, peerPubB64, deviceId, messageId, direction, data) {
  const iv = crypto.randomBytes(12);
  const key = await deriveAesKey(identity, peerPubB64, deviceId, messageId, direction);
  const aad = utf8.encode(`genie3d-v2:${deviceId}:${messageId}:${direction}`);
  const ct = new Uint8Array(
    await subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad }, key, utf8.encode(JSON.stringify(data))),
  );
  const packed = new Uint8Array(12 + ct.length);
  packed.set(iv);
  packed.set(ct, 12);
  return toB64(packed);
}

async function resolveChromiumExecutable(pw) {
  try {
    const defaultExe = pw.chromium.executablePath();
    await fs.access(defaultExe);
    return undefined;
  } catch {
    const localBase = process.env.LOCALAPPDATA
      ? path.join(process.env.LOCALAPPDATA, 'ms-playwright')
      : path.join(process.env.HOME || '', '.cache', 'ms-playwright');
    try {
      const entries = (await fs.readdir(localBase)).sort().reverse();
      for (const entry of entries) {
        if (entry.startsWith('chromium_headless_shell-')) {
          const candidate = path.join(localBase, entry, 'chrome-headless-shell-win64', 'chrome-headless-shell.exe');
          try {
            await fs.access(candidate);
            return candidate;
          } catch {}
        }
        if (entry.startsWith('chromium-')) {
          const candidate = path.join(localBase, entry, 'chrome-win64', 'chrome.exe');
          try {
            await fs.access(candidate);
            return candidate;
          } catch {}
        }
      }
    } catch {}
  }
  return undefined;
}

async function waitForCondition(predicate, timeoutMs = 10000, intervalMs = 50) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (predicate()) return;
    await new Promise(r => setTimeout(r, intervalMs));
  }
  throw new Error(`Timed out after ${timeoutMs}ms waiting for condition`);
}

test('PWA alpha: offline reload, sidebar, Options, photo uploads, touch mask and cached 3D preview', async t => {
  const pw = await loadPlaywright();
  assert.ok(pw, 'Playwright must be available in environment to verify built PWA UI.');

  const { server, port } = await startDistServer();
  t.after(() => {
    server.closeAllConnections?.();
    server.close();
  });

  const executablePath = await resolveChromiumExecutable(pw);
  const browser = await pw.chromium.launch({
    headless: true,
    ...(executablePath ? { executablePath } : process.env.GENIE_CHROMIUM_CHANNEL ? { channel: process.env.GENIE_CHROMIUM_CHANNEL } : {}),
    args: ['--enable-unsafe-swiftshader'],
  });
  t.after(() => browser.close());

  // 1. Subpath service worker & offline reload verification
  {
    const ctx = await browser.newContext({ viewport: { width: 390, height: 844 } });
    const page = await ctx.newPage();
    await page.goto(`http://127.0.0.1:${port}/Genie3D-Companion-Pages/`, { waitUntil: 'networkidle' });
    const swScope = await page.evaluate(async () => {
      const reg = await navigator.serviceWorker.ready;
      return reg.scope;
    });
    assert.ok(swScope.endsWith('/Genie3D-Companion-Pages/'));

    await ctx.setOffline(true);
    await page.reload({ waitUntil: 'domcontentloaded' });
    assert.equal(await page.getByRole('button', { name: 'Open sidebar' }).isVisible(), true);
    await ctx.setOffline(false);
    await ctx.close();
  }

  // 2. Full connected workspace E2E
  const desktopIdentity = await createIdentity();
  const phoneIdentity = await createIdentity();
  const deviceId = 'e2e-phone-1';
  const glbBytes = buildMinimalGlb();
  const glbSha256 = crypto.createHash('sha256').update(glbBytes).digest('hex');

  const pngThumbBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAADklEQVQI12NgQAP///8DABQDAf+7kV0AAAAASUVORK5CYII=';

  let revisionNum = 1;
  let stage = 'Input';
  let previewFetchCalls = 0;
  const previewEdits = [];
  const maskStrokes = [];
  const uploadBegins = [];
  const fieldEdits = [];

  let editState = {
    pitchDeg: 0,
    yawDeg: 0,
    rollDeg: 0,
    autoLeveled: false,
    textures: true,
    wireframe: false,
    spin: false,
    lighting: 'studio',
    materialPreset: 'original',
    tintHex: null,
  };

  let viewMode = 'auto';

  const makeSnapshot = () => ({
    protocol: 1,
    revision: `e2e:${revisionNum}`,
    project: 'Sculpt Toy',
    mode: 'Single Image',
    stage,
    prompt: 'Cute stylized panda figurine',
    inputs: [
      { id: 'in-1', name: 'panda.png', selected: true, role: 'staged', previewData: `data:image/png;base64,${pngThumbBase64}`, order: 0 },
    ],
    fields: [
      { id: 'model', label: 'Model', value: 'hunyuan3d-2.1', options: [{ id: 'hunyuan3d-2.1', label: 'Hunyuan3D 2.1' }] },
      { id: 'view_mode', label: 'View', value: viewMode, options: [
        { id: 'auto', label: 'Auto (3/4)' },
        { id: 'three_quarter', label: 'Front 3/4' },
        { id: 'front', label: 'Front' },
        { id: 'side', label: 'Side Profile' },
        { id: 'rear_three_quarter', label: 'Rear 3/4' },
      ] },
      { id: 'batch_mode', label: 'Batch', value: false },
    ],
    actions: [
      { id: 'generate', label: 'Generate 3D', enabled: true },
      { id: 'mask_stroke', label: 'Refine Mask', enabled: true },
    ],
    notice: '',
    busy: false,
    job: { id: 'job-1', state: 'running', progress: 0.45, stage: 'Meshing' },
    ...(stage === 'Result'
      ? {
          preview3d: {
            id: 'mesh-1',
            revision: revisionNum,
            sha256: glbSha256,
            size: glbBytes.byteLength,
            triangles: 1,
            format: 'glb',
            editState,
          },
        }
      : {}),
  });

  const ctx = await browser.newContext({ viewport: { width: 360, height: 780 } });
  t.after(() => ctx.close().catch(() => {}));
  const pageErrors = [];
  ctx.on('pageerror', err => pageErrors.push(String(err)));
  await ctx.addInitScript(record => {
    if (!localStorage.getItem('genie3d_paired_device')) {
      localStorage.setItem('genie3d_paired_device', JSON.stringify(record));
      localStorage.setItem('genie3d.reconnect-verification-disabled', 'true');
    }
  }, {
    deviceId,
    deviceName: 'Mock Desktop',
    desktopEndpoint: 'direct:https://mock-desktop.local',
    desktopFingerprint: desktopIdentity.publicKey,
    accessToken: '',
    pairedAt: Date.now(),
    remote: {
      service: 'direct:https://mock-desktop.local',
      deviceId,
      desktopPublicKey: desktopIdentity.publicKey,
      identity: phoneIdentity,
      deviceToken: '',
      name: 'Mock Desktop',
    },
  });

  await ctx.route('https://mock-desktop.local/companion/v1', async route => {
    const body = JSON.parse(route.request().postData() || '{}');
    const cmd = await decryptMsg(desktopIdentity, phoneIdentity.publicKey, deviceId, body.id, 'request', body.payload);
    let replyObj;

    if (cmd.type === 'ping') {
      replyObj = { connected: true };
    } else if (cmd.type === 'workspace_get') {
      replyObj = { workspace: makeSnapshot() };
    } else if (cmd.type === 'workspace_projects') {
      replyObj = {
        projects: [
          { id: 'p1', name: 'Sculpt Toy', updatedAt: '2026-11-27T01:00:00Z', photoCount: 4, stage: 'Input', isActive: true },
          { id: 'p2', name: 'Retro Camera', updatedAt: '2026-11-26T22:00:00Z', photoCount: 12, stage: 'Result', isActive: false },
        ],
        total: 2,
        offset: 0,
        limit: 20,
        hasMore: false,
      };
    } else if (cmd.type === 'workspace_media_list') {
      replyObj = {
        items: [
          { id: 'm1', name: 'turntable-01.jpg', kind: 'image', createdAt: '2026-11-27T01:00:00Z', previewData: `data:image/png;base64,${pngThumbBase64}` },
        ],
        total: 1,
        offset: 0,
        limit: 20,
        hasMore: false,
      };
    } else if (cmd.type === 'workspace_edit') {
      fieldEdits.push({ field: cmd.field, value: cmd.value });
      if (cmd.field === 'view_mode') viewMode = String(cmd.value);
      revisionNum++;
      replyObj = { workspace: makeSnapshot() };
    } else if (cmd.type === 'workspace_action') {
      if (cmd.action === 'mask_stroke') {
        maskStrokes.push(cmd.value);
      } else if (cmd.action === 'preview_edit') {
        const parsed = JSON.parse(cmd.value);
        previewEdits.push(parsed);
        if (parsed.op === 'rotate_y') editState = { ...editState, yawDeg: editState.yawDeg + parsed.degrees };
        if (parsed.op === 'set_material') editState = { ...editState, materialPreset: parsed.materialPreset, tintHex: parsed.tintHex ?? null };
        if (parsed.op === 'set_lighting') editState = { ...editState, lighting: parsed.lighting };
      }
      revisionNum++;
      replyObj = { workspace: makeSnapshot() };
    } else if (cmd.type === 'workspace_preview_3d') {
      previewFetchCalls++;
      const start = cmd.offset || 0;
      const len = cmd.length || glbBytes.byteLength;
      const slice = glbBytes.subarray(start, Math.min(glbBytes.byteLength, start + len));
      replyObj = {
        asset: {
          bytes: Buffer.from(slice).toString('base64'),
          offset: start,
          total: glbBytes.byteLength,
          mime: 'model/gltf-binary',
          sha256: glbSha256,
        },
      };
    } else if (cmd.type === 'begin' || cmd.type === 'begin_library') {
      uploadBegins.push(cmd);
      replyObj = { offset: 0 };
    } else if (cmd.type === 'chunk') {
      replyObj = { offset: cmd.offset + Buffer.from(cmd.bytes, 'base64').length };
    } else if (cmd.type === 'finish') {
      replyObj = { stored: true, transfer: cmd.transfer };
    } else {
      replyObj = { workspace: makeSnapshot() };
    }

    const encrypted = await encryptMsg(desktopIdentity, phoneIdentity.publicKey, deviceId, body.id, 'response', replyObj);
    await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ payload: encrypted }) });
  });

  const page = await ctx.newPage();
  const baseUrl = `http://127.0.0.1:${port}/`;
  await page.goto(baseUrl, { waitUntil: 'networkidle' });
  await page.waitForSelector('.genie-omnibox');

  // Verify OmniboxBorder dual SVG and prompt composer
  assert.equal(await page.locator('.omnibox-border').count(), 1);
  assert.equal(await page.locator('.omnibox-border-halo').count(), 1);
  assert.equal(await page.locator('.compact-input').count(), 1);

  // Verify zero horizontal overflow & >= 44px touch targets at 360x780, 390x844, and 430x932
  for (const vp of [{ width: 360, height: 780 }, { width: 390, height: 844 }, { width: 430, height: 932 }]) {
    await page.setViewportSize(vp);
    await page.waitForTimeout(100);
    const metrics = await page.evaluate(() => {
      const overflow = document.documentElement.scrollWidth > window.innerWidth;
      const badTargets = [];
      for (const el of document.querySelectorAll('button:not([hidden]), .bottom-nav .nav-item')) {
        const rect = el.getBoundingClientRect();
        if (rect.width === 0 && rect.height === 0) continue;
        if (rect.height < 44 && rect.width < 44) {
          badTargets.push({ text: el.textContent?.trim(), w: rect.width, h: rect.height });
        }
      }
      return { overflow, scrollW: document.documentElement.scrollWidth, innerW: window.innerWidth, badTargets };
    });
    assert.equal(metrics.overflow, false, `Overflow at ${vp.width}x${vp.height}: ${metrics.scrollW} > ${metrics.innerW}`);
    assert.deepEqual(metrics.badTargets, [], `Sub-44px touch targets found at ${vp.width}x${vp.height}`);
  }

  // The compact alpha uses the sidebar for navigation and a single Options sheet.
  assert.equal(await page.locator('.bottom-nav, [data-screen="capture"]').count(), 0);
  await page.getByRole('button', { name: 'Open sidebar' }).click();
  await page.getByRole('button', { name: 'Upload to Library' }).waitFor();
  await page.getByRole('button', { name: 'Pin Sculpt Toy' }).click();
  assert.equal(await page.getByRole('heading', { name: 'Pinned' }).isVisible(), true);
  if (process.env.GENIE_ALPHA_SCREENSHOTS) {
    await page.screenshot({ path: path.join(process.env.GENIE_ALPHA_SCREENSHOTS, 'pwa-sidebar.png'), animations: 'disabled' });
  }
  await page.getByRole('button', { name: 'Unpin Sculpt Toy' }).click();
  await page.getByRole('button', { name: 'Close sidebar' }).click();
  await page.click('#btn-omnibox-add');
  assert.equal(await page.locator('[data-add-choice="camera"]').count(), 0);
  assert.equal(await page.getByRole('button', { name: 'Photos', exact: true }).isVisible(), true);
  await page.keyboard.press('Escape');
  await page.click('#btn-omnibox-tools');
  await page.locator('select[data-cascade-field="view_mode"]').selectOption('front');
  await waitForCondition(() => fieldEdits.some(edit => edit.field === 'view_mode' && edit.value === 'front'));
  await page.getByRole('button', { name: 'Done' }).click();

  // Verify TouchMaskCanvas 1-finger stroke + 2-finger pinch-zoom
  await page.click('[data-toggle-mask="true"]');
  await page.waitForSelector('#workspace-mask');
  const box = await page.locator('#workspace-mask').boundingBox();
  assert.ok(box);
  await page.mouse.move(box.x + box.width * 0.3, box.y + box.height * 0.3);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width * 0.6, box.y + box.height * 0.5, { steps: 5 });
  await page.mouse.up();
  await page.waitForTimeout(150);
  assert.ok(maskStrokes.length >= 1);
  assert.ok(maskStrokes[0].points.length <= 128);

  // Dispatch synthetic 2-pointer pinch-zoom on #workspace-mask
  const zoomAfterPinch = await page.evaluate(() => {
    const canvas = document.getElementById('workspace-mask');
    const r = canvas.getBoundingClientRect();
    const fire = (type, id, x, y) =>
      canvas.dispatchEvent(new PointerEvent(type, { pointerId: id, clientX: x, clientY: y, bubbles: true }));
    fire('pointerdown', 101, r.left + 40, r.top + 80);
    fire('pointerdown', 102, r.left + 120, r.top + 80);
    fire('pointermove', 101, r.left + 20, r.top + 80);
    fire('pointermove', 102, r.left + 180, r.top + 80);
    fire('pointerup', 101, r.left + 20, r.top + 80);
    fire('pointerup', 102, r.left + 180, r.top + 80);
    return document.querySelector('[data-mask-zoom]')?.textContent;
  });
  assert.notEqual(zoomAfterPinch, '1.0×');
  await page.click('[data-mask-action="done"]');

  // Verify Tablet >=768px split-pane rail & hidden bottom nav
  await page.setViewportSize({ width: 768, height: 1024 });
  await page.waitForTimeout(150);
  const tabletLayout = await page.evaluate(() => {
    const sidebar = document.getElementById('app-sidebar').getBoundingClientRect();
    const bottomNavExists = Boolean(document.querySelector('.bottom-nav'));
    return {
      overflow: document.documentElement.scrollWidth > window.innerWidth,
      sidebarWidth: Math.round(sidebar.width),
      bottomNavExists,
    };
  });
  assert.equal(tabletLayout.overflow, false);
  assert.equal(tabletLayout.sidebarWidth, 288);
  assert.equal(tabletLayout.bottomNavExists, false);

  // Verify GenerationMiniPlayer & synced Projects / Media Library in sidebar
  assert.equal(await page.isVisible('.generation-mini-player'), true);
  await page.click('.generation-mini-summary');
  assert.equal(await page.isVisible('.generation-mini-queue'), true);
  assert.ok((await page.locator('#app-sidebar-hub .project-list-row').count()) >= 2);
  await page.getByRole('button', { name: 'Media Library', exact: true }).click();
  await page.locator('#projects-tab-hub .hub-media-row').first().waitFor();
  await page.locator('.alpha-nav-item[data-tab="home"]').click();

  // Verify NO quality toggle on Capture or Workspace bars; buried in Settings -> Advanced
  const visibleQualityOutsideSettings = await page.evaluate(() => {
    const radios = [...document.querySelectorAll('input[name="upload-quality"]')];
    return radios.every(el => Boolean(el.closest('#settings-advanced')));
  });
  assert.equal(visibleQualityOutsideSettings, true);

  // Real browser image compression test (3200x2400 PNG -> 1600x1200 JPEG default, vs Original Quality raw bytes)
  const pngBuffer = await page.evaluate(async () => {
    const c = document.createElement('canvas');
    c.width = 3200;
    c.height = 2400;
    const g = c.getContext('2d');
    const grad = g.createLinearGradient(0, 0, 3200, 2400);
    grad.addColorStop(0, '#ff3366');
    grad.addColorStop(1, '#3366ff');
    g.fillStyle = grad;
    g.fillRect(0, 0, 3200, 2400);
    const blob = await new Promise(r => c.toBlob(r, 'image/png'));
    return Array.from(new Uint8Array(await blob.arrayBuffer()));
  });
  await page.setInputFiles('#file-input', {
    name: 'test-3200.png',
    mimeType: 'image/png',
    buffer: Buffer.from(pngBuffer),
  });
  await page.waitForFunction(() => document.querySelectorAll('.queue-item').length >= 1);
  await waitForCondition(() => uploadBegins.length >= 1);
  assert.equal(uploadBegins.length, 1);
  assert.equal(uploadBegins[0].uploadMode, 'compressed');
  assert.equal(uploadBegins[0].originalWidth, 3200);
  assert.equal(uploadBegins[0].originalHeight, 2400);
  assert.equal(uploadBegins[0].encodedWidth, 1600);
  assert.equal(uploadBegins[0].encodedHeight, 1200);
  assert.equal(uploadBegins[0].exifBaked, true);
  assert.ok(uploadBegins[0].encodedBytes < uploadBegins[0].originalBytes);

  // Switch to buried Original Quality in Settings -> Advanced
  await page.click('.alpha-nav-item[data-tab="settings"]');
  await page.click('#settings-advanced summary');
  await page.click('input[name="upload-quality"][value="original"]');
  assert.equal(await page.isVisible('#upload-quality-warning'), true);

  await page.setInputFiles('#file-input', {
    name: 'test-3200.png',
    mimeType: 'image/png',
    buffer: Buffer.from(pngBuffer),
  });
  await waitForCondition(() => uploadBegins.length >= 2);
  assert.equal(uploadBegins.length, 2);
  assert.equal(uploadBegins[1].uploadMode, 'original');
  assert.equal(uploadBegins[1].encodedWidth, 3200);
  assert.equal(uploadBegins[1].encodedHeight, 2400);
  assert.equal(uploadBegins[1].encodedBytes, pngBuffer.length);
  assert.equal(uploadBegins[1].exifBaked, false);

  // The sidebar sends an existing photo to the dedicated Library destination.
  const libraryPicker = page.waitForEvent('filechooser');
  await page.getByRole('button', { name: 'Upload to Library' }).click();
  await (await libraryPicker).setFiles({ name: 'for-later.png', mimeType: 'image/png', buffer: Buffer.from(pngBuffer) });
  await waitForCondition(() => uploadBegins.some(upload => upload.type === 'begin_library'));
  await page.locator('#queue-list').getByText('Saved to Library', { exact: false }).waitFor();

  // Verify Three.js 3D Preview + IndexedDB cache reuse across reload + light-edit sync
  stage = 'Result';
  revisionNum++;
  await page.click('.alpha-nav-item[data-tab="home"]');
  await page.click('[data-refresh="true"]');
  await page.waitForSelector('.preview3d-host');
  try {
    await page.waitForFunction(
      () => {
        const meta = document.querySelector('[data-preview-meta]');
        return meta && meta.getAttribute('data-preview-cache-hit') === 'false';
      },
      null,
      { timeout: 10000 },
    );
  } catch (err) {
    const diag = await page.evaluate(() => {
      const meta = document.querySelector('[data-preview-meta]');
      return {
        attr: meta?.getAttribute('data-preview-cache-hit'),
        text: meta?.textContent,
        status: document.querySelector('.workspace-status')?.textContent,
        canvas: Boolean(document.querySelector('.preview3d-canvas')),
        fallback: document.querySelector('.preview3d-fallback')?.textContent,
      };
    });
    throw new Error(`First preview load failed (calls=${previewFetchCalls}, errors=${JSON.stringify(pageErrors)}): ${JSON.stringify(diag)} :: ${err.message}`);
  }
  assert.ok(previewFetchCalls >= 1);
  const callsAfterFirstLoad = previewFetchCalls;

  // Verify Three.js <canvas> rendered cleanly
  const hasViewportCanvas = await page.evaluate(() => Boolean(document.querySelector('canvas.preview3d-canvas')));
  assert.equal(hasViewportCanvas, true);
  assert.deepEqual(pageErrors, []);

  // Tap light edits: Yaw +90°, Clay, Dramatic sequentially
  await page.click('button[data-preview-op="rotate_y"][data-degrees="90"]');
  await page.waitForTimeout(150);
  await page.click('button[data-preview-op="set_material"][data-material="clay"]');
  await page.waitForTimeout(150);
  await page.click('button[data-preview-op="set_lighting"][data-lighting="dramatic"]');
  await page.waitForTimeout(200);
  assert.ok(previewEdits.some(e => e.op === 'rotate_y' && e.degrees === 90));
  assert.ok(previewEdits.some(e => e.op === 'set_material' && e.materialPreset === 'clay'));
  assert.ok(previewEdits.some(e => e.op === 'set_lighting' && e.lighting === 'dramatic'));

  // Reload page and confirm IndexedDB cache hit (0 new workspace_preview_3d calls!)
  await page.reload({ waitUntil: 'domcontentloaded' });
  await page.waitForSelector('[data-preview-meta]', { timeout: 15000 });
  try {
    await page.waitForFunction(
      () => {
        const meta = document.querySelector('[data-preview-meta]');
        return meta && meta.getAttribute('data-preview-cache-hit') === 'true';
      },
      null,
      { timeout: 15000 },
    );
  } catch (err) {
    const diag = await page.evaluate(async () => {
      const meta = document.querySelector('[data-preview-meta]');
      const dbs = indexedDB.databases ? await indexedDB.databases() : [];
      return {
        attr: meta?.getAttribute('data-preview-cache-hit'),
        text: meta?.textContent,
        status: document.querySelector('.workspace-status')?.textContent,
        dbs,
      };
    });
    throw new Error(`Cache hit failed: ${JSON.stringify(diag)} :: ${err.message}`);
  }
  assert.equal(previewFetchCalls, callsAfterFirstLoad);

  await ctx.close();
});

test('alpha reconnect verifies an enrolled platform passkey after the away window', async t => {
  const pw = await loadPlaywright();
  assert.ok(pw);
  const { server, port } = await startDistServer();
  t.after(() => { server.closeAllConnections?.(); server.close(); });
  const executablePath = await resolveChromiumExecutable(pw);
  const browser = await pw.chromium.launch({ headless: true,
    ...(executablePath ? { executablePath } : process.env.GENIE_CHROMIUM_CHANNEL ? { channel: process.env.GENIE_CHROMIUM_CHANNEL } : {}),
  });
  t.after(() => browser.close());
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 } });
  await ctx.addInitScript(() => {
    if (!localStorage.getItem('genie3d_paired_device')) {
      localStorage.setItem('genie3d_paired_device', JSON.stringify({
        deviceId: 'virtual-phone', deviceName: 'Test Desktop', desktopEndpoint: 'https://lock-fixture.local',
        desktopFingerprint: 'test-only', accessToken: 'test-only', pairedAt: Date.now(),
      }));
    }
    const now = Date.now.bind(Date);
    window.alphaClockShift = 0;
    Date.now = () => now() + window.alphaClockShift;
  });
  let heartbeats = 0;
  await ctx.route('https://lock-fixture.local/api/v1/**', async route => {
    if (route.request().url().endsWith('/heartbeat')) heartbeats++;
    await route.fulfill({ json: [] });
  });
  const page = await ctx.newPage();
  const devtools = await ctx.newCDPSession(page);
  await devtools.send('WebAuthn.enable');
  await devtools.send('WebAuthn.addVirtualAuthenticator', { options: {
    protocol: 'ctap2', ctap2Version: 'ctap2_1', transport: 'internal', hasResidentKey: true,
    hasUserVerification: true, isUserVerified: true, hasPrf: true, automaticPresenceSimulation: true,
  } });
  await page.goto(`http://localhost:${port}/`);
  const dialog = page.locator('#device-lock-screen');
  await dialog.getByRole('button', { name: 'Set up passkey' }).click();
  await dialog.getByRole('button', { name: 'Confirm passkey' }).waitFor({ timeout: 8000 }).catch(async error => {
    throw new Error(await dialog.locator('#device-lock-unlock-status').textContent() || String(error));
  });
  assert.equal(heartbeats, 0);
  await dialog.getByRole('button', { name: 'Confirm passkey' }).click();
  await dialog.waitFor({ state: 'hidden' });
  await waitForCondition(() => heartbeats > 0);
  assert.equal(await page.evaluate(() => JSON.parse(localStorage.getItem('genie3d_paired_device')).protection), 'genie3d-passkey-v1');

  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { value: true, configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
    window.alphaClockShift = 899_000;
    Object.defineProperty(document, 'hidden', { value: false, configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  assert.equal(await dialog.isVisible(), false);
  await page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { value: true, configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
    window.alphaClockShift += 900_000;
    Object.defineProperty(document, 'hidden', { value: false, configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await dialog.waitFor();
  await page.keyboard.press('Escape');
  assert.equal(await dialog.isVisible(), true);
  const lockedCount = heartbeats;
  await dialog.getByRole('checkbox').check();
  assert.equal(heartbeats, lockedCount);
  await dialog.getByRole('button', { name: 'Verify and turn off future checks' }).click();
  await dialog.waitFor({ state: 'hidden' });
  assert.equal(await page.evaluate(() => localStorage.getItem('genie3d.reconnect-verification-disabled')), 'true');
  await waitForCondition(() => heartbeats > lockedCount);
});
