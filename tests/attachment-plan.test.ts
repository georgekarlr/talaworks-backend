import test from 'node:test';
import assert from 'node:assert/strict';
import {attachmentPlanInput} from '../src/http/attachment-plan.ts';
const slot={slotId:'10000000-0000-4000-8000-000000000001',label:' Supporting document ',minFiles:1,maxFiles:1,maxBytes:1048576,allowedMimeTypes:['application/pdf']};
const plan={confirm:true,expectedRevision:2,mode:'talaworks_managed',destinationId:null,slots:[slot]};
test('plan accepts bounded slot requirements but rejects untrusted infrastructure',()=>{
 assert.equal(attachmentPlanInput(plan).p_payload.slots[0].label,'Supporting document');
 for(const b of [{...plan,endpointUrl:'https://example.invalid'},{...plan,confirm:false},{...plan,slots:[slot,slot]},{...plan,slots:[{...slot,maxBytes:10485761}]},{...plan,slots:[{...slot,allowedMimeTypes:['text/html']}]},{...plan,mode:'none'}])assert.throws(()=>attachmentPlanInput(b));
});

test('all nine explicit formats may be configured; legacy, macro-enabled and archive MIME types denied',()=>{
 const allowed=['application/pdf','image/png','image/jpeg','image/webp','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','application/vnd.openxmlformats-officedocument.presentationml.presentation','text/csv','text/plain'];
 assert.deepEqual(attachmentPlanInput({...plan,slots:[{...slot,allowedMimeTypes:allowed}]}).p_payload.slots[0].allowedMimeTypes,allowed);
 for(const mime of ['application/msword','application/zip','application/vnd.ms-excel.sheet.macroEnabled.12','image/svg+xml'])assert.throws(()=>attachmentPlanInput({...plan,slots:[{...slot,allowedMimeTypes:[mime]}]}));
});
