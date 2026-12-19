import {prepareNewStorageDestination} from './new-destination-preflight.ts';
import {parseScopedByosKeyConfig} from './destination-manifest.ts';

const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/;
const deny=():never=>{throw Error('MANAGED_DESTINATION_NOT_CONFIRMED');};
export type ManagedScope=Readonly<{orgId:string;groupId:string;destinationId:string}>;
export type ManagedSnapshot=ManagedScope & Readonly<{fingerprint:string;quota:string;allowance:string;revision:string;observedAt:string}>;
type Check=(scope:ManagedScope,before:ManagedSnapshot|null,record:boolean)=>Promise<unknown>;
function exact(value:unknown,fields:string):value is Record<string,unknown>{
 return !!value&&typeof value==='object'&&!Array.isArray(value)&&Object.keys(value).sort().join(',')===fields;
}
const positive=(v:unknown):v is string=>typeof v==='string'&&/^[1-9][0-9]{0,15}$/.test(v);

// The database connection closes before contacting the provider.
// A successful check never authorizes uploads or reads object bytes.
export async function checkManagedDestination(scope:ManagedScope,secret:unknown,record:boolean,
 check:Check,signal:AbortSignal,http:typeof fetch=fetch){
 try{
  if(signal.aborted||typeof record!=='boolean'||!exact(scope,'destinationId,groupId,orgId')||
   !Object.values(scope).every(id=>typeof id==='string'&&uuid.test(id)))return deny();
  const target=Object.freeze({...scope});
  const config=Object.freeze(parseScopedByosKeyConfig(secret));
  if(config.destinationId!==target.destinationId||config.prefix!=='org-'+target.orgId+'/')return deny();
  const v=await check(target,null,false);
  if(signal.aborted||!exact(v,'allowance,destinationId,fingerprint,groupId,observedAt,orgId,quota,revision')||
   v.orgId!==target.orgId||v.groupId!==target.groupId||v.destinationId!==target.destinationId||
   typeof v.fingerprint!=='string'||!/^[0-9a-f]{64}$/.test(v.fingerprint)||
   !positive(v.quota)||!positive(v.allowance)||BigInt(v.quota)>BigInt(v.allowance)||
   typeof v.revision!=='string'||!/^\d{1,10}$/.test(v.revision)||
   typeof v.observedAt!=='string'||!Number.isFinite(Date.parse(v.observedAt)))return deny();
  const before:ManagedSnapshot=Object.freeze({...target,quota:v.quota,allowance:v.allowance,
   fingerprint:v.fingerprint,revision:v.revision,observedAt:v.observedAt});
  const evidence=await prepareNewStorageDestination('talaworks_managed',config,
   {destinationId:target.destinationId,mode:'talaworks_managed',fingerprint:before.fingerprint},signal,http);
  if(signal.aborted||!evidence.namespaceEmpty||evidence.fingerprint!==before.fingerprint)return deny();
  const result=await check(target,before,record);
  if(!exact(result,'enabled,recorded')||result.enabled!==false||result.recorded!==record)return deny();
  return {status:record?'recorded':'checked',enabled:false} as const;
 }catch{return deny();}
}
