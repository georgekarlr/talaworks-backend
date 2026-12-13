import test from 'node:test';
import assert from 'node:assert/strict';
import {BILLING_REVIEW_SERVING_REVIEWED,parseBillingReviewCommand,projectBillingReviewReceipt} from '../src/http/billing-review-contract.ts';
const id=(n:number)=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const q={kind:'quote',organizationId:id(1),accountId:id(2),contractId:id(3),requestId:id(4),additionalDatabaseGb:5,managedStorageTb:1,interval:'annual'};
const i={kind:'confirm-invoice',organizationId:id(1),accountId:id(2),quoteId:id(5),requestId:id(6),confirm:true};
test('exact quote and confirm contracts are inactive and frozen',()=>{
 assert.equal(BILLING_REVIEW_SERVING_REVIEWED,false);
 assert.deepEqual(parseBillingReviewCommand(q),q);assert.deepEqual(parseBillingReviewCommand(i),i);
 assert.ok(Object.isFrozen(parseBillingReviewCommand(q)));
});
test('billing commands reject identity, rate, quantity, state and scope overrides',()=>{
 for(const patch of [{payerPrincipalId:id(7)},{sessionId:id(7)},{billableMembers:100},{databaseCents:0},{paid:true},{organizationId:'x'},{additionalDatabaseGb:'5'},{additionalDatabaseGb:-1},{managedStorageTb:0.5},{managedStorageTb:100001},{interval:'weekly'}])assert.throws(()=>parseBillingReviewCommand({...q,...patch}),RangeError);
 for(const patch of [{confirm:false},{confirm:'true'},{quoteId:null},{status:'paid'}])assert.throws(()=>parseBillingReviewCommand({...i,...patch}),RangeError);
 const {requestId:_,...missing}=q;assert.throws(()=>parseBillingReviewCommand(missing),RangeError);
});
test('receipt has exact scope and non-payable status, no identities or financial claims',()=>{
 const command=parseBillingReviewCommand(q);
 assert.deepEqual(projectBillingReviewReceipt(command,id(9)),{contractVersion:'2026.12-billing-review-v1',kind:'quote',organizationId:id(1),accountId:id(2),requestId:id(4),draftId:id(9),status:'review-draft',payable:false});
 assert.throws(()=>projectBillingReviewReceipt(command,{id:id(9)}),RangeError);
});
