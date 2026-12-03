import test from 'node:test';
import assert from 'node:assert/strict';
import {parseChatEntry,parseChatPage} from '../src/workflow/workflow-conversation.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const base={entryId:id(1),sequence:7,stepInstanceId:id(2),createdAt:'2026-12-03T10:00:00Z',author:'system',mine:false,body:null,submissionId:null};
const directions='Prepare the next requirements.';
test('all four official outcomes can carry immutable applicant-facing directions',()=>{
 for(const [kind,officialStatus] of [['step_changed','completed'],['group_changed','transferred'],['status_changed','approved'],['status_changed','rejected']]){
  const e={...base,kind,officialStatus,directions};
  assert.deepEqual(parseChatEntry(e,'applicant'),e);
  assert.deepEqual(parseChatEntry(e,'staff'),e);
 }
});
test('directions cannot be spoofed on ordinary messages or non-outcome events',()=>{
 for(const e of [{...base,kind:'status_changed',officialStatus:'in_review'},{...base,kind:'status_changed',officialStatus:'awaiting_submission'},{...base,kind:'submission_requested',officialStatus:null,submissionId:id(4)},{...base,kind:'message',officialStatus:null,author:'staff',body:'Hi'}])assert.throws(()=>parseChatEntry({...e,directions},'applicant'));
});
test('optional directions are bounded, plain text, and absent rather than null',()=>{
 const e={...base,kind:'status_changed',officialStatus:'approved'};
 assert.deepEqual(parseChatEntry(e,'applicant'),e);
 for(const bad of ['', '   ',null,{},'x'.repeat(2001),'a\0b'])assert.throws(()=>parseChatEntry({...e,directions:bad},'applicant'));
 assert.throws(()=>parseChatEntry({...e,directions,documents:[id(5)]},'applicant'));
});
test('closed conversation can retain outcome directions without enabling sending',()=>{
 const e={...base,kind:'group_changed',officialStatus:'transferred',directions};
 const page={applicationId:id(3),visitId:id(4),visitRevision:9,visitState:'transferred',currentStepInstanceId:null,canSend:false,items:[e],nextBefore:null};
 assert.deepEqual(parseChatPage(page,{applicationId:id(3),visitId:id(4),access:'applicant',before:null,limit:10}),page);
});
