const CACHE_PREFIX = 'genie3d-pwa-alpha-';
const CACHE_SCOPE = ':' + self.registration.scope;
const CACHE_NAME = CACHE_PREFIX + 'v2' + CACHE_SCOPE;

function resolveScoped(relPath) {
  return new URL(relPath, self.registration.scope).toString();
}

const CORE_SHELL_PATHS = [
  './',
  './index.html',
  './manifest.webmanifest',
  './icon-192.png',
  './icon-512.png',
  './icon-maskable-192.png',
  './icon-maskable-512.png',
  './favicon-16.png',
  './favicon-32.png',
  './favicon-48.png',
  './apple-touch-icon.png',
];

async function precacheShell() {
  const cache = await caches.open(CACHE_NAME);
  await Promise.all(
    CORE_SHELL_PATHS.map(p =>
      cache.add(resolveScoped(p)).catch(() => undefined),
    ),
  );
  try {
    const indexRes = await fetch(resolveScoped('./index.html'), { cache: 'no-cache' });
    if (indexRes.ok) {
      const html = await indexRes.clone().text();
      await cache.put(resolveScoped('./index.html'), indexRes);
      const assetRefs = new Set();
      for (const match of html.matchAll(/(?:src|href)=["']([^"']*assets\/[^"']+)["']/g)) {
        assetRefs.add(resolveScoped(match[1]));
      }
      await Promise.all([...assetRefs].map(url => cache.add(url).catch(() => undefined)));
    }
  } catch {
    // Ignore precache errors when installing offline
  }
}

self.addEventListener('install', event => {
  event.waitUntil(precacheShell().then(() => self.skipWaiting()));
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches
      .keys()
      .then(keys =>
        Promise.all(
          keys
            .filter(key => key.startsWith(CACHE_PREFIX) && key.endsWith(CACHE_SCOPE) && key !== CACHE_NAME)
            .map(key => caches.delete(key)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (url.pathname.includes('/api/')) return;

  const indexKey = resolveScoped('./index.html');
  const scopePath = new URL('./', self.registration.scope).pathname;

  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request)
        .then(response => {
          if (response && response.ok && response.type === 'basic') {
            const copy = response.clone();
            caches.open(CACHE_NAME).then(cache => cache.put(indexKey, copy)).catch(() => undefined);
          }
          return response;
        })
        .catch(async () => {
          const cache = await caches.open(CACHE_NAME);
          return (await cache.match(request)) || (await cache.match(indexKey)) || Response.error();
        }),
    );
    return;
  }

  const isHashedAsset = url.pathname.startsWith(`${scopePath}assets/`) || url.pathname.includes('/assets/');
  const isStaticAsset =
    isHashedAsset ||
    /\.(png|svg|webmanifest|ico|woff2?|css|js)$/i.test(url.pathname);

  if (isStaticAsset) {
    event.respondWith(
      caches.open(CACHE_NAME).then(async cache => {
        const cached = await cache.match(request);
        if (cached) return cached;
        try {
          const response = await fetch(request);
          if (response && response.ok && response.type === 'basic') {
            cache.put(request, response.clone()).catch(() => undefined);
          }
          return response;
        } catch {
          return cached || Response.error();
        }
      }),
    );
  }
});
