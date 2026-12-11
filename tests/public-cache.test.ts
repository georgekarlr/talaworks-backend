import test from 'node:test';
import assert from 'node:assert/strict';
import {publicCacheKey,servePublicResource,type PublicCacheRule} from '../src/workers/public-cache.ts';
const origin='https://talaworks.example';
const path='/api/v1/public/example';
const rule:PublicCacheRule={path,revision:'r1',ttlSeconds:60,maxBytes:256,validate:value=>!!value&&typeof value==='object'&&Object.keys(value).join(',')==='label'&&typeof (value as {label:unknown}).label==='string'};
const request=(suffix=path,init?:RequestInit)=>new Request(origin+suffix,init);
function fixture(){const entries=new Map<string,Response>();let loads=0,reads=0,writes=0;const options={origin,enabled:true,rule,store:{async match(k:Request){reads++;return entries.get(k.url)?.clone();},async put(k:Request,r:Response){writes++;entries.set(k.url,r.clone());}},load:async()=>({label:'public '+(++loads)})};return {options,entries,counts:()=>[loads,reads,writes]};}
test('default off, credentials, origins, private routes and query variants bypass cache',()=>{
 assert.equal(publicCacheKey(request(),origin,false,rule),null);
 for(const header of ['authorization','cookie','origin','range','if-none-match'])assert.equal(publicCacheKey(request(path,{headers:{[header]:'x'}}),origin,true,rule),null);
 for(const p of ['/health','/ready','/api/v1/auth/options','/api/v1/organizations'])assert.equal(publicCacheKey(request(p),origin,true,{...rule,path:p}),null);
 assert.equal(publicCacheKey(request(path+'?x=1'),origin,true,rule),null);
 assert.equal(publicCacheKey(request(path,{method:'POST'}),origin,true,rule),null);
 assert.equal(publicCacheKey(new Request('https://other.example'+path),origin,true,rule),null);
});
test('cache hits, revision invalidation and origin isolation',async()=>{
 const f=fixture();const initial=await servePublicResource(request(),f.options);assert.equal(initial.headers.get('cache-control'),'no-store');assert.deepEqual(await initial.json(),{label:'public 1'});
 assert.deepEqual(await (await servePublicResource(request(),f.options)).json(),{label:'public 1'});
 assert.deepEqual(await (await servePublicResource(request(),{...f.options,rule:{...rule,revision:'r2'}})).json(),{label:'public 2'});
 assert.deepEqual(f.counts(),[2,3,2]);
 assert.notEqual(publicCacheKey(request(),origin,true,rule)?.url,publicCacheKey(new Request('https://other.example'+path),'https://other.example',true,rule)?.url);
});
test('disabled or authenticated request never touches store and returns no-store',async()=>{
 const f=fixture();for(const [r,o] of [[request(),{...f.options,enabled:false}],[request(path,{headers:{authorization:'Bearer test'}}),f.options]] as const){const res=await servePublicResource(r,o);assert.equal(res.headers.get('cache-control'),'no-store');}
 assert.deepEqual(f.counts(),[2,0,0]);
});
test('cache outage falls back to loader; invalid or oversized projection never writes',async()=>{
 const f=fixture();const broken={match:async()=>{throw Error('cache failure');},put:async()=>{throw Error('cache failure');}};
 assert.equal((await servePublicResource(request(),{...f.options,store:broken})).status,200);
 for(const value of [{secret:'private'},{label:'a'.repeat(500)}]){const r=await servePublicResource(request(),{...f.options,load:async()=>value});assert.equal(r.status,503);assert.equal(r.headers.get('cache-control'),'no-store');}
 assert.equal(f.counts()[2],0);
});
