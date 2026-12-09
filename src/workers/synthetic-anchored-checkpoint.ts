// Unregistered synthetic-only five-store composition. No ordinary
// authority/ledger API is exported. Distinct ports are necessary but do
// not establish independent administration or exclusive durable ownership.
// Caller must keep all five stores exclusively owned for this invocation.
import type {AdmissionPersistence} from './distributed-admission-authority.ts';
import type {AdmissionPolicy} from './distributed-storage-admission.ts';
import {createRecoveryWitness} from './monotonic-recovery-witness.ts';
import {createRecoveryAnchor,createAnchoredRecoveryWitness} from './recovery-witness-anchor.ts';
import {createSyntheticCheckpointApplication} from './synthetic-checkpoint-application.ts';
type Config=Readonly<{authorityId:string;epoch:number;policy:AdmissionPolicy}>;
type Stores=Readonly<Record<'admission'|'journal'|'execution'|'witness'|'anchor',AdmissionPersistence>>;
const fail=():never=>{throw Error('SYNTHETIC_ANCHORED_CHECKPOINT_UNAVAILABLE');};
export function createSyntheticAnchoredCheckpoint(config:Config,stores:Stores){
 if(!stores||Object.keys(stores).sort().join(',')!=='admission,anchor,execution,journal,witness'||Object.values(stores).some(s=>typeof s?.transaction!=='function')||new Set(Object.values(stores)).size!==5)return fail();
 const ports=Object.freeze({...stores}),identity=Object.freeze({authorityId:config.authorityId,epoch:config.epoch});
 const witness=createRecoveryWitness(identity,ports.witness),anchor=createRecoveryAnchor(identity,ports.anchor);
 const anchored=createAnchoredRecoveryWitness(identity,witness,anchor);
 const app=createSyntheticCheckpointApplication(config,{admission:ports.admission,journal:ports.journal,execution:ports.execution},anchored);
 return Object.freeze({
  // Matching diagnostic records only, never a grant. Pending may exist.
  inspect:()=>anchored.inspect(),
  applyQuarantine:app.applyQuarantine
 });
}
