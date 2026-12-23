// Private. Both ports must bind the same verified operator session. The
// signed inspector freezes the job before its first storage inventory.
import {storageId} from './user-storage-repository-scope.ts';

type Port=(jobId:string,signal:AbortSignal)=>Promise<unknown>;
type Ports=Readonly<{load:Port;inspect:Port}>;
const fail=():never=>{throw Error('OUTPUT_INSPECTION_UNCONFIRMED');};

export function createOutputInspection({load,inspect}:Ports){
 return async(jobId:string,signal:AbortSignal)=>{
  if(!storageId(jobId)||signal.aborted)return fail();
  const status=async()=>{
   if(signal.aborted)return fail();
   let raw:unknown;
   try{raw=await load(jobId,signal);}catch{return fail();}
   if(signal.aborted||!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
   const row={...raw} as Record<string,unknown>;
   if(Object.keys(row).sort().join(',')!=='jobId,status'||row.jobId!==jobId)return fail();
   switch(row.status){
    case 'requested':case 'approved':case 'expired-held':case 'opened-held':case 'observed-held':
     return row.status;
    default:return fail();
   }
  };
  const before=await status();
  if(before!=='approved')return Object.freeze({status:before});
  if(signal.aborted)return fail();
  try{await inspect(jobId,signal);}catch{/* A lost reply may follow a durable open or observation. */}
  // Acknowledgment and transport errors both require a fresh database read.
  // Never retry a storage request here or report an unconfirmed observation.
  const after=await status();
  if(after==='approved'||after==='requested')return fail();
  return Object.freeze({status:after});
 };
}
