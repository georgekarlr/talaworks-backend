// Unregistered synthetic-only settlement verifier. The caller must own
// the private ledger, verified scope and independent synthetic approval.
// No production provider cessation, operator auth, rollback protection or
// cross-service epoch pinning is established by this composition.
import type {SettlementVerifier} from './distributed-admission-authority.ts';
import type {createExecutionLedger,ExecutionScope,SealedExecutionEvidence} from './execution-recovery-ledger.ts';
import type {AdmissionLease} from './distributed-storage-admission.ts';
type Witness=()=>Promise<Readonly<{authorityId:string;epoch:number}>>;
type Approval=(e:SealedExecutionEvidence,l:AdmissionLease)=>Promise<boolean>;
type Ledger=Pick<ReturnType<typeof createExecutionLedger>,'readSealed'>;
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const hash=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(x);
const fail=():never=>{throw Error('SYNTHETIC_RECOVERY_UNAVAILABLE');};
function positive(x:unknown):x is number{return typeof x==='number'&&Number.isSafeInteger(x)&&x>0;}
const scopeKeys='authorityId,epoch,expiresAt,fence,intentDigest,kind,leaseId,manifestDigest,method,path,principalId,sessionId';
export function createSyntheticRecoveryVerifier(scope:ExecutionScope,barrierId:string,ledger:Ledger,witness:Witness,approve:Approval):SettlementVerifier{
 if(!exact(scope,scopeKeys)||!uuid(scope.authorityId)||!positive(scope.epoch)||!uuid(barrierId)||typeof ledger?.readSealed!=='function'||typeof witness!=='function'||typeof approve!=='function')return fail();
 const pinned=Object.freeze({...scope});
 const lease=Object.freeze({leaseId:pinned.leaseId,fence:pinned.fence,principalId:pinned.principalId,sessionId:pinned.sessionId,kind:pinned.kind,expiresAt:pinned.expiresAt,phase:'quarantined' as const});
 async function epoch(){
  const e=await witness();
  return exact(e,'authorityId,epoch')&&e.authorityId===pinned.authorityId&&e.epoch===pinned.epoch;
 }
 function sameScope(s:ExecutionScope){
  return exact(s,scopeKeys)&&Object.keys(pinned).every(k=>s[k as keyof ExecutionScope]===pinned[k as keyof ExecutionScope]);
 }
 function checked(e:SealedExecutionEvidence){
  if(!exact(e,'barrierId,proofDigest,revision,scope,snapshotDigest')||e.barrierId!==barrierId||!positive(e.revision)||!hash(e.snapshotDigest)||!hash(e.proofDigest)||!sameScope(e.scope))return fail();
  return Object.freeze({...e,scope:Object.freeze({...e.scope})});
 }
 return async(command,actual)=>{
  try{
   if(!exact(command,'fence,kind,leaseId,principalId,sessionId,type')||command.type!=='reconciled'||!exact(actual,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId'))return false;
   if(Object.keys(lease).some(k=>actual[k as keyof AdmissionLease]!==lease[k as keyof AdmissionLease]))return false;
   if(!(['leaseId','fence','principalId','sessionId','kind'] as const).every(k=>command[k]===lease[k]))return false;
   if(!await epoch())return false;
   const before=checked(await ledger.readSealed());
   if(await approve(before,lease)!==true)return false;
   const after=checked(await ledger.readSealed());
   // The frozen all-acknowledged record has no valid transition, so no
   // local observation can change it while the prepared release commits.
   // The trusted epoch and external evidence must still remain valid;
   // these observations alone cannot fence independent hosted restores.
   return before.revision===after.revision&&before.snapshotDigest===after.snapshotDigest&&before.proofDigest===after.proofDigest&&await epoch();
  }catch{return false;}
 };
}
