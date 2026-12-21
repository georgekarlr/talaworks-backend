import {ApiError} from './gateway.ts';
const invalid=()=>{throw new ApiError(400,'INVALID_REQUEST');};
export function dataProcessingInput(kind:'control'|'staff',b:Record<string,unknown>){
 const keys=Object.keys(b).sort().join(',');
 if(typeof b.expectedRevision!=='number'||!Number.isInteger(b.expectedRevision)||b.expectedRevision<1||b.expectedRevision>=2147483647)return invalid();
 if(kind==='control'){
  if(keys!=='command,confirm,expectedRevision'||b.confirm!==true||(b.command!=='open'&&b.command!=='pause'))return invalid();
  return {p_revision:b.expectedRevision,p_command:b.command,p_confirm:true};
 }
 if(keys!=='command,expectedRevision,reason'||typeof b.command!=='string'||!['start_review','approve','reject','close'].includes(b.command)||typeof b.reason!=='string'||b.reason.length>1000||(b.command!=='start_review'&&!b.reason.trim()))return invalid();
 return {p_revision:b.expectedRevision,p_command:b.command,p_reason:b.reason.trim()};
}

export function acknowledgmentInput(b:Record<string,unknown>){
 const uuid=(v:unknown):v is string=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
 if(Object.keys(b).sort().join(',')!=='confirm,receiptId,releaseId'||b.confirm!==true||!uuid(b.receiptId)||!uuid(b.releaseId))return invalid();
 return {p_receipt:b.receiptId,p_release:b.releaseId,p_confirm:true};
}
