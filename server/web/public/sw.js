// v2.1 §4.2: the Board opens offline. The page comes from the network first (so an update shows); every asset name carries
// a content hash, so assets and fonts come from the cache first. The API is never cached (edits already wait in IndexedDB).
const CACHE = "board-v2";
const SHELL = ["__SHELL__"];  // the page and its bundle, written in by build.mjs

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
  const fresh = e.request.mode === "navigate";
  const put = (r) => {
    if (r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put(e.request, copy)); }
    return r;
  };
  e.respondWith(fresh
    ? fetch(e.request).then(put).catch(() => caches.match(e.request).then((r) => r || caches.match("/whiteboard")))
    : caches.match(e.request).then((r) => r || fetch(e.request).then(put)));
});
