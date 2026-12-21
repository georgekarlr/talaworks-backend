import test from 'node:test';
import assert from 'node:assert/strict';
import {dataProcessingInput,acknowledgmentInput} from '../src/http/data-processing.ts';
test('activation requires explicit confirmation and revision',()=>{
 assert.deepEqual(dataProcessingInput('control',{command:'open',expectedRevision:3,confirm:true}),{p_revision:3,p_command:'open',p_confirm:true});
 for(const b of [{command:'open',expectedRevision:3,confirm:false},{command:'archive',expectedRevision:3,confirm:true},{command:'open',expectedRevision:0,confirm:true}])assert.throws(()=>dataProcessingInput('control',b));
});
test('staff commands require reason and prohibit arbitrary transitions/metadata',()=>{
 assert.deepEqual(dataProcessingInput('staff',{command:'approve',expectedRevision:3,reason:' Reviewed '}),{p_revision:3,p_command:'approve',p_reason:'Reviewed'});
 for(const b of [{command:'reject',expectedRevision:3,reason:' '},{command:'close',expectedRevision:3,reason:'Done',values:{}},{command:'release',expectedRevision:3,reason:'Done'}])assert.throws(()=>dataProcessingInput('staff',b));
});

test('receipt confirmation requires both identities and explicit consent without actor overrides',()=>{
 const receiptId='10000000-0000-4000-8000-000000000001',releaseId='10000000-0000-4000-8000-000000000002';
 const input={receiptId,releaseId,confirm:true};
 assert.deepEqual(acknowledgmentInput(input),{p_receipt:receiptId,p_release:releaseId,p_confirm:true});
 for(const change of [{confirm:false},{confirm:'true'},{releaseId:'other'},{receiptId:null},{applicantId:receiptId}])
  assert.throws(()=>acknowledgmentInput({...input,...change}));
});
