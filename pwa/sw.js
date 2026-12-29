// The packaging script replaces the development marker with the bundle digest.
const build = "development";
const prefix = "focuselle-day:" + self.registration.scope + ":";
const version = prefix + build;
const assets = [
  "./",
  "index.html",
  "style.css",
  "app.js",
  "account-sync.js",
  "pro-entitlement.js",
  "pro-planner.js",
  "pro-analytics.js",
  "pro-templates.js",
  "pro-ui.js",
  "day.json",
  "manifest.webmanifest",
  "icon.png",
  "icon192.png",
  "inter-latin-wght-normal.woff2",
  "inter-cyrillic-wght-normal.woff2",
].map((path) => new URL(path, self.registration.scope).href);

self.addEventListener("install", (event) => {
  if (build === "development") event.waitUntil(self.skipWaiting());
  event.waitUntil(
    caches
      .open(version)
      .then((cache) =>
        cache.addAll(
          assets.map((url) => new Request(url, { cache: "reload" })),
        ),
      ),
  );
});

// Let old clients finish with their own version, including any running timer.
self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((key) => key.startsWith(prefix) && key !== version)
            .map((key) => caches.delete(key)),
        ),
      ),
  );
});

self.addEventListener("fetch", (event) => {
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  url.search = "";
  if (!assets.includes(url.href)) return;
  event.respondWith(
    (async () => {
      const cache = await caches.open(version);
      const saved = await cache.match(url.href);
      if (saved && build !== "development") return saved;
      try {
        // Do not let the HTTP cache mask local changes while testing the PWA.
        const response = await fetch(
          event.request,
          build === "development" ? { cache: "no-store" } : {},
        );
        return response.ok || !saved ? response : saved;
      } catch {
        return saved || Response.error();
      }
    })(),
  );
});
