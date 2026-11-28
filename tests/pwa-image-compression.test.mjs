import { test } from 'node:test';
import assert from 'node:assert/strict';
import { build } from '../apps/pwa/node_modules/esbuild/lib/main.js';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));

const bundled = await build({
  stdin: {
    contents: `
      export {
        COMPRESSION_MAX_EDGE,
        COMPRESSION_JPEG_QUALITY,
        parseExifOrientation,
        computeOrientedDimensions,
        computeTargetDimensions,
        prepareImageForUpload,
      } from './apps/pwa/src/services/imageCompression';
      export { StorageService } from './apps/pwa/src/services/storage';
      export { ApiService } from './apps/pwa/src/services/api';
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
        builder.onResolve({ filter: /pairing-client\/client$/ }, () => ({
          path: 'mock-client',
          namespace: 'test',
        }));
        builder.onLoad({ filter: /.*/, namespace: 'test' }, () => ({
          contents: `
            export const remoteCommand = async (...args) => globalThis.__compressionTestTransport.command(...args);
            export const uploadRemote = async (...args) => globalThis.__compressionTestTransport.upload(...args);
            export const getDeviceRoute = () => 'direct_p2p';
          `,
        }));
      },
    },
  ],
});

const mod = await import(
  'data:text/javascript;base64,' + Buffer.from(bundled.outputFiles[0].contents).toString('base64')
);
const {
  COMPRESSION_MAX_EDGE,
  COMPRESSION_JPEG_QUALITY,
  parseExifOrientation,
  computeOrientedDimensions,
  computeTargetDimensions,
  prepareImageForUpload,
  StorageService,
  ApiService,
} = mod;

function buildJpegWithExif(orientation, littleEndian, width = 4032, height = 3024) {
  const buf = new Uint8Array(96);
  const view = new DataView(buf.buffer);
  // SOI
  buf[0] = 0xff;
  buf[1] = 0xd8;
  // APP1
  buf[2] = 0xff;
  buf[3] = 0xe1;
  view.setUint16(4, 34, false);
  // "Exif\0\0"
  buf.set([0x45, 0x78, 0x69, 0x66, 0x00, 0x00], 6);
  const tiff = 12;
  if (littleEndian) {
    buf[tiff] = 0x49;
    buf[tiff + 1] = 0x49;
  } else {
    buf[tiff] = 0x4d;
    buf[tiff + 1] = 0x4d;
  }
  view.setUint16(tiff + 2, 0x002a, littleEndian);
  view.setUint32(tiff + 4, 8, littleEndian);
  const ifd = tiff + 8;
  view.setUint16(ifd, 1, littleEndian);
  view.setUint16(ifd + 2, 0x0112, littleEndian);
  view.setUint16(ifd + 4, 3, littleEndian);
  view.setUint32(ifd + 6, 1, littleEndian);
  view.setUint16(ifd + 10, orientation, littleEndian);

  // SOF0 at offset 38
  const sof = 38;
  buf[sof] = 0xff;
  buf[sof + 1] = 0xc0;
  view.setUint16(sof + 2, 11, false);
  buf[sof + 4] = 8;
  view.setUint16(sof + 5, height, false);
  view.setUint16(sof + 7, width, false);
  buf[sof + 9] = 3;
  // SOS
  buf[52] = 0xff;
  buf[53] = 0xda;
  return buf;
}

test('parseExifOrientation parses orientations 1..8 in both II and MM byte orders and handles invalid inputs', () => {
  for (const littleEndian of [true, false]) {
    for (let orientation = 1; orientation <= 8; orientation++) {
      const jpeg = buildJpegWithExif(orientation, littleEndian);
      assert.equal(parseExifOrientation(jpeg), orientation);
    }
  }
  assert.equal(parseExifOrientation(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a])), 1);
  assert.equal(parseExifOrientation(new Uint8Array([0xff, 0xd8, 0xff, 0xe1, 0x00, 0x04])), 1);
  assert.equal(parseExifOrientation(new Uint8Array(0)), 1);
});

test('computeOrientedDimensions & computeTargetDimensions preserve aspect ratio and never upscale', () => {
  assert.deepEqual(computeOrientedDimensions(4032, 3024, 1), { width: 4032, height: 3024 });
  assert.deepEqual(computeOrientedDimensions(4032, 3024, 6), { width: 3024, height: 4032 });
  assert.deepEqual(computeOrientedDimensions(4032, 3024, 8), { width: 3024, height: 4032 });

  assert.deepEqual(computeTargetDimensions(4032, 3024, COMPRESSION_MAX_EDGE), { width: 1600, height: 1200 });
  assert.deepEqual(computeTargetDimensions(3024, 4032, COMPRESSION_MAX_EDGE), { width: 1200, height: 1600 });
  assert.deepEqual(computeTargetDimensions(1200, 900, COMPRESSION_MAX_EDGE), { width: 1200, height: 900 });
});

test('prepareImageForUpload applies 1600px JPEG 0.82 EXIF-baked default vs byte-identical Original Quality', async t => {
  const origBitmap = globalThis.createImageBitmap;
  const origDoc = globalThis.document;
  const canvasCalls = [];

  globalThis.createImageBitmap = async (_file, opts) => ({
    width: opts?.imageOrientation === 'from-image' ? 3024 : 4032,
    height: opts?.imageOrientation === 'from-image' ? 4032 : 3024,
    close() {},
  });

  globalThis.document = {
    createElement(tag) {
      assert.equal(tag, 'canvas');
      const canvas = {
        width: 0,
        height: 0,
        getContext() {
          return {
            fillStyle: '',
            fillRect() {},
            save() {},
            restore() {},
            translate() {},
            scale() {},
            rotate() {},
            drawImage() {},
          };
        },
        toBlob(cb, mime, quality) {
          canvasCalls.push({ width: canvas.width, height: canvas.height, mime, quality });
          cb(new Blob([new Uint8Array(1024)], { type: mime }));
        },
      };
      return canvas;
    },
  };

  t.after(() => {
    globalThis.createImageBitmap = origBitmap;
    globalThis.document = origDoc;
  });

  const bigJpegBytes = new Uint8Array(512 * 1024);
  bigJpegBytes.set(buildJpegWithExif(6, true, 4032, 3024), 0);
  const inputFile = new File([bigJpegBytes], 'IMG_1024.JPG', { type: 'image/jpeg' });

  const compressed = await prepareImageForUpload(inputFile, 'compressed');
  assert.equal(compressed.skippedReencode, false);
  assert.equal(compressed.file.type, 'image/jpeg');
  assert.equal(compressed.metadata.uploadMode, 'compressed');
  assert.equal(compressed.metadata.originalWidth, 3024);
  assert.equal(compressed.metadata.originalHeight, 4032);
  assert.equal(compressed.metadata.originalBytes, inputFile.size);
  assert.equal(compressed.metadata.encodedWidth, 1200);
  assert.equal(compressed.metadata.encodedHeight, 1600);
  assert.equal(compressed.metadata.encodedBytes, 1024);
  assert.equal(compressed.metadata.exifBaked, true);
  assert.deepEqual(canvasCalls[0], {
    width: 1200,
    height: 1600,
    mime: 'image/jpeg',
    quality: COMPRESSION_JPEG_QUALITY,
  });

  // Original mode preserves exact File instance and bytes unmodified
  const original = await prepareImageForUpload(inputFile, 'original');
  assert.equal(original.skippedReencode, true);
  assert.equal(original.file, inputFile);
  assert.equal(original.metadata.uploadMode, 'original');
  assert.equal(original.metadata.originalWidth, 3024);
  assert.equal(original.metadata.originalHeight, 4032);
  assert.equal(original.metadata.encodedWidth, 3024);
  assert.equal(original.metadata.encodedHeight, 4032);
  assert.equal(original.metadata.encodedBytes, inputFile.size);
  assert.equal(original.metadata.exifBaked, false);

  // Small already-oriented JPEG <= 1600px and <= 250 KiB skips re-encode in compressed mode
  const smallJpegBytes = new Uint8Array(120 * 1024);
  smallJpegBytes.set(buildJpegWithExif(1, false, 1200, 900), 0);
  const smallFile = new File([smallJpegBytes], 'small.jpg', { type: 'image/jpeg' });
  globalThis.createImageBitmap = async () => ({ width: 1200, height: 900, close() {} });
  const fastPath = await prepareImageForUpload(smallFile, 'compressed');
  assert.equal(fastPath.skippedReencode, true);
  assert.equal(fastPath.file, smallFile);
  assert.equal(fastPath.metadata.exifBaked, true);

  // HEIC in original mode transcodes at full original dimensions (q=0.95)
  const heicFile = new File([new Uint8Array(2048)], 'IMG_HEIC.HEIC', { type: 'image/heic' });
  globalThis.createImageBitmap = async () => ({ width: 4032, height: 3024, close() {} });
  const heicOriginal = await prepareImageForUpload(heicFile, 'original');
  assert.equal(heicOriginal.skippedReencode, false);
  assert.equal(heicOriginal.metadata.uploadMode, 'original');
  assert.equal(heicOriginal.metadata.encodedWidth, 4032);
  assert.equal(heicOriginal.metadata.encodedHeight, 3024);
  assert.equal(heicOriginal.metadata.exifBaked, true);
  assert.equal(canvasCalls.at(-1).quality, 0.95);
});

test('StorageService defaults uploadMode to compressed and toggles original', t => {
  const origStorage = globalThis.localStorage;
  const store = new Map();
  globalThis.localStorage = {
    getItem: k => (store.has(k) ? store.get(k) : null),
    setItem: (k, v) => store.set(k, String(v)),
    removeItem: k => store.delete(k),
  };
  t.after(() => {
    globalThis.localStorage = origStorage;
  });

  assert.equal(StorageService.getUploadMode(), 'compressed');
  StorageService.setUploadMode('original');
  assert.equal(StorageService.getUploadMode(), 'original');
  StorageService.setUploadMode('compressed');
  assert.equal(StorageService.getUploadMode(), 'compressed');
});

test('ApiService.uploadImage forwards UploadImageMetadata to remote, LAN chunked /complete, and legacy XHR headers', async t => {
  const origFetch = globalThis.fetch;
  const origXhr = globalThis.XMLHttpRequest;
  const origTransport = globalThis.__compressionTestTransport;

  const metadata = {
    uploadMode: 'compressed',
    originalWidth: 4032,
    originalHeight: 3024,
    originalBytes: 5_000_000,
    encodedWidth: 1600,
    encodedHeight: 1200,
    encodedBytes: 240_000,
    exifBaked: true,
  };
  const file = new File([new Uint8Array(256)], 'photo.jpg', { type: 'image/jpeg' });

  let remoteCaptured = null;
  globalThis.__compressionTestTransport = {
    command: async () => ({ connected: true }),
    upload: async (_dev, _file, _prog, opts) => {
      remoteCaptured = opts;
      return { transfer: 'tx-remote-1' };
    },
  };

  let completeBody = null;
  globalThis.fetch = async (url, init) => {
    if (String(url).endsWith('/chunk')) {
      return new Response(JSON.stringify({ nextExpectedOffset: 256, isComplete: true }), { status: 200 });
    }
    if (String(url).endsWith('/complete')) {
      completeBody = JSON.parse(init.body);
      return new Response(JSON.stringify({ transferId: 'tx-lan-1' }), { status: 200 });
    }
    return new Response('{}', { status: 404 });
  };

  const xhrHeaders = {};
  globalThis.XMLHttpRequest = class {
    upload = {};
    open() {}
    setRequestHeader(k, v) {
      xhrHeaders[k.toLowerCase()] = v;
    }
    send() {
      this.status = 200;
      this.responseText = JSON.stringify({ photoId: 'tx-legacy-1', status: 'stored' });
      this.onload?.();
    }
  };

  t.after(() => {
    globalThis.fetch = origFetch;
    globalThis.XMLHttpRequest = origXhr;
    globalThis.__compressionTestTransport = origTransport;
  });

  await ApiService.uploadImage(
    {
      deviceId: 'p1',
      deviceName: 'PC',
      desktopEndpoint: 'peer://genie3d-v1',
      desktopFingerprint: 'pk',
      accessToken: '',
      pairedAt: 0,
      remote: { service: 'peer://genie3d-v1', deviceId: 'p1', desktopPublicKey: 'pk', identity: {}, deviceToken: '', name: 'PC' },
    },
    's1',
    file,
    'a'.repeat(64),
    undefined,
    { transferId: 'tx-1', metadata },
  );
  assert.deepEqual(remoteCaptured.metadata, metadata);

  await ApiService.uploadImage(
    {
      deviceId: 'p1',
      deviceName: 'PC',
      desktopEndpoint: 'http://192.168.1.10:8765',
      desktopFingerprint: 'pk',
      accessToken: 'tok',
      pairedAt: 0,
    },
    's1',
    file,
    'a'.repeat(64),
    undefined,
    { transferId: 'tx-lan-1', metadata },
  );
  assert.deepEqual(completeBody.metadata, metadata);

  await ApiService.uploadImage(
    {
      deviceId: 'p1',
      deviceName: 'PC',
      desktopEndpoint: 'http://192.168.1.10:8765',
      desktopFingerprint: 'pk',
      accessToken: 'tok',
      pairedAt: 0,
    },
    's1',
    file,
    'a'.repeat(64),
    undefined,
    { metadata },
  );
  assert.equal(xhrHeaders['x-genie-upload-mode'], 'compressed');
  assert.deepEqual(JSON.parse(xhrHeaders['x-genie-image-metadata']), metadata);
});
