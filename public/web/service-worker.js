// Generated from the exact staged static WebAssembly preview. Do not edit.
const VERSION="190e84f8b5765c18cf90", FILES=["./app.js","./boards.js","./engine/bridge-js.js","./engine/index.js","./engine/instantiate.js","./engine/payload-000.bin","./engine/platforms/browser.js","./engine/platforms/browser.worker.js","./engine/platforms/node.js","./engine/runtime.js","./engine/vendor/browser_wasi_shim/dist/debug.js","./engine/vendor/browser_wasi_shim/dist/fd.js","./engine/vendor/browser_wasi_shim/dist/fs_mem.js","./engine/vendor/browser_wasi_shim/dist/fs_opfs.js","./engine/vendor/browser_wasi_shim/dist/index.js","./engine/vendor/browser_wasi_shim/dist/strace.js","./engine/vendor/browser_wasi_shim/dist/wasi.js","./engine/vendor/browser_wasi_shim/dist/wasi_defs.js","./engine/wasm-payload.json","./h5-test.js","./icon-180.png","./icon-192.png","./icon-512.png","./icon.png","./index.html","./manifest.webmanifest","./rewarded.js","./style.css","./wasm-payload.js"], CHECKS={"./app.js":"8e24574851967020f3386efd512dc8e817cefbb2f6263f1e414c8d33bd3398f3","./boards.js":"f90812c5f95a44f1d20f97119a5718d0be2d71587ab030eaece5d777213ee280","./engine/bridge-js.js":"58c8428704923724fe2a7df6277d953ab69e0bfa246fde82f25c03fc6d3b905f","./engine/index.js":"27480b9009a37519d64e315d2498cf93ab695529c1124feb5366f93e174b9556","./engine/instantiate.js":"9200f53da4cb7468c64be20f73ef1cb602bd5d7387f4f1830408be67e196702a","./engine/payload-000.bin":"2b43f60e1e0183e8db393e2c956b113ff622c304907ade4733cf509f4fb3ea2e","./engine/platforms/browser.js":"7f829a2f4839dfe24ca8e2692358f3dffd0fe7b97889e9c08bfad30e7aea7767","./engine/platforms/browser.worker.js":"5cf73217888d7f80a58d10568f924bb97d2d8840bf1b31ab89df6ddaf790f686","./engine/platforms/node.js":"5cff308fc8d64cff7c31f8c3e17baab7d44cbd09d0e0f8f26e8ff56b29679fa5","./engine/runtime.js":"523de5d094d571f25001d7c79cd4fa30be5db9208e7fb777464290a74e0ef868","./engine/vendor/browser_wasi_shim/dist/debug.js":"a91848ee180529e2a60c05dfb9584cad19cd4e1c6f391fdb76a938bcae4c0328","./engine/vendor/browser_wasi_shim/dist/fd.js":"c15cdb56ab9f88b0de0197aee6e67c47fb4baf56c62b78357f0b3dcb843c96ff","./engine/vendor/browser_wasi_shim/dist/fs_mem.js":"7cdfdd5634807c5aa1bfe5ebda703bee0209128528b3150a03030fbe4e344fba","./engine/vendor/browser_wasi_shim/dist/fs_opfs.js":"fbfedac5731817063421f69b40af9ed72dc700ac8e6b452461582d804bb2299e","./engine/vendor/browser_wasi_shim/dist/index.js":"7e2fd52ee3f728bb0b1d6e449724e0f13e3d586bb25bde6e02a66366175b5605","./engine/vendor/browser_wasi_shim/dist/strace.js":"ece435d3784d928d02bff4d015b7cb686f8c06de8536ff9f8ebc38a8f403a3be","./engine/vendor/browser_wasi_shim/dist/wasi.js":"70ee1f86ca95ac0783d97e081163905f05f288085647cea9ff9d296308e4944b","./engine/vendor/browser_wasi_shim/dist/wasi_defs.js":"23dd11802b72ce94c1aa60cbe1d645a9cd3b20988e649d528f598c46f30a4701","./engine/wasm-payload.json":"a3787f4fee7dad2c598dac5b3e4a10bf47922f2ab624494c82af60ae7c7abcfa","./h5-test.js":"880b48b8e0101127e52318d09dcca22487ea97137d3db48edef0d514b102e2e3","./icon-180.png":"b57f3aa07a55f6155baaee60a4d90e935295dcdbb524fa099e54d7448c56178d","./icon-192.png":"ce5c277ae77adf4fedb735ed9f38b1dda5fac5c9b9f0401509ad89d726b82d74","./icon-512.png":"1734537c099850d3494c5d6c72d820142d8cec10b2c1e5db85cbfbe23e733b94","./icon.png":"5c178fdb84eec5c1bf7afecd1354c1b29def38fe72c53d903ab65492571fc8b3","./index.html":"f954e9a6b86733cd5bc2348a5967c4152ecb8ed94732d20e00b3ae0dcf5fd4ac","./manifest.webmanifest":"8dafd2540da1d38b4422e994800e6929b5f604ded7cd36c0162ee0535579934f","./rewarded.js":"dee4de60034094c09d1c42500bdc0df31c0c9109b081921e5ca1a7037e7de30b","./style.css":"797ca4940f1f46944598d59ff44b16922ba6f6bf32afeb8f5ec941975f53c89d","./wasm-payload.js":"7596c9a91ce599d35ad51e8b552fc63422168e1b63429f079b4b552dda7b2dfa"}
const scope=self.registration.scope
const prefix='logiverse-preview-'+scope+'-'
const key=prefix+VERSION
const pathsByURL=new Map(FILES.map(path=>[new URL(path,scope).pathname,path]))
async function verifiedResponse(path){
  const request=new Request(new URL(path,scope),{cache:'reload'})
  const response=await fetch(request)
  if(!response.ok)throw Error('Offline asset unavailable')
  const digest=new Uint8Array(await crypto.subtle.digest('SHA-256',await response.clone().arrayBuffer()))
  const actual=Array.from(digest,v=>v.toString(16).padStart(2,'0')).join('')
  if(actual!==CHECKS[path])throw Error('Offline asset version mismatch')
  return response
}
function unavailable(){return new Response('This preview version is unavailable. Reconnect and reopen after the update. Your local save is unchanged.',{status:503,headers:{'Content-Type':'text/plain; charset=utf-8','Cache-Control':'no-store'}})}
async function verifiedAsset(path){
  try{
    const cache=await caches.open(key),url=new URL(path,scope).href
    const cached=await cache.match(url)
    if(cached)return cached
    // A browser may evict one file while this worker still controls a page.
    // Only the exact installed version can refill that entry; a newer deployment
    // is never mixed with the current engine/UI.
    const response=await verifiedResponse(path)
    try{await cache.put(url,response.clone())}catch{/* Verified bytes remain safe if storage is full. */}
    return response
  }catch{return unavailable()}
}
self.addEventListener('install', e=>e.waitUntil((async()=>{
  const cache=await caches.open(key)
  try{
    // A new offline shell must be complete before activation. Reload requests
    // bypass the HTTP cache so this release cannot mix old JS and new WASM.
    for(const path of FILES){
      await cache.put(new URL(path,scope).href,await verifiedResponse(path))
    }
  }catch(error){await caches.delete(key);throw error}
})()))
self.addEventListener('activate', e=>e.waitUntil((async()=>{
  for(const cache of await caches.keys())if(cache.startsWith(prefix)&&cache!==key)await caches.delete(cache)
  await self.clients.claim()
})()))
self.addEventListener('fetch', e=>{
  if(e.request.method!=='GET')return
  const url=new URL(e.request.url)
  if(url.origin!==new URL(scope).origin)return
  if(e.request.mode==='navigate'){
    // While this worker is active, navigation and assets use one coherent,
    // complete version. Updates activate after old clients close.
    if(url.pathname===new URL(scope).pathname||url.pathname===new URL('index.html',scope).pathname){
      e.respondWith(verifiedAsset('./index.html'))
    }
    return
  }
  const path=pathsByURL.get(url.pathname)
  if(path)e.respondWith(verifiedAsset(path))
})
