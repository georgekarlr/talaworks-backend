import {storageId} from './user-storage-repository-scope.ts';
const fail=():never=>{throw Error('WORKFLOW_ADMISSION_UNAVAILABLE');};
function exact(raw:unknown,keys:string){if(!raw||typeof raw!=='object'||Array.isArray(raw)||Object.keys(raw).sort().join(',')!==keys)return fail();return raw as Record<string,unknown>;}
const revision=(x:unknown):x is number=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=1&&x<=2147483646;
export function parseOwnerAdmissionCommand(raw:unknown,configure:boolean){
 const q=exact(raw,configure?'confirm,groupId,groupRevision,organizationId,version':'groupId,groupRevision,organizationId,version');
 if(!storageId(q.organizationId)||!storageId(q.groupId)||!revision(q.groupRevision)||!revision(q.version)||configure&&q.confirm!==true)return fail();
 return Object.freeze({organizationId:q.organizationId,groupId:q.groupId,groupRevision:q.groupRevision,version:q.version,...(configure?{confirm:true}:{})});
}
const blockers=['group-not-paused','revision-conflict','version-already-selected','legacy-intake-present','eligibility-not-configured','existing-workflow-history','advanced-admission-review','guidance-unavailable','attachment-admission-review','cross-group-admission-review','missing-entry-step','lifecycle-unavailable','version-unavailable','extended-admission-review','attachment-binding-missing','attachment-destination-unavailable','cross-group-owner-acceptance-missing','cross-group-admission-missing','cross-group-destination-unavailable'];
export function parseOwnerAdmissionReceipt(raw:unknown,q:ReturnType<typeof parseOwnerAdmissionCommand>,configure:boolean){
 const v=exact(raw,'blockers,configured,groupId,groupRevision,organizationId,ready,version');
 if(v.organizationId!==q.organizationId||v.groupId!==q.groupId||v.version!==q.version||!revision(v.groupRevision)||typeof v.configured!=='boolean'||typeof v.ready!=='boolean'||
 !Array.isArray(v.blockers)||v.blockers.some(x=>typeof x!=='string'||!blockers.includes(x))||new Set(v.blockers).size!==v.blockers.length||v.ready!==(v.blockers.length===0)||
 configure&&(!v.configured||!v.ready||!(v.groupRevision===q.groupRevision||v.groupRevision===q.groupRevision+1)))return fail();
 return Object.freeze({...v,blockers:Object.freeze([...v.blockers])});
}
