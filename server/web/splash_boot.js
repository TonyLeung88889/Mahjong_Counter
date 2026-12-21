// Fallback: remove HTML splash once Flutter paints the first frame.
window.addEventListener('flutter-first-frame', function () {
  var s = document.getElementById('splash');
  if (s) s.remove();
});
// PWA installability (Android Chrome). iOS 用 apple-touch-icon／meta，唔靠 SW。
// 順手清理舊版 flutter_service_worker 同 flutter-* CacheStorage，防止瀏覽器長期鎖死舊版。
if ('serviceWorker' in navigator) {
  window.addEventListener('load', function () {
    navigator.serviceWorker.getRegistrations().then(function (regs) {
      regs.forEach(function (r) {
        var url = (r.active && r.active.scriptURL) ||
          (r.waiting && r.waiting.scriptURL) ||
          (r.installing && r.installing.scriptURL) || '';
        if (url.indexOf('flutter_service_worker') !== -1) {
          r.unregister().catch(function () {});
        }
      });
    }).catch(function () {});
    if ('caches' in window) {
      caches.keys().then(function (keys) {
        keys.forEach(function (k) {
          if (k.indexOf('flutter-') === 0) {
            caches.delete(k).catch(function () {});
          }
        });
      }).catch(function () {});
    }
    navigator.serviceWorker.register('pwa_sw.js', { scope: './' }).catch(function () {});
  });
}
