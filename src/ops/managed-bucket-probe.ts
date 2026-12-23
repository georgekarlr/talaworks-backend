// Operator-only metadata check. Independent of group enrollment and all file credentials.
import {protectedFile} from '../storage/attachment-runtime-config.ts';
import {boundedJson} from '../storage/b2-private-store.ts';

type Env=Record<string,string|undefined>;
type BucketConfig={accountId:string;bucketId:string;bucketName:string;keyId:string;applicationKey:string};
const unconfirmed={exitCode:1,message:'Managed bucket policy unconfirmed.'} as const;
const id=(v:unknown):v is string=>typeof v==='string'&&/^[A-Za-z0-9._-]{1,512}$/.test(v);

function readConfig(env:Env,read:typeof protectedFile):BucketConfig|null{
 const path=env.TALAWORKS_MANAGED_BUCKET_PROBE_FILE;
 if(!path||env.TALAWORKS_MANAGED_BUCKET_PROBE_REVIEWED!=='true'||
    (env.NODE_TLS_REJECT_UNAUTHORIZED!==undefined&&env.NODE_TLS_REJECT_UNAUTHORIZED!=='1')||
    Object.entries(env).some(([k,v])=>k.startsWith('TALAWORKS_')&&(
     (k.endsWith('_ENABLED')&&v!==undefined&&v!=='false')||
     (k.endsWith('_FILE')&&k!=='TALAWORKS_MANAGED_BUCKET_PROBE_FILE'&&v===path))))return null;
 const raw:unknown=JSON.parse(read(path,16384));
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||
    Object.keys(raw).sort().join(',')!=='accountId,applicationKey,bucketId,bucketName,keyId')return null;
 const {accountId,bucketId,bucketName,keyId,applicationKey}=raw as Record<string,unknown>;
 if(!id(accountId)||!id(bucketId)||!id(keyId)||typeof bucketName!=='string'||!/^[a-zA-Z0-9-]{6,50}$/.test(bucketName)||
    typeof applicationKey!=='string'||!/^[!-~]{20,4096}$/.test(applicationKey))return null;
 return {accountId,bucketId,bucketName,keyId,applicationKey};
}

function policyScope(allowed:unknown,config:BucketConfig){
 if(!allowed||typeof allowed!=='object')return false;
 const {capabilities,buckets,namePrefix}=allowed as Record<string,unknown>;
 return Array.isArray(buckets)&&buckets.length===1&&buckets[0]?.id===config.bucketId&&
  (buckets[0].name===null||buckets[0].name===config.bucketName)&&namePrefix===null&&
  Array.isArray(capabilities)&&capabilities.length===2&&
  capabilities.includes('listBuckets')&&capabilities.includes('readBucketEncryption');
}

export async function runManagedBucketProbe(args:readonly string[],env:Env,http:typeof fetch=fetch,
 read=protectedFile,signal=AbortSignal.timeout(30000)){
 if(args.length!==1||args[0]!=='--check')return {exitCode:64,message:'Usage: verify-managed-bucket --check'};
 try{
  signal.throwIfAborted();
  const config=readConfig(env,read);
  if(!config)return unconfirmed;
  async function request(url:string,init:RequestInit){
   signal.throwIfAborted();
   const response=await http(url,{...init,signal,cache:'no-store',redirect:'manual'});
   if(response.status!==200||response.redirected){
    await response.body?.cancel().catch(()=>{});
    throw Error();
   }
   const result=await boundedJson(response);
   signal.throwIfAborted();
   return result;
  }
  const basic=Buffer.from(config.keyId+':'+config.applicationKey).toString('base64');
  const auth=await request('https://api.backblazeb2.com/b2api/v4/b2_authorize_account',
   {method:'GET',headers:{Authorization:'Basic '+basic}});
  const api=auth?.apiInfo?.storageApi,token=auth?.authorizationToken;
  if(auth?.accountId!==config.accountId||!policyScope(api?.allowed,config)||
     typeof token!=='string'||!/^[!-~]{1,4096}$/.test(token)||
     typeof api.apiUrl!=='string'||!/^https:\/\/api[0-9]+\.backblazeb2\.com$/.test(api.apiUrl))return unconfirmed;
  const {accountId,bucketId,bucketName}=config;
  const result=await request(api.apiUrl+'/b2api/v4/b2_list_buckets',{method:'POST',
   headers:{Authorization:token,'Content-Type':'application/json'},body:JSON.stringify({accountId,bucketId})});
  if(!Array.isArray(result?.buckets)||result.buckets.length!==1)return unconfirmed;
  const bucket=result.buckets[0],encryption=bucket?.defaultServerSideEncryption;
  if(bucket?.accountId!==accountId||bucket.bucketId!==bucketId||bucket.bucketName!==bucketName||
     bucket.bucketType!=='allPrivate'||encryption?.isClientAuthorizedToRead!==true||
     encryption.value?.mode!=='SSE-B2'||encryption.value?.algorithm!=='AES256')return unconfirmed;
  return {exitCode:0,message:'Private bucket and default encryption for new uploads verified. File operations remain untested.'};
 }catch{return unconfirmed;}
}
