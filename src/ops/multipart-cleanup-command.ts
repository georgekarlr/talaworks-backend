import type {DestinationMode} from '../storage/destination-manifest.ts';
import type {CleanupStepResult} from '../storage/multipart-cleanup-coordinator.ts';
type Env=Record<string,string|undefined>;
type Runner=(env:Env,sessionId:string,mode:DestinationMode,signal:AbortSignal)=>Promise<CleanupStepResult>;
type Output={exitCode:0|1|2|64;message:string};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const unknown=():Output=>({exitCode:1,message:'Multipart cleanup outcome unconfirmed; inspect authorized server status before another invocation.'});
function project(raw:unknown,sessionId:string):Output{
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return unknown();
 const r=raw as Record<string,unknown>;
 if(r.status==='released'){
  if(Object.keys(r).sort().join(',')!=='capacityReleased,receipt,status'||r.capacityReleased!==true||!r.receipt||typeof r.receipt!=='object'||Array.isArray(r.receipt))return unknown();
  const receipt=r.receipt as Record<string,unknown>;
  if(Object.keys(receipt).sort().join(',')!=='bytes,released,revision,sessionId'||receipt.sessionId!==sessionId||receipt.released!==true||
     typeof receipt.bytes!=='number'||!Number.isSafeInteger(receipt.bytes)||receipt.bytes<5000001||receipt.bytes>10485760||
     typeof receipt.revision!=='number'||!Number.isInteger(receipt.revision)||receipt.revision<1||receipt.revision>2147483647)return unknown();
  return {exitCode:0,message:'Multipart capacity release confirmed.'};
 }
 if(Object.keys(r).sort().join(',')!=='capacityReleased,status'||r.capacityReleased!==false)return unknown();
 switch(r.status){
  case 'recovered':return {exitCode:2,message:'Recovery evidence recorded; capacity release not confirmed. Review status before another invocation.'};
  case 'no_pending_operation':return {exitCode:2,message:'No pending operation identified; capacity release not confirmed. Review status before another invocation.'};
  case 'verified_absent':return {exitCode:2,message:'Absence evidence recorded; capacity release not confirmed. Review status before another invocation.'};
  default:return unknown();
 }
}
// No secret reads, provider access or DB connection before exact argument and
// confirmation validation. The injected runtime remains the authorization boundary.
export async function runMultipartCleanupCommand(args:readonly string[],env:Env,run:Runner,signal:AbortSignal=AbortSignal.timeout(60000)):Promise<Output>{
 if(args.length!==3||!(args[0]==='byos'||args[0]==='talaworks_managed')||!uuid.test(args[1])||args[2]!=='--confirm')return {exitCode:64,message:'Usage: multipart-cleanup-once <byos|talaworks_managed> <session-uuid> --confirm'};
 if(signal.aborted)return unknown();
 try{
  return project(await run(env,args[1],args[0],signal),args[1]);
 }catch{return unknown();}
}
