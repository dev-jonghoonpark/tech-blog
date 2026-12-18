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

// use `NetworkFirst` strategy for root page
workbox.routing.registerRoute(
  /^\/$/,
  new workbox.strategies.NetworkFirst()
);

// use `NetworkFirst` strategy for html
workbox.routing.registerRoute(
  /\.html$/,
  new workbox.strategies.NetworkFirst()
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