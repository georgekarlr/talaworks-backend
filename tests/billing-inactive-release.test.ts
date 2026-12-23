// F.7 source-level inactive release guard. This is not runtime acceptance.
// No network, credentials, deployment bindings or database access.
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {WORKER_CONTRACT_VERSION,assertStorageFreeCapabilities} from '../src/workers/worker-capability-contract.ts';
import {BILLING_CONTRACT_VERSION,BILLING_STATUS_VALUES} from '../src/workers/billing-routes.ts';

const read=(path:string)=>readFileSync(new URL('../'+path,import.meta.url),'utf8');

test('canonical billing status vocabulary and version match the inactive frontend review contract',()=>{
 assert.equal(BILLING_CONTRACT_VERSION,WORKER_CONTRACT_VERSION);
 assert.equal(BILLING_CONTRACT_VERSION,'2026-11-30.v1');
 assert.deepEqual(BILLING_STATUS_VALUES,['invoice-issued','checkout-review-required','payment-unconfirmed','fulfilled']);
});
test('inactive billing candidate is not referenced by either production entrypoint',()=>{
 for(const path of ['src/workers/canonical-production-entry.ts','src/workers/compatibility-entry.ts']){
  const source=read(path);
  // Direct source references only. A full bundle/entrypoint review is still
  // required to establish that no transitive production path exists.
  assert.doesNotMatch(source,/billing-canonical-(?:candidate|composition|boundary|bindings)|billing-(?:provider-)?serving|billing-release-policy/);
 }
});
test('existing exact compatibility capability contract rejects an unexpected checkout advertisement',()=>{
 const keys=['acceptedInvitationFlow','organizationProfileEditing','organizationOwnershipTransfer','organizationMultiGroupAssignment','groupInvitationAcceptance','groupDirectory','groupIntakeSettings','dataIntake','dataProcessing','attachmentPlanning','attachmentDownload','fileLifecycle','attachmentPages','draftAttachmentPages','approvalOutputManagement','staffOutputPages','staffOutputTransfers','attachmentMultipart','staffOutputMultipart','approvalOutputDownloads','releasedOutputPages','attachmentTransfer'];
 const capabilities=Object.fromEntries(keys.map(k=>[k,false]));
 const envelope={contractVersion:WORKER_CONTRACT_VERSION,capabilities};
 assert.deepEqual(assertStorageFreeCapabilities(envelope),capabilities);
 const current={...capabilities,approvalRulePublication:false};
 assert.deepEqual(assertStorageFreeCapabilities({...envelope,capabilities:current}),current);
 for(const approvalRulePublication of [true,null,'false',0]){
  assert.throws(()=>assertStorageFreeCapabilities({...envelope,capabilities:{...current,approvalRulePublication}}),/CAPABILITY_CONTRACT_UNAVAILABLE/);
 }
 assert.throws(()=>assertStorageFreeCapabilities({...envelope,capabilities:{...current,attachmentTransfer:true}}),/CAPABILITY_CONTRACT_UNAVAILABLE/);
 assert.throws(()=>assertStorageFreeCapabilities({...envelope,capabilities:{...capabilities,paymongoCheckout:true}}),/CAPABILITY_CONTRACT_UNAVAILABLE/);
});
