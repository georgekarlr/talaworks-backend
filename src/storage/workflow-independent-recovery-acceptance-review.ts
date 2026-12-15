// Inactive independent recovery assessment boundary. Signatures authenticate
// assessment references, not actual operation of controls or release authority.
import {createHash,createPublicKey,verify} from 'node:crypto';
import {snapshotChronologyData} from './workflow-commit-chronology-review.ts';
import {reviewOperationalCustodyPolicy} from './workflow-operational-custody-policy.ts';
import {reviewCustodiedPublicationRestore} from './workflow-recovery-custody-review.ts';
const fail=():never=>{throw Error('RECOVERY_ACCEPTANCE_REVIEW_INVALID');};
const hash=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=(v:unknown):v is string=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const key=(v:unknown):v is string=>typeof v==='string'&&/^302a300506032b6570032100[a-f0-9]{64}$/.test(v);
const time=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const role=(v:unknown):v is 'security-reviewer'|'recovery-reviewer'=>v==='security-reviewer'||v==='recovery-reviewer';
const sha=(v:unknown)=>createHash('sha256').update(JSON.stringify(v),'utf8').digest('hex');
function exact(raw:unknown,fields:string){
 if(!raw||typeof raw!=='object'||Array.isArray(raw))return fail();
 const keys=fields.split(',');
 if(Object.keys(raw).length!==keys.length||keys.some(k=>!Object.hasOwn(raw,k)))return fail();
 return raw as Record<string,unknown>;
}
function body(raw:unknown){
 const b=exact(snapshotChronologyData(raw),'reviewerId,role,streamId,policyDigest,reportDigest,revision,recoverySeal,custodyReceiptDigest,decision,issuedAt,expiresAt');
 if(!id(b.reviewerId)||!role(b.role)||!id(b.streamId)||!hash(b.policyDigest)||!hash(b.reportDigest)||
 typeof b.revision!=='number'||!Number.isSafeInteger(b.revision)||b.revision<1||b.revision>128||
 !hash(b.recoverySeal)||!hash(b.custodyReceiptDigest)||(b.decision!=='reviewed-reference'&&b.decision!=='hold')||
 !time(b.issuedAt)||!time(b.expiresAt)||b.expiresAt<=b.issuedAt||b.expiresAt-b.issuedAt>30000)return fail();
 return Object.freeze({reviewerId:b.reviewerId,role:b.role,streamId:b.streamId,policyDigest:b.policyDigest,reportDigest:b.reportDigest,
  revision:b.revision,recoverySeal:b.recoverySeal,custodyReceiptDigest:b.custodyReceiptDigest,decision:b.decision,issuedAt:b.issuedAt,expiresAt:b.expiresAt});
}
export function recoveryAssessmentSigningMessage(raw:unknown){return JSON.stringify(['d3-recovery-assessment-v1',body(raw)]);}
type Restore=Parameters<typeof reviewCustodiedPublicationRestore>;
export function reviewIndependentRecoveryAcceptance(rawPolicy:unknown,rawReviewerPins:unknown,rawAssessments:unknown,now:unknown,
 custody:Restore[0],custodyRecords:Restore[1],witness:Restore[2],finalPin:Restore[3],rows:Restore[4],evidence:Restore[5]){
 if(!time(now))return fail();
 const policy=reviewOperationalCustodyPolicy(rawPolicy);
 const c=exact(snapshotChronologyData(custody),'custodianId,streamId,publicKeySpkiHex,expectedRevision,expectedDigest');
 const w=exact(snapshotChronologyData(witness),'witnessId,publicKeySpkiHex');
 const p=exact(snapshotChronologyData(finalPin),'checkpoint,inventory');
 const cp=exact(p.checkpoint,'streamId,issuerId,publicKeySpkiHex,expectedRevision,expectedCheckpointDigest');
 if(policy.streamId!==cp.streamId)return fail();
 const pins=snapshotChronologyData(rawReviewerPins),assessments=snapshotChronologyData(rawAssessments);
 if(!Array.isArray(pins)||pins.length!==2||!Array.isArray(assessments)||assessments.length>2)return fail();
 const ids=new Set([c.custodianId,w.witnessId,cp.issuerId]),keys=new Set([c.publicKeySpkiHex,w.publicKeySpkiHex,cp.publicKeySpkiHex]);
 const byRole=new Map<string,{reviewerId:string;publicKeySpkiHex:string}>();
 for(const raw of pins){
  const pin=exact(raw,'reviewerId,role,publicKeySpkiHex');
  if(!id(pin.reviewerId)||!role(pin.role)||!key(pin.publicKeySpkiHex)||ids.has(pin.reviewerId)||keys.has(pin.publicKeySpkiHex)||byRole.has(pin.role))return fail();
  ids.add(pin.reviewerId);keys.add(pin.publicKeySpkiHex);byRole.set(pin.role,{reviewerId:pin.reviewerId,publicKeySpkiHex:pin.publicKeySpkiHex});
 }
 const restored=reviewCustodiedPublicationRestore(c,custodyRecords,w,p,rows,evidence);
 const results=new Map<string,{decision:string;digest:string}>();
 for(const raw of assessments){
  const a=exact(raw,'body,signature'),b=body(a.body),pin=byRole.get(b.role);
  if(!pin||results.has(b.role)||b.reviewerId!==pin.reviewerId||b.streamId!==policy.streamId||
   b.policyDigest!==policy.policyDigest||b.reportDigest!==policy.reportDigest||b.revision!==restored.revision||
   b.recoverySeal!==restored.seal||b.custodyReceiptDigest!==restored.custodyReceiptDigest||
   now<b.issuedAt||now>=b.expiresAt||typeof a.signature!=='string'||!/^[a-f0-9]{128}$/.test(a.signature))return fail();
  const message=recoveryAssessmentSigningMessage(b);
  try{
   const pub=createPublicKey({key:Buffer.from(pin.publicKeySpkiHex,'hex'),format:'der',type:'spki'});
   if(pub.asymmetricKeyType!=='ed25519'||pub.export({format:'der',type:'spki'}).toString('hex')!==pin.publicKeySpkiHex||
    !verify(null,Buffer.from(message,'utf8'),pub,Buffer.from(a.signature,'hex')))return fail();
  }catch{return fail();}
  results.set(b.role,{decision:b.decision,digest:sha(['d3-recovery-assessment-record-v1',message,a.signature])});
 }
 const reviews=Object.freeze(['security-reviewer','recovery-reviewer'].map(role=>{
  const r=results.get(role),pin=byRole.get(role)!;
  return Object.freeze({role,reviewerId:pin.reviewerId,publicKeySpkiHex:pin.publicKeySpkiHex,state:r?.decision??'missing',assessmentDigest:r?.digest??null});
 }));
 const referenceCoverage=reviews.every(r=>r.state==='reviewed-reference');
 const reportDigest=sha(['d3-independent-recovery-review-v1',policy.reportDigest,restored.seal,restored.custodyReceiptDigest,reviews]);
 return Object.freeze({status:'operational-recovery-no-go' as const,execution:'disabled' as const,freshness:'not-established' as const,
  revision:restored.revision,unresolved:restored.unresolved,policyReportDigest:policy.reportDigest,reportDigest,reviews,referenceCoverage,
  acceptedControlCount:policy.acceptedCount,blockers:Object.freeze([
   ...policy.controls.map(r=>r.controlId),
   ...reviews.filter(r=>r.state!=='reviewed-reference').map(r=>r.role),
   'independent-operational-verification-required'
  ])});
}
