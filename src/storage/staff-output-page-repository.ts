import {transferTransaction} from './transfer-transaction.ts';
import type {TransferPool,VerifiedActor} from './transfer-repository.ts';
import type {RuntimeDestination} from './destination-manifest.ts';
import {staffPageProjection,staffCommandInput,staffCommandReceipt,type StaffPageRequest} from '../http/staff-output-page.ts';
import type {OutputCommand} from './output-management-repository.ts';
export function createStaffOutputPageRepository(pool:TransferPool,verify:()=>Promise<VerifiedActor>,manifest:readonly RuntimeDestination[]){
 if(!manifest.length)throw Error('OUTPUT_RUNTIME_UNAVAILABLE');
 const pinned=manifest.map(x=>({...x}));
 return {
  page:(r:StaffPageRequest)=>transferTransaction(pool,verify,true,async c=>{
   const p=await c.query('SELECT tw_identity.service_staff_output_page($1::uuid,$2::integer,$3::integer,$4::boolean,$5::uuid,$6::integer) AS value',[r.submissionId,r.caseRevision,r.revision,r.discover,r.after,r.limit]);
   if(p.rows.length!==1)throw Error('OUTPUT_MANAGEMENT_UNAVAILABLE');
   return staffPageProjection(p.rows[0].value,r);
  },pinned),
  command:(submissionId:string,caseRevision:number,command:OutputCommand)=>transferTransaction(pool,verify,true,async c=>{
   const input=staffCommandInput({caseRevision,command});
   const p=await c.query('SELECT tw_identity.service_staff_output_command($1::uuid,$2::integer,$3::jsonb) AS value',[submissionId,input.caseRevision,JSON.stringify(input.command)]);
   if(p.rows.length!==1)throw Error('OUTPUT_MANAGEMENT_UNAVAILABLE');
   return staffCommandReceipt(p.rows[0].value,submissionId,input);
  },pinned)
 };
}
