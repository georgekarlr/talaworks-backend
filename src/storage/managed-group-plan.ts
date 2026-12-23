import {destinationFingerprint} from './destination-manifest.ts';

const denied=():never=>{throw Error('MANAGED_GROUP_PLAN_DENIED');};
function fields(raw:unknown,keys:string):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return denied();
 return raw as Record<string,unknown>;
}
function id(raw:unknown){
 if(typeof raw!=='string'||!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(raw))return denied();
 return raw;
}

function bytes(value:unknown){
 if(typeof value!=='string'||! /^(0|[1-9][0-9]{0,29})$/.test(value))return denied();
 return BigInt(value);
}

// Read-only inventory from managed_storage_inventory_v1. Never use a
// snapshot as a grant. Live registration and admission remain database-owned.
export function planManagedGroups(accountId:string,bucketId:string,groups:unknown){
 return buildPlan(accountId,bucketId,groups,false);
}

// The fixed bucket and groups come from a single administrator query. Never
// return a partial key plan if any assigned destination has a different binding.
export function planCentralManagedGroups(snapshot:unknown){
 const {accountId,bucketId,groups}=fields(snapshot,'accountId,bucketId,groups');
 if(typeof accountId!=='string'||typeof bucketId!=='string'||accountId.length>128||bucketId.length>128)return denied();
 return buildPlan(accountId,bucketId,groups,true);
}

function buildPlan(accountId:string,bucketId:string,groups:unknown,central:boolean){
 const opaque=/^[A-Za-z0-9._-]{1,512}$/;
 if(![accountId,bucketId].every(x=>typeof x==='string'&&opaque.test(x))||!Array.isArray(groups))return denied();
 const seen=new Set<string>();
 const seenGroups=new Set<string>();
 const organizations=new Map<string,{allowance:bigint|null;allocated:bigint;visible:bigint}>();
 const scopes=groups.map(value=>{
  const row=fields(value,'allocatedBytes,allowanceBytes,destinationId,fingerprint,groupId,orgId,prefix,quotaBytes');
  const orgId=id(row.orgId),groupId=id(row.groupId),prefix='org-'+orgId+'/';
  if(row.prefix!==prefix)return denied();
  if(central){
   if(seenGroups.has(groupId))return denied();
   seenGroups.add(groupId);
  }
  const allowance=row.allowanceBytes===null?null:bytes(row.allowanceBytes);
  const allocated=bytes(row.allocatedBytes);
  const totals=organizations.get(orgId)??{allowance,allocated,visible:0n};
  if(totals.allowance!==allowance||totals.allocated!==allocated)return denied();
  organizations.set(orgId,totals);
  const policy=allowance===null||allowance===0n?'no-current-allowance':
   allocated>allowance?'over-allocated':null;
  if(row.destinationId===null){
   if(row.quotaBytes!==null||row.fingerprint!==null)return denied();
   return {orgId,groupId,prefix,status:policy??'awaiting-allocation'};
  }
  const destinationId=id(row.destinationId),quota=bytes(row.quotaBytes);
  // The total includes paused groups omitted from this inventory. The visible
  // sum can be lower, but cannot exceed that total even if each row fits.
  totals.visible+=quota;
  if(seen.has(destinationId)||quota===0n||totals.visible>allocated)return denied();
  seen.add(destinationId);
  const expected=destinationFingerprint('talaworks_managed',{accountId,bucketId,destinationId,prefix});
  if(central&&row.fingerprint!==expected)return denied();
  const status=policy??(row.fingerprint===expected?'binding-matches':'binding-mismatch');
  if(status!=='binding-matches')return {orgId,groupId,destinationId,prefix,status};
  return {orgId,groupId,destinationId,prefix,status,namePrefix:prefix+destinationId+'/'};
 });
 return {readOnly:true,scopes};
}
