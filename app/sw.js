// Garde l'interface en cache pour qu'elle s'ouvre vite, même avec un réseau faible.
// Les données viennent toujours du réseau (jamais de vieux chiffres en cache).
const CACHE = 'foncier-v1';
const FICHIERS = ['./', 'index.html', 'css/style.css', 'js/app.js', 'js/donnees.js', 'js/config.js', 'data/demo.js',
                  'manifest.webmanifest', 'icons/icon-192.png',
                  'vendor/leaflet/leaflet.js', 'vendor/leaflet/leaflet.css', 'vendor/supabase/supabase.js'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(FICHIERS)));
  self.skipWaiting();
});
self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k)))));
  self.clients.claim();
});
self.addEventListener('fetch', e => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.origin !== location.origin) return;
  // Réseau d'abord, cache si pas de réseau
  e.respondWith(
    fetch(e.request).then(r => {
      if (r.ok) {
        const copie = r.clone();
        caches.open(CACHE).then(c => c.put(e.request, copie));
      }
      return r;
    }).catch(() => caches.match(e.request))
  );
});
