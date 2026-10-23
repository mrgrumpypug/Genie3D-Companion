// Deterministic exports of the approved SVG; no generative artwork or redesign.
// Usage: NODE_PATH=<directory containing sharp> node generate.cjs
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const sharp = require('sharp');
const root = __dirname;
const source = fs.readFileSync(path.join(root, 'source/app-icon-square.svg'));
const svg = source.toString('utf8');
const canvas = 4267;
const sphereRadius = 1402.156;
const scale = (canvas * 0.60) / (sphereRadius * 2);
const outputs = [];
const write = (name, value) => {
  const file = path.join(root, name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, value);
};
function raster(text, size) {
  // SVG declares percentage dimensions; assign an explicit render viewport only.
  return sharp(Buffer.from(text.replace('width="100%" height="100%"',
    `width="${canvas}" height="${canvas}"`))).resize(size, size);
}
async function png(name, text, size, opaque) {
  let pipeline = raster(text, size);
  // Exact source background is 4266.667 on a 4267 canvas: flatten prevents an
  // antialiased transparent subpixel at the far edge in platform PNG exports.
  if (opaque) pipeline = pipeline.flatten({ background: '#000000' }).removeAlpha();
  const data = await pipeline.png().toBuffer();
  write(name, data);
  outputs.push({ path: name, size, opaque, sha256: hash(data) });
}
const hash = data => crypto.createHash('sha256').update(data).digest('hex');
async function main() {
  for (const size of [192, 512]) {
    await png(`pwa/icon-${size}.png`, svg, size, true);
    await png(`pwa/icon-maskable-${size}.png`, svg, size, true);
  }
  await png('pwa/apple-touch-icon.png', svg, 180, true);
  for (const size of [16, 32, 48]) await png(`pwa/favicon-${size}.png`, svg, size, true);
  await png('ios/AppIcon.appiconset/AppIcon-1024.png', svg, 1024, true);
  write('ios/AppIcon.appiconset/Contents.json', JSON.stringify({
    images: [{ filename: 'AppIcon-1024.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }],
    info: { author: 'xcode', version: 1 }
  }, null, 2) + '\n');
  const foreground = svg.replace(/<g id="layer-background">[\s\S]*?<\/g>/, '');
  if (foreground === svg) throw new Error('Expected background group missing');
  const start = foreground.indexOf('<svg');
  const bodyStart = foreground.indexOf('>', start) + 1;
  const bodyEnd = foreground.lastIndexOf('</svg>');
  const adaptive = foreground.slice(0, bodyStart) +
    `<g transform="translate(${canvas / 2} ${canvas / 2}) scale(${scale}) translate(${-canvas / 2} ${-canvas / 2})">` +
    foreground.slice(bodyStart, bodyEnd) + '</g></svg>';
  write('android/foreground.svg', adaptive);
  for (const [density, foregroundSize, legacySize] of [
    ['mdpi', 108, 48], ['hdpi', 162, 72], ['xhdpi', 216, 96],
    ['xxhdpi', 324, 144], ['xxxhdpi', 432, 192]
  ]) {
    await png(`android/res/mipmap-${density}/ic_launcher_foreground.png`, adaptive, foregroundSize, false);
    await png(`android/res/mipmap-${density}/ic_launcher.png`, svg, legacySize, true);
  }
  const adaptiveXml = '<?xml version="1.0" encoding="utf-8"?>\n' +
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n' +
    '    <background android:drawable="@color/ic_launcher_background" />\n' +
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n</adaptive-icon>\n';
  write('android/res/mipmap-anydpi-v26/ic_launcher.xml', adaptiveXml);
  write('android/res/mipmap-anydpi-v26/ic_launcher_round.xml', adaptiveXml);
  write('android/res/values/icon_colors.xml', '<?xml version="1.0" encoding="utf-8"?>\n' +
    '<resources>\n    <color name="ic_launcher_background">#000000</color>\n</resources>\n');
  write('pwa/manifest.icons.json', JSON.stringify({ icons: [
    ...[192, 512].map(size => ({ src: `icons/icon-${size}.png`, sizes: `${size}x${size}`, type: 'image/png', purpose: 'any' })),
    ...[192, 512].map(size => ({ src: `icons/icon-maskable-${size}.png`, sizes: `${size}x${size}`, type: 'image/png', purpose: 'maskable' }))
  ] }, null, 2) + '\n');
  write('pwa/head.html', '<!-- Copy assets into public/icons; merge manifest.icons.json into the real manifest. -->\n' +
    '<link rel="apple-touch-icon" sizes="180x180" href="/icons/apple-touch-icon.png">\n' +
    '<link rel="icon" type="image/png" sizes="32x32" href="/icons/favicon-32.png">\n' +
    '<link rel="icon" type="image/png" sizes="16x16" href="/icons/favicon-16.png">\n');
  // Mask previews are review artifacts, never app assets. Include Android's
  // conservative 66/108 safe circle, tighter than its usual visible masks.
  const size = 256;
  const square = await raster(svg, size).flatten({ background: '#000000' }).png().toBuffer();
  const android = await raster(adaptive, size).flatten({ background: '#000000' }).png().toBuffer();
  const shapes = [
    null,
    '<rect width="256" height="256" rx="57" fill="white"/>',
    '<circle cx="128" cy="128" r="128" fill="white"/>',
    `<circle cx="128" cy="128" r="${128 * 66 / 108}" fill="white"/>`
  ];
  const composites = [];
  for (let i = 0; i < shapes.length; i++) {
    let data = i === 3 ? android : square;
    if (shapes[i]) data = await sharp(data).ensureAlpha().composite([{
      input: Buffer.from(`<svg width="256" height="256">${shapes[i]}</svg>`), blend: 'dest-in'
    }]).png().toBuffer();
    composites.push({ input: data, left: 20 + i * 276, top: 20 });
  }
  const preview = await sharp({ create: { width: 1124, height: 296, channels: 3, background: '#303038' } })
    .composite(composites).png().toBuffer();
  write('preview-masks.png', preview);
  const validation = [];
  for (const entry of outputs) {
    const file = path.join(root, entry.path);
    const meta = await sharp(file).metadata();
    const stats = await sharp(file).stats();
    if (meta.width !== entry.size || meta.height !== entry.size) throw new Error(`Bad dimensions: ${entry.path}`);
    if (entry.opaque && !stats.isOpaque) throw new Error(`Unexpected transparency: ${entry.path}`);
    if (!entry.opaque && (!meta.hasAlpha || stats.isOpaque)) throw new Error(`Missing foreground transparency: ${entry.path}`);
    validation.push({ path: entry.path, dimensions: true, alpha: true });
  }
  write('asset-manifest.json', JSON.stringify({
    source: { path: 'source/app-icon-square.svg', sha256: hash(source), originalFilename: 'halftone-sphere-app-icon final square.svg' },
    generator: { sharp: sharp.versions.sharp, vips: sharp.versions.vips },
    geometry: { canvas, sphereDiameterFraction: sphereRadius * 2 / canvas, pwaSafeDiameterFraction: 0.8,
      androidForegroundScale: scale, androidSphereDiameterFraction: 0.60, androidSafeDiameterFraction: 66 / 108 },
    assets: outputs, validation
  }, null, 2) + '\n');
  console.log(`PASS: ${outputs.length} PNG dimensions/alpha checks; source SHA-256 ${hash(source)}`);
}
main().catch(error => { console.error(error); process.exitCode = 1; });
