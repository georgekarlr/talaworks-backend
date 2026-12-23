/** Only reviewed, non-personal public resources may use this cache. */
export type PublicCacheRule={path:string;revision:string;ttlSeconds:number;maxBytes:number;validate:(value:unknown)=>boolean};
export type PublicCacheStore={match:(key:Request)=>Promise<Response|undefined>;put:(key:Request,response:Response)=>Promise<void>};
const blockedHeaders=['authorization','cookie','proxy-authorization','origin','range','if-match','if-none-match','if-modified-since','if-unmodified-since','if-range'];
const blockedPath=/^\/(?:api\/v1\/(?:auth|capabilities|organizations|groups|invitations|data-submissions|file-intake)(?:\/|$)|health(?:\/|$)|ready(?:\/|$)|api\/v1\/health(?:\/|$))/;
const revisionPattern=/^[A-Za-z0-9_-]{1,100}$/;
export function publicCacheKey(request:Request,origin:string,enabled:boolean,rule:PublicCacheRule):Request|null{
 if(!enabled||request.method!=='GET'||blockedHeaders.some(h=>request.headers.has(h)))return null;
 const url=new URL(request.url);
 if(url.protocol!=='https:'||url.origin!==origin||url.pathname!==rule.path||url.search||url.hash||blockedPath.test(url.pathname)||!/^\/api\/v1\/public\/[a-z0-9-]+$/.test(rule.path))return null;
 if(!revisionPattern.test(rule.revision)||!Number.isInteger(rule.ttlSeconds)||rule.ttlSeconds<1||rule.ttlSeconds>60||!Number.isInteger(rule.maxBytes)||rule.maxBytes<1||rule.maxBytes>65536)return null;
 return new Request(origin+'/.internal/public-cache/v1/'+rule.revision+rule.path,{method:'GET'});
}
function publicResponse(value:unknown,ttl:number){return Response.json(value,{headers:{'cache-control':`public, max-age=${ttl}`,'x-content-type-options':'nosniff'}});}
function clientResponse(value:unknown){return Response.json(value,{headers:{'cache-control':'no-store','x-content-type-options':'nosniff'}});}
/** load is a server-selected public projection, not an arbitrary upstream HTTP response. */
export async function servePublicResource(request:Request,options:{origin:string;enabled:boolean;rule:PublicCacheRule;store:PublicCacheStore;load:()=>Promise<unknown>}):Promise<Response>{
 const {origin,enabled,rule,store,load}=options;
 const key=publicCacheKey(request,origin,enabled,rule);
 const valid=(value:unknown)=>{try{return rule.validate(value)&&new TextEncoder().encode(JSON.stringify(value)).byteLength<=rule.maxBytes;}catch{return false;}};
 if(key){try{
  const hit=await store.match(key);
  if(hit&&hit.status===200&&hit.headers.get('cache-control')===`public, max-age=${rule.ttlSeconds}`){
   const raw=await hit.text();
   if(new TextEncoder().encode(raw).byteLength<=rule.maxBytes){const value:unknown=JSON.parse(raw);if(valid(value))return clientResponse(value);}
  }
 }catch{/* cache failure is not an authorization or origin failure */}}
 const value=await load();
 if(!valid(value))return Response.json({error:'SERVICE_UNAVAILABLE'},{status:503,headers:{'cache-control':'no-store'}});
 if(!key)return clientResponse(value);
 const response=publicResponse(value,rule.ttlSeconds);
 try{await store.put(key,response.clone());}catch{/* authoritative response remains available */}
 return clientResponse(value);
}
