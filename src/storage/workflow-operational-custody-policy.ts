// Inactive operational custody policy. Evidence classifications are claims,
// not verification of real external controls. This module never approves release.
import {createHash} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
const fail=():never=>{throw Error('OPERATIONAL_CUSTODY_POLICY_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v),'utf8').digest('hex');
export const operationalCustodyPolicyVersion='d3-operational-custody-v1';
const rules=[
 ['administrative-separation','security-governance','Independent operators and privilege boundaries for issuer, witness and recovery custodian.'],
 ['key-custody','key-management','Distinct pinned keys, protected signing, access audit, rotation and revocation rehearsal.'],
 ['latest-head-custody','recovery-custodian','Independently retained authenticated high-water mark, with rollback and simultaneous-restore resistance.'],
 ['authenticated-transport','platform-security','Authenticated and authorized channels, isolated endpoints, and denial of publication-side custody writes.'],
 ['trusted-time','platform-security','Independent authenticated clock, bounded skew and fail-closed behavior when time is unavailable.'],
 ['evidence-durability','backup-operator','Independent retention, completeness, immutable history, backup integrity and retention policy.'],
 ['restore-rehearsal','recovery-operator','Independent environment restore with current, stale, tampered and missing evidence scenarios.'],
 ['incident-revocation','incident-response','Documented freeze, revoke, investigate, recover and re-pin procedure with accountable approval.'],
 ['provider-completeness','publication-operator','Authoritative provider event and outcome reconciliation, including unresolved operations.'],
 ['release-review','release-governance','Independent review of all controls and explicit scoped release decision outside this module.']
] as const;
export const operationalCustodyRequirements=Object.freeze(rules.map(([controlId,owner,requirement])=>Object.freeze({controlId,owner,requirement})));
export const operationalCustodyPolicyDigest=sha([operationalCustodyPolicyVersion,operationalCustodyRequirements]);
function exact(v:unknown,fields:string){
 if(!v||typeof v!=='object'||Array.isArray(v))return fail();
 const keys=fields.split(',');
 if(Object.keys(v).length!==keys.length||keys.some(k=>!Object.hasOwn(v,k)))return fail();
 return v as Record<string,unknown>;
}
// A reference only identifies evidence. Neither a digest nor a submitted
// classification establishes that an operational control is actually present.
export function reviewOperationalCustodyPolicy(raw:unknown){
 const p=exact(snapshotChronologyData(raw),'policyVersion,policyDigest,streamId,evidence');
 if(p.policyVersion!==operationalCustodyPolicyVersion||p.policyDigest!==operationalCustodyPolicyDigest||!id(p.streamId)||!Array.isArray(p.evidence)||p.evidence.length>rules.length)return fail();
 const byControl=new Map<string,{classification:'synthetic'|'external-claimed';referenceDigest:string}>();
 const references=new Set<string>();
 for(const value of p.evidence){
  const e=exact(value,'controlId,classification,referenceDigest');
  if(typeof e.controlId!=='string'||!rules.some(r=>r[0]===e.controlId)||byControl.has(e.controlId)||
   (e.classification!=='synthetic'&&e.classification!=='external-claimed')||!hash(e.referenceDigest)||references.has(e.referenceDigest))return fail();
  references.add(e.referenceDigest);
  byControl.set(e.controlId,{classification:e.classification,referenceDigest:e.referenceDigest});
 }
 const controls=Object.freeze(operationalCustodyRequirements.map(r=>{
  const evidence=byControl.get(r.controlId);
  const state=evidence===undefined?'missing' as const:evidence.classification==='synthetic'?'synthetic-only' as const:'external-review-required' as const;
  return Object.freeze({...r,state,referenceDigest:evidence?.referenceDigest??null,accepted:false as const});
 }));
 const reportDigest=sha(['d3-operational-custody-report-v1',p.streamId,operationalCustodyPolicyDigest,controls]);
 return Object.freeze({status:'operational-custody-no-go' as const,execution:'disabled' as const,streamId:p.streamId,
  policyVersion:operationalCustodyPolicyVersion,policyDigest:operationalCustodyPolicyDigest,reportDigest,controls,
  requiredCount:controls.length,acceptedCount:0,missingCount:controls.filter(c=>c.state==='missing').length,
  syntheticCount:controls.filter(c=>c.state==='synthetic-only').length,externalReviewRequiredCount:controls.filter(c=>c.state==='external-review-required').length});
}
