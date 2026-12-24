// service-worker.js

// set names for both precache & runtime cache
workbox.core.setCacheNameDetails({
  prefix: 'dev-jonghoonpark',
  suffix: 'v1.3',
  precache: 'precache',
  runtime: 'runtime-cache'
});

// let Service Worker take control of pages ASAP
workbox.skipWaiting();
workbox.clientsClaim();

// let Workbox handle our precache list
workbox.precaching.precacheAndRoute(self.__precacheManifest);

// draft 글(페이지와 이미지 폴더)은 계속 바뀌므로 캐시하지 않고 항상 네트워크에서 받는다.
// self.__draftPaths는 빌드할 때 _plugins/draft_posts.rb가 채운다.
// 아래의 이미지 CacheFirst 규칙보다 먼저 등록해야 이 규칙이 적용된다.
const draftPaths = self.__draftPaths || [];
workbox.routing.registerRoute(
  ({ url }) => {
    if (url.origin !== self.location.origin) return false;
    const path = decodeURI(url.pathname);
    return draftPaths.some((d) =>
      d.endsWith('/')
        ? path.startsWith(d)
        : path === d || path === d + '/' || path === d + '.html'
    );
  },
  new workbox.strategies.NetworkOnly({ fetchOptions: { cache: 'no-store' } })
);

// 페이지 이동은 항상 네트워크를 먼저 본다. (오프라인일 때만 이전에 방문한 캐시를 쓴다)
// HTML을 precache하면 새 글을 올려도 재방문자에게 이전 목록이 보이므로,
// _config.yml의 pwa.precache_glob_patterns에 HTML을 넣지 않는다.
// no-cache: GitHub Pages의 max-age=600 때문에 브라우저 HTTP 캐시가 쓰이지 않도록 매번 재검증한다.
workbox.routing.registerRoute(
  ({ event }) => event.request.mode === 'navigate',
  new workbox.strategies.NetworkFirst({
    fetchOptions: { cache: 'no-cache' },
    plugins: [new workbox.cacheableResponse.Plugin({ statuses: [200] })]
  })
);

// use `NetworkFirst` strategy for css and js
workbox.routing.registerRoute(
  /\.(?:js|css)$/,
  new workbox.strategies.NetworkFirst()
);

// use `CacheFirst` strategy for images
workbox.routing.registerRoute(
  /assets\/(images|icons)/,
  new workbox.strategies.CacheFirst()
);