import {createCanonicalDestinationProvisioningPlan} from './canonical-destination-provisioning.ts';

const denied=():never=>{throw Error('MANAGED_GROUP_PLAN_DENIED');};
function fields(raw:unknown,keys:string):Record<string,unknown>{
 if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return denied();
 return raw as Record<string,unknown>;
}
function id(raw:unknown){
 if(typeof raw!=='string'||!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(raw))return denied();
 return raw;
}

// No organization names, credentials or caller-supplied paths. Use the same
// binding and disabled-registration operation as the runtime's manifest.
export function planManagedGroups(input:unknown){
 const top=fields(input,'accountId,bucketId,globalBudget,groups,projectRef');
 const {accountId,bucketId,projectRef,globalBudget,groups}=top;
 if(!Array.isArray(groups)||groups.length===0||groups.length>32)return denied();
 const seen=new Set<string>();
 const destinations=groups.map(value=>{
  const row=fields(value,'budget,destinationId,groupId,orgId,quotaBytes');
  const orgId=id(row.orgId),groupId=id(row.groupId),destinationId=id(row.destinationId);
  if(seen.has(groupId))return denied();
  seen.add(groupId);
  return {orgId,groupId,destinationId,accountId,bucketId,prefix:'org-'+orgId+'/',
   mode:'talaworks_managed',label:'TalaWorks Storage',quotaBytes:row.quotaBytes,budget:row.budget};
 });
 const plan=createCanonicalDestinationProvisioningPlan({projectRef,globalBudget,destinations});
 const scopes=destinations.map(({orgId,groupId,destinationId,prefix})=>({
  orgId,groupId,destinationId,prefix,namePrefix:prefix+destinationId+'/'
 }));
 return {...plan,scopes};
}
