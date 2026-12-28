// Offline cache for the web build. Network first, so a new deploy shows up on
// the next online launch; the cached copy is used only when the network fails.
// Every same-origin GET that succeeds is stored, so after one full online load
// the app (code, CanvasKit, fonts, sqlite3.wasm) opens offline.
const CACHE = 'xpense-v1';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  const url = new URL(req.url);
  if (req.method !== 'GET' || url.origin !== self.location.origin) return;
  // Let Supabase's one-time authorization callback go straight to the app.
  if (req.mode === 'navigate' && url.searchParams.has('code')) return;
  event.respondWith(
    fetch(req)
      .then((res) => {
        if (res.ok) {
          const copy = res.clone();
          caches.open(CACHE).then((c) => c.put(req, copy));
        }
        return res;
      })
      .catch(() => caches.match(req, { ignoreSearch: true })
        .then((hit) => hit || (req.mode === 'navigate' ? caches.match('index.html') : undefined))
        .then((hit) => hit || Response.error())),
  );
});
