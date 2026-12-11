import type {RuntimeDestination} from './destination-manifest.ts';
import {transferTransaction} from './transfer-transaction.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
export type FileLifecycleCall=
 |{kind:'control';orgId:string;groupId:string}
 |{kind:'open';orgId:string;groupId:string;revision:number}
 |{kind:'form';orgId:string;groupId:string}
 |{kind:'create';orgId:string;groupId:string;version:number;key:string}
 |{kind:'command';submissionId:string;revision:number;command:'save'|'submit';values:Record<string,unknown>|null};
export function createFileLifecycle(pool:TransferPool,destinationIds:readonly string[],manifest?:readonly RuntimeDestination[]){
 const destinations=[...destinationIds];
 return async(verify:()=>Promise<VerifiedActor>,call:FileLifecycleCall)=>transferTransaction(pool,verify,true,async c=>{
  let sql:string,params:unknown[];
  switch(call.kind){
   case 'control':sql='SELECT tw_identity.service_file_control($1::uuid,$2::uuid,$3::uuid[]) AS value';params=[call.orgId,call.groupId,destinations];break;
   case 'open':sql='SELECT tw_identity.service_open_file_intake($1::uuid,$2::uuid,$3::integer,true,$4::uuid[]) AS value';params=[call.orgId,call.groupId,call.revision,destinations];break;
   case 'form':sql='SELECT tw_identity.service_file_form($1::uuid,$2::uuid,$3::uuid[]) AS value';params=[call.orgId,call.groupId,destinations];break;
   case 'create':sql='SELECT tw_identity.service_file_create($1::uuid,$2::uuid,$3::integer,$4::uuid,$5::uuid[]) AS value';params=[call.orgId,call.groupId,call.version,call.key,destinations];break;
   case 'command':sql='SELECT tw_identity.service_file_command($1::uuid,$2::integer,$3::text,$4::jsonb,$5::uuid[]) AS value';params=[call.submissionId,call.revision,call.command,call.values===null?null:JSON.stringify(call.values),destinations];break;
  }
  const r=await c.query(sql,params);
  if(r.rows.length!==1)throw Error('FILE_LIFECYCLE_UNAVAILABLE');
  return fileLifecycleProjection(r.rows[0]?.value,call);
 },manifest);
}

export function fileLifecycleProjection(value:unknown,call:FileLifecycleCall){
  const v=value as Record<string,unknown>|undefined;
  if(!v||typeof v!=='object'||Array.isArray(v)||('submissionId' in call?v.submissionId!==call.submissionId:v.organizationId!==call.orgId||v.groupId!==call.groupId)||((call.kind==='control'||call.kind==='open')&&v.intakeMode!=='files')||(call.kind==='open'&&v.status!=='active')||(call.kind==='create'&&(v.intakeMode!=='files'||v.ruleVersion!==call.version))||(call.kind==='command'&&v.intakeMode!=='files'))throw Error('FILE_LIFECYCLE_UNAVAILABLE');
  return v;
}
