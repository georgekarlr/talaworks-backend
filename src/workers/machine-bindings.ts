// Server-only Worker binding reader. No request/header input, filesystem,
// process.env, admin key or token fallback. No network I/O at construction.
import {createHostedMachineTokenProvider,type HostedMachineConfig} from '../storage/hosted-machine-token-provider.ts';
import type {MachinePurpose} from '../storage/attachment-http-identity.ts';

type Bindings=Readonly<Record<string,unknown>>;
const fail=():never=>{throw Error('WORKER_MACHINE_IDENTITY_UNAVAILABLE');};
const names={
 transfer:{
  reviewed:'TALAWORKS_WORKER_TRANSFER_MACHINE_REVIEWED',
  issuance:'TALAWORKS_WORKER_TRANSFER_MACHINE_ISSUANCE_REVIEWED',
  subject:'TALAWORKS_TRANSFER_MACHINE_SUBJECT',
  email:'TALAWORKS_TRANSFER_MACHINE_EMAIL',
  password:'TALAWORKS_TRANSFER_MACHINE_PASSWORD'
 },
 cleanup:{
  reviewed:'TALAWORKS_WORKER_CLEANUP_MACHINE_REVIEWED',
  issuance:'TALAWORKS_WORKER_CLEANUP_MACHINE_ISSUANCE_REVIEWED',
  subject:'TALAWORKS_CLEANUP_MACHINE_SUBJECT',
  email:'TALAWORKS_CLEANUP_MACHINE_EMAIL',
  password:'TALAWORKS_CLEANUP_MACHINE_PASSWORD'
 }
} as const;
function flag(value:unknown){
 if(value===undefined||value==='false')return false;
 if(value==='true')return true;
 return fail();
}
function string(value:unknown,max:number):string{
 if(typeof value!=='string'||!value.length||value.length>max)return fail();
 return value;
}

/** Purpose is chosen by the server entrypoint, never by a client.
 * This is configuration admission only, not hosted readiness or authorization.
 */
export function readWorkerMachineConfig(env:Bindings,purpose:MachinePurpose):Readonly<HostedMachineConfig>|null{
 if(purpose!=='transfer'&&purpose!=='cleanup')return fail();
 const selected=names[purpose],opposite=names[purpose==='transfer'?'cleanup':'transfer'];
 if(flag(env[opposite.reviewed])||flag(env[opposite.issuance])||
    [opposite.subject,opposite.email,opposite.password].some(k=>env[k]!==undefined))return fail();
 const reviewed=flag(env[selected.reviewed]),issuanceReviewed=flag(env[selected.issuance]);
 if(!reviewed&&!issuanceReviewed)return null;
 if(!reviewed||!issuanceReviewed)return fail();
 if(flag(env.TALAWORKS_WORKER_ACCEPTANCE_REVIEWED)||flag(env.TALAWORKS_WORKER_PROBE_REVIEWED))return fail();
 try{
  const url=string(env.SUPABASE_URL,256);
  const origin=new URL(url);
  if(origin.origin!==url)return fail();
  const config:HostedMachineConfig={
   reviewed,issuanceReviewed,purpose,url,
   publishableKey:string(env.SUPABASE_PUBLISHABLE_KEY,512),
   subject:string(env[selected.subject],36),
   email:string(env[selected.email],254),
   password:string(env[selected.password],72)
  };
  // The existing transport and credential parser remain authoritative.
  // Constructing the provider does not issue a token or retain network I/O.
  createHostedMachineTokenProvider(config);
  return Object.freeze(config);
 }catch{return fail();}
}
