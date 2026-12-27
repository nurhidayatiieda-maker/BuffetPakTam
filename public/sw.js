// Noti desktop untuk admin. Isyarat push tidak membawa maklumat pelanggan.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

const adminWindows = async () => (await self.clients.matchAll({ type: 'window', includeUncontrolled: true }))
  .filter(w => new URL(w.url).searchParams.get('mode') === 'admin');

self.addEventListener('push', (e) => e.waitUntil((async () => {
  (await adminWindows()).forEach(w => w.postMessage('tempahan')); // panel yang terbuka terus mengambil data terkini
  await self.registration.showNotification('Tempahan baharu diterima', {
    body: 'Tekan untuk membuka Panel Admin.',
    tag: 'tempahan',
    renotify: true,
    requireInteraction: true
  });
})()));

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  e.waitUntil((async () => {
    const [open] = await adminWindows();
    return open ? open.focus() : self.clients.openWindow('/?mode=admin');
  })());
});
