// Fallback: remove HTML splash once Flutter paints the first frame.
window.addEventListener('flutter-first-frame', function () {
  var s = document.getElementById('splash');
  if (s) s.remove();
});
// PWA installability (Android Chrome). iOS 用 apple-touch-icon／meta，唔靠 SW。
if ('serviceWorker' in navigator) {
  window.addEventListener('load', function () {
    navigator.serviceWorker.register('pwa_sw.js', { scope: './' }).catch(function () {});
  });
}
