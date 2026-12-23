// Offline plan only; no persistence writes or initialization on missing data.
import {initialAdmissionRecord} from './distributed-admission-authority.ts';
import {admissionCheckpoint} from './admission-checkpoint.ts';
import {initialPreparedJournal} from './prepared-admission-journal.ts';
import {initialExecutionLedger} from './execution-recovery-ledger.ts';
import {initialPrivateCleanupJobs,type CleanupApproval} from './private-cleanup-jobs.ts';
import {initialHostedScopeRegistry,HOSTED_IDLE_GATE} from './hosted-scope-lifecycle.ts';
import {hostedCheckpointVector} from './hosted-anchored-persistence.ts';
import {initialHostedRecoveryEvidence} from './hosted-recovery-retention.ts';
import {initialHostedOwner} from './hosted-exclusive-owner.ts';
import {initialRecoveryWitness,type WitnessHead,type WitnessIdentity} from './monotonic-recovery-witness.ts';
import {initialRecoveryAnchor} from './recovery-witness-anchor.ts';
import type {AdmissionPolicy} from './distributed-storage-admission.ts';
export function planHostedStateGenesis(id:WitnessIdentity,policy:AdmissionPolicy,now:number,approved:readonly CleanupApproval[]=[]){
 const admission=initialAdmissionRecord({authorityId:id.authorityId,policy},now);
 const journal=initialPreparedJournal(admissionCheckpoint(admission,id.authorityId));
 const execution=initialExecutionLedger(id.authorityId,id.epoch,now);
 const dispatch=HOSTED_IDLE_GATE,jobs=initialPrivateCleanupJobs(id.authorityId,id.epoch,now,approved);
 const scopes=initialHostedScopeRegistry(id,now),evidence=initialHostedRecoveryEvidence(id,now);
 const operational=Object.freeze({admission,journal,execution,dispatch,jobs,scopes,evidence});
 const witness=initialRecoveryWitness(id,hostedCheckpointVector(operational));
 const head=(JSON.parse(witness) as {head:WitnessHead}).head;
 return Object.freeze({...operational,owner:initialHostedOwner(id),witness,anchor:initialRecoveryAnchor(id,head)});
}
