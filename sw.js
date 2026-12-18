/* Zuri offline shell. Bump VER with every release. */
const VER="zuri-v25",SHELL=["./","index.html","config.js","manifest.webmanifest","icon-192.png","icon-512.png","logo.jpg"];
self.addEventListener("install",e=>{e.waitUntil(caches.open(VER).then(c=>Promise.allSettled(SHELL.map(u=>c.add(new Request(u,{cache:"reload"}))))).then(()=>self.skipWaiting()))});
self.addEventListener("activate",e=>{e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x!==VER&&x.startsWith("zuri-")).map(x=>caches.delete(x)))).then(()=>self.clients.claim()))});
self.addEventListener("fetch",e=>{const r=e.request;if(r.method!=="GET")return;const u=new URL(r.url);
 if(/^(cdn\.jsdelivr\.net|cdnjs\.cloudflare\.com)$/.test(u.hostname)){e.respondWith(caches.open(VER).then(c=>c.match(r).then(h=>h||fetch(r).then(n=>{if(n&&n.ok)c.put(r,n.clone());return n}))));return}
 if(u.origin!==location.origin)return;
 e.respondWith(fetch(r).then(n=>{if(n&&n.ok){const cp=n.clone();caches.open(VER).then(c=>c.put(r,cp))}return n}).catch(()=>caches.match(r,{ignoreSearch:true}).then(h=>h||(r.mode==="navigate"?caches.match("index.html"):undefined)||new Response("Offline",{status:503}))))});
