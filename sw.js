// Offline support: LifeQuesting keeps working with no signal (e.g. underground at an MRT station).
const V = 'lifequesting-v10';
const CORE = ['./', './index.html', './brand/lifequesting-logo-white.svg', './config.js', './manifest.webmanifest', './icon-192.png', './icon-512.png', './icon-maskable-512.png', './apple-touch-icon.png', './favicon.png', './sfx/quest.mp3', './sfx/levelup.mp3', './sfx/chest.mp3', './sfx/rare.mp3', './sfx/hit.mp3', './sfx/zap.mp3', './sfx/fail.mp3'];
self.addEventListener('install', e => {
  e.waitUntil(caches.open(V).then(c => Promise.all(CORE.map(u => c.add(u).catch(() => {})))).then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== V).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  const mine = u.origin === location.origin;
  const lib = u.hostname === 'cdn.jsdelivr.net' || u.hostname === 'fonts.googleapis.com' || u.hostname === 'fonts.gstatic.com';
  if (!mine && !lib) return; // never cache Supabase data (friends, chat, saves)
  if (mine && (r.mode === 'navigate' || u.pathname.endsWith('/index.html') || u.pathname.endsWith('/config.js'))) {
    // Newest version when online, saved copy when offline.
    e.respondWith(fetch(r).then(res => { const c = res.clone(); caches.open(V).then(x => x.put(r.mode === 'navigate' && !/\/(privacy|terms)(\.html)?$/.test(u.pathname) ? './index.html' : r, c)); return res; })
      .catch(() => caches.match(r).then(m => m || caches.match('./index.html'))));
    return;
  }
  e.respondWith(caches.match(r).then(m => m || fetch(r).then(res => {
    if (res.ok || res.type === 'opaque') { const c = res.clone(); caches.open(V).then(x => x.put(r, c)); }
    return res;
  })));
});
