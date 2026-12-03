// Lightweight SW for Android/Chrome「安裝／加入主畫面」資格。
// 唔做 cache、唔攔截失敗請求——避免 Flutter stub SW 嘅 unregister+reload 迴圈。
self.addEventListener('install', (event) => {
  self.skipWaiting();
});
self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});
// 唔 call respondWith → 瀏覽器照常走網絡（本機 CanvasKit／API 唔受影響）。
