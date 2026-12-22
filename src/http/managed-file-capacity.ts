// Owner-only storage summary. Group rows may be a permission-filtered subset.
// Check assignments and charges separately so over-capacity warnings survive.
const record=(v:unknown):v is Record<string,unknown>=>v!==null&&typeof v==='object'&&!Array.isArray(v);
const count=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
const bytes=(v:unknown):v is string=>typeof v==='string'&&/^(0|[1-9][0-9]{0,29})$/.test(v);
const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v);
const fields=new Set(['organizationId','filePolicy','limitBytes','allocatedBytes','chargedBytes',
 'activeGroups','pausedGroups','assignedGroups','checkedGroups','verifiedGroups','groups']);

export function validManagedFiles(value:unknown,organization:Record<string,unknown>){
 if(!record(value)||Object.keys(value).some(k=>!fields.has(k))||
    !uuid(value.organizationId)||value.organizationId!==organization.organizationId||
    typeof value.filePolicy!=='boolean'||!bytes(value.allocatedBytes)||!bytes(value.chargedBytes))return false;
 const subscription=organization.subscription;
 if(record(subscription)&&subscription.access==='active'){
  if(!count(value.limitBytes)||value.limitBytes===0||value.limitBytes!==subscription.fileBytes)return false;
 }else if(value.limitBytes!==null)return false;
 const {activeGroups,pausedGroups,assignedGroups,verifiedGroups,checkedGroups=verifiedGroups,groups}=value;
 if(!count(activeGroups)||!count(pausedGroups)||!count(assignedGroups)||!count(checkedGroups)||!count(verifiedGroups)||
    assignedGroups>activeGroups||checkedGroups>assignedGroups||verifiedGroups>checkedGroups)return false;
 if(groups===undefined)return true;
 if(value.limitBytes===null||!Array.isArray(groups)||groups.length>200)return false;
 const remaining=new Map([
  ['unassigned',activeGroups-assignedGroups],['assigned',assignedGroups-checkedGroups],
  ['checked',checkedGroups-verifiedGroups],['activated',verifiedGroups]
 ]);
 let paused=0,allocated=0n,charged=0n;
 const seen=new Set<string>();
 for(const row of groups){
  if(!record(row)||Object.keys(row).sort().join(',')!=='allocatedBytes,chargedBytes,groupId,name,stage,status'||
     !uuid(row.groupId)||seen.has(row.groupId.toLowerCase())||
     typeof row.name!=='string'||row.name.length<1||row.name.length>240||
     typeof row.stage!=='string'||!remaining.has(row.stage)||!bytes(row.allocatedBytes)||!bytes(row.chargedBytes))return false;
  seen.add(row.groupId.toLowerCase());
  if(row.stage==='unassigned'?row.allocatedBytes!=='0'||row.chargedBytes!=='0':row.allocatedBytes==='0')return false;
  if(row.status==='paused'){
   if(++paused>pausedGroups)return false;
  }else if(row.status==='active'){
   const left=remaining.get(row.stage)!;
   if(left===0)return false;
   remaining.set(row.stage,left-1);
  }else return false;
  allocated+=BigInt(row.allocatedBytes);
  charged+=BigInt(row.chargedBytes);
 }
 return allocated<=BigInt(value.allocatedBytes)&&charged<=BigInt(value.chargedBytes);
}
