// Source-only certification and settlement verifier pair, scoped to one
// exclusive owned invocation. No public recovery route, proof fabrication,
// automatic retry, takeover, or release of unknown calls.
import type {AdmissionPersistence,SettlementVerifier} from './distributed-admission-authority.ts';
import type {AdmissionLease,AdmissionState} from './distributed-storage-admission.ts';
import {transitionAdmission} from './distributed-storage-admission.ts';
import {admissionCheckpoint} from './admission-checkpoint.ts';
import {checkedPreparedHead,samePreparedHead} from './prepared-admission-journal.ts';
import {readExecutionLedgerSnapshot,type ExecutionLedger,type ExecutionScope,type RecoveryVerifier} from './execution-recovery-ledger.ts';
import {hostedScopeDigest,readHostedDispatchGateSnapshot} from './hosted-dispatch-gate.ts';
import type {HostedOwnedPorts} from './hosted-anchored-persistence.ts';
import type {WitnessIdentity} from './monotonic-recovery-witness.ts';
import {recoveryDigest,type RecoveryChallenge,type RecoveryEvidencePair,type RecoveryEvidenceSource,type createHostedRecoveryEvidenceVerifier} from './hosted-recovery-evidence.ts';
import {createHostedRecoveryRetention} from './hosted-recovery-retention.ts';
type VerifyPair=Awaited<ReturnType<typeof createHostedRecoveryEvidenceVerifier>>;
const fail=():never=>{throw Error('HOSTED_RECOVERY_VERIFIER_UNAVAILABLE');};
const exact=(x:unknown,k:string)=>!!x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const eq=(a:unknown,b:unknown)=>JSON.stringify(a)===JSON.stringify(b);
const leaseKeys=['leaseId','fence','principalId','sessionId','kind','expiresAt'] as const;
async function read(port:AdmissionPersistence){
 let value:string|undefined,called=false,closed=false;
 try{
  await port.transaction(tx=>{
   if(called||closed)return fail();called=true;
   const raw=tx.read();
   if(typeof raw!=='string'||raw.length===0||new TextEncoder().encode(raw).byteLength>32768)return fail();
   value=raw;tx.write(raw);
  });
  if(!called||value===undefined)return fail();return value;
 }finally{closed=true;}
}
export function createHostedRecoveryVerifiers(id:WitnessIdentity,owned:HostedOwnedPorts,source:RecoveryEvidenceSource,verifyPair:VerifyPair,clock=Date.now){
 if(typeof source!=='function'||typeof verifyPair!=='function'||typeof clock!=='function')return fail();
 const identity=Object.freeze({...id}),ports=owned.stores;
 const retention=createHostedRecoveryRetention(identity,ports.evidence,clock);
 let busy=false,failed=false,settlementSpent=false;
 let certificate:Readonly<{challenge:RecoveryChallenge;frozen:ExecutionLedger;pair:RecoveryEvidencePair;proofDigest:string}>|undefined;
 async function epoch(){
  const e=await owned.witness();
  if(!exact(e,'authorityId,epoch')||e.authorityId!==identity.authorityId||e.epoch!==identity.epoch)return fail();
 }
 async function observe(scope:ExecutionScope,phase:'active'|'quarantined'){
  await epoch();
  const a=await read(ports.admission),j=await read(ports.journal),e=await read(ports.execution),g=await read(ports.dispatch),r=await read(ports.scopes);
  const head=admissionCheckpoint(a,identity.authorityId),journal=JSON.parse(j),registry=JSON.parse(r);
  if(journal.version!==2||journal.pending!==null||!samePreparedHead(checkedPreparedHead(journal.head,identity.authorityId),head)||
   registry.authorityId!==identity.authorityId||registry.epoch!==identity.epoch||registry.active!==hostedScopeDigest(scope))return fail();
  const n=clock();
  if(!Number.isSafeInteger(n)||n<0)return fail();
  const state=transitionAdmission((JSON.parse(a) as {state:AdmissionState}).state,{type:'inspect'},n).state;
  const lease=state.leases.find(l=>l.leaseId===scope.leaseId);
  if(!lease||lease.phase!==phase||!leaseKeys.every(k=>lease[k]===scope[k])||phase==='active'&&n>=scope.expiresAt)return fail();
  const ledger=readExecutionLedgerSnapshot(e,identity.authorityId,identity.epoch),gate=readHostedDispatchGateSnapshot(g,scope),last=ledger.calls.at(-1);
  if(!ledger.scope||hostedScopeDigest(ledger.scope)!==hostedScopeDigest(scope)||!ledger.barrier||!last||
   ledger.calls.some(c=>c.state!=='acknowledged')||gate.barrierId!==ledger.barrier.id||
   !gate.last||gate.last.sequence!==last.sequence||gate.last.intentDigest!==last.intentDigest||
   gate.last.revision>=ledger.revision)return fail();
  await epoch();
  return Object.freeze({lease,ledger,ledgerRaw:e,gateRaw:g,admission:a,journal:j,registry:r});
 }
 async function guarded<T>(work:()=>Promise<T>){
  if(busy||failed)return fail();busy=true;
  try{return await work();}catch{failed=true;return fail();}finally{busy=false;}
 }
 const certify:RecoveryVerifier=async(snapshot,frozenDigest)=>guarded(async()=>{
  if(certificate||!snapshot.scope||!snapshot.barrier||snapshot.barrier.proofDigest!==null)return fail();
  const s=Object.freeze({...snapshot.scope}),phase=clock()>=s.expiresAt?'quarantined':'active';
  const before=await observe(s,phase);
  if(!eq(before.ledger,snapshot)||recoveryDigest(before.ledgerRaw)!==frozenDigest)return fail();
  const challenge:RecoveryChallenge=Object.freeze({scope:s,barrierId:snapshot.barrier.id,frozenDigest,
   gateDigest:recoveryDigest(before.gateRaw),callsDigest:recoveryDigest(JSON.stringify(snapshot.calls))});
  const supplied=await source(challenge);
  if(!exact(supplied,'outcome,terminal'))return fail();
  const pair=Object.freeze({terminal:supplied.terminal,outcome:supplied.outcome});
  const proof=await verifyPair(challenge,pair);
  const after=await observe(s,phase);
  if(!eq(before,after)||clock()>=proof.expiresAt)return fail();
  await retention.record(challenge,pair,proof);
  if(clock()>=proof.expiresAt)return fail();
  certificate=Object.freeze({challenge,frozen:before.ledger,pair,proofDigest:proof.proofDigest});
  return Object.freeze({authorityId:identity.authorityId,epoch:identity.epoch,barrierId:challenge.barrierId,snapshotDigest:frozenDigest,proofDigest:proof.proofDigest});
 });
 const settlement:SettlementVerifier=async(command,lease)=>{
  try{
   return await guarded(async()=>{
    const c=certificate;
    if(!c||settlementSpent||!exact(command,'fence,kind,leaseId,principalId,sessionId,type')||
     !exact(lease,'expiresAt,fence,kind,leaseId,phase,principalId,sessionId'))return fail();
    const phase=command.type==='settled'?'active':command.type==='reconciled'?'quarantined':null;
    const s=c.challenge.scope;
    if(!phase||lease.phase!==phase||!leaseKeys.every(k=>lease[k]===s[k])||
     !(['leaseId','fence','principalId','sessionId','kind'] as const).every(k=>command[k]===s[k]))return fail();
    settlementSpent=true;
    const retained=await retention.find(s);
    if(retained.phase!=='certification-recorded'||retained.proofDigest!==c.proofDigest||!eq(retained.challenge,c.challenge)||!eq(retained.pair,c.pair))return fail();
    const before=await observe(s,phase),sealed=before.ledger,frozen=c.frozen;
    if(!eq(before.lease,lease)||sealed.revision!==frozen.revision+1||sealed.clock<frozen.clock||
     sealed.barrier?.proofDigest!==c.proofDigest||sealed.barrier.id!==c.challenge.barrierId||
     recoveryDigest(before.gateRaw)!==c.challenge.gateDigest||
     recoveryDigest(JSON.stringify(sealed.calls))!==c.challenge.callsDigest||
     !eq({...sealed,revision:frozen.revision,clock:frozen.clock,barrier:frozen.barrier},frozen))return fail();
    // Retrieve the same independently issued receipts again. No reissuing
    // or substituting another proof after certification. Source must deny
    // revoked/invalidated evidence and maintain the external barrier through
    // durable settlement. This is not a local proof of remote cessation.
    const current=await source(c.challenge);
    if(!exact(current,'outcome,terminal')||current.terminal!==c.pair.terminal||current.outcome!==c.pair.outcome)return fail();
    const proof=await verifyPair(c.challenge,current);
    const after=await observe(s,phase);
    if(!eq(before,after)||proof.proofDigest!==c.proofDigest||clock()>=proof.expiresAt)return fail();
    await retention.authorizeSettlement(s,c.proofDigest,recoveryDigest(after.ledgerRaw),command.type);
    if(clock()>=proof.expiresAt)return fail();
    return true;
   });
  }catch{return false;}
 };
 return Object.freeze({certify,settlement});
}
