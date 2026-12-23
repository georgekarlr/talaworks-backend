import {boundedJson} from '../storage/b2-private-store.ts';
import {features,managedKey,matchesManagedBucket,validCapabilities} from '../storage/managed-application-key.ts';

// This diagnostic never lists files, dispatches transfers or accepts provider URLs from callers.
export async function managedKeyStatus(env:Readonly<Record<string,unknown>>,http:typeof fetch){
 const key=managedKey(env),unverified={status:'unverified'} as const;
 if(!key)return {status:'missing'};
 if(!env.TALAWORKS_B2_BUCKET_PIN)return unverified;
 const signal=AbortSignal.timeout(9000);
 const get=async(url:string,init:RequestInit)=>{
  const r=await http(url,{...init,signal,cache:'no-store',redirect:'manual'});
  if(r.status!==200||r.redirected){await r.body?.cancel().catch(()=>{});throw Error();}
  return boundedJson(r);
 };
 try{
  const basic=Buffer.from(key.keyId+':'+key.applicationKey).toString('base64');
  const a=await get('https://api.backblazeb2.com/b2api/v4/b2_authorize_account',{headers:{Authorization:'Basic '+basic}});
  const api=a?.apiInfo?.storageApi,allowed=api?.allowed,caps=allowed?.capabilities;
  if(!validCapabilities(caps)||typeof api.apiUrl!=='string'||!/^https:\/\/api[0-9]+\.backblazeb2\.com$/.test(api.apiUrl)||
     typeof a?.authorizationToken!=='string'||!/^[!-~]{1,4096}$/.test(a.authorizationToken))return unverified;
  const bucket=allowed.buckets?.[0],name='talaworks-production';
  if(!Array.isArray(allowed.buckets)||allowed.buckets.length!==1||!bucket||
   !matchesManagedBucket(a.accountId,bucket.id,name,env.TALAWORKS_B2_BUCKET_PIN)||
   (bucket.name!=null&&bucket.name!==name))return {status:'scope'};
  const result={granted:features.filter(c=>caps.includes(c)),other:caps.filter(c=>!features.some(f=>c===f)).length,
    restricted:allowed.namePrefix!=null};
  if(!caps.includes('listBuckets'))return {status:'permissions',...result};
  const info=await get(api.apiUrl+'/b2api/v4/b2_list_buckets',{method:'POST',headers:{
   Authorization:a.authorizationToken,'Content-Type':'application/json'},body:JSON.stringify({accountId:a.accountId,bucketId:bucket.id})});
  const b=info?.buckets?.[0];
  if(!Array.isArray(info?.buckets)||info.buckets.length!==1||!b||b.bucketType!=='allPrivate'||b.bucketName!==name||
    b.bucketId!==bucket.id||b.accountId!==a.accountId)return {status:'scope'};
  return {status:'private',...result};
 }catch{return unverified;}
}
