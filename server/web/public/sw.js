// v2.1 §4.2: the Board opens offline. The page and its bundle come from the network first (so an update shows), hashed
// assets and fonts from the cache first; the API is never cached (edits already wait in IndexedDB).
const CACHE = "board-v1";
const SHELL = ["/whiteboard", "/whiteboard/assets/app.js", "/whiteboard/assets/app.css"];

self.addEventListener("install", (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (e) => {
  e.waitUntil(caches.keys().then((names) => Promise.all(names.filter((n) => n !== CACHE).map((n) => caches.delete(n))))
    .then(() => self.clients.claim()));
});

self.addEventListener("fetch", (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== "GET" || url.origin !== location.origin || url.pathname.startsWith("/v1/")) return;
  const fresh = e.request.mode === "navigate" || /\/assets\/app\.(js|css)$/.test(url.pathname);
  const put = (r) => {
    if (r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put(e.request, copy)); }
    return r;
  };
  e.respondWith(fresh
    ? fetch(e.request).then(put).catch(() => caches.match(e.request).then((r) => r || caches.match("/whiteboard")))
    : caches.match(e.request).then((r) => r || fetch(e.request).then(put)));
});
