const V='gibush-v20261216134210';
const CORE=['./','index.html','app/index.html','app.webmanifest','coach/index.html','coach.webmanifest','gibush-192.png','gibush-512.png','coach-192.png','coach-512.png'];
/* manifest and icons always from the network first, so the home-screen name and icon can update */
self.addEventListener('install',e=>{e.waitUntil(caches.open(V).then(c=>c.addAll(CORE)).catch(()=>{}))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==V).map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
self.addEventListener('message',e=>{if(e.data==='skip')self.skipWaiting()});
self.addEventListener('fetch',e=>{const r=e.request;if(r.method!=='GET')return;const u=new URL(r.url);if(u.origin!==location.origin)return;
 const page=r.mode==='navigate'||u.pathname.endsWith('/')||u.pathname.endsWith('.html');
 if(/\.webmanifest$|(gibush|coach)-\d+\.png$/.test(u.pathname)){e.respondWith(fetch(r).then(res=>{const cp=res.clone();caches.open(V).then(c=>c.put(r,cp));return res}).catch(()=>caches.match(r)));return}
 if(page){const key=/\/coach\/?(index\.html)?$/.test(u.pathname)?'coach/index.html':/\/app\/?(index\.html)?$/.test(u.pathname)?'app/index.html':'index.html';e.respondWith(fetch(r).then(res=>{const cp=res.clone();caches.open(V).then(c=>c.put(key,cp));return res}).catch(()=>caches.match(key).then(m=>m||caches.match('./'))));return}
 e.respondWith(caches.match(r).then(m=>m||fetch(r)))});
