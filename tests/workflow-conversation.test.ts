import test from 'node:test';
import assert from 'node:assert/strict';
import {parseChatPage,parseChatEntry,parseSentMessage,type ChatScope} from '../src/workflow/workflow-conversation.ts';
const id=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const scope:ChatScope={applicationId:id(1),visitId:id(2),access:'applicant',before:null,limit:2};
const base={entryId:id(4),sequence:3,stepInstanceId:id(3),createdAt:'2026-12-03T10:00:00.123456+00:00'};
const message={...base,kind:'message',author:'applicant',mine:true,body:'Thank you.',submissionId:null,officialStatus:null};
const event={...base,entryId:id(5),sequence:2,kind:'submission_requested',author:'system',mine:false,body:null,submissionId:id(6),officialStatus:null};
const page={applicationId:scope.applicationId,visitId:scope.visitId,visitRevision:2,visitState:'active',currentStepInstanceId:id(3),canSend:true,items:[message,event],nextBefore:2};
test('scoped conversation supports ordinary messages and structured official events',()=>{
 assert.deepEqual(parseChatPage(page,scope),page);
 assert.deepEqual(parseSentMessage(message,{access:'applicant',stepInstanceId:id(3),body:message.body}),message);
 assert.throws(()=>parseSentMessage(event,{access:'applicant',stepInstanceId:id(3),body:message.body}));
 assert.throws(()=>parseSentMessage(message,{access:'applicant',stepInstanceId:id(8),body:message.body}));
});
test('official events cannot masquerade as messages or carry mismatched state',()=>{
 for(const e of [{...event,author:'staff'},{...event,mine:true},{...event,body:'approved'},{...event,submissionId:null},{...event,officialStatus:'approved'},{...message,author:'system'},{...message,officialStatus:'approved'},{...message,body:'   '},{...message,senderId:id(90)}])assert.throws(()=>parseChatEntry(e,'applicant'));
 const transferred={...event,kind:'group_changed',submissionId:null,officialStatus:'transferred'};
 assert.deepEqual(parseChatEntry(transferred,'applicant'),transferred);
 assert.throws(()=>parseChatEntry({...transferred,officialStatus:'approved'},'applicant'));
});
test('bounded cursor pages reject duplicate, out-of-order and foreign scope data',()=>{
 for(const p of [{...page,items:[event,message]},{...page,items:[message,message]},{...page,nextBefore:3},{...page,items:[message],nextBefore:3},{...page,visitId:id(9)},{...page,items:[message,event,{...event,entryId:id(7),sequence:1}]}])assert.throws(()=>parseChatPage(p,scope));
 assert.throws(()=>parseChatPage(page,{...scope,before:3}));
 assert.deepEqual(parseChatPage({...page,items:[],nextBefore:null},{...scope,before:2}).items,[]);
});
test('closed visit cannot advertise a writable conversation; authors are privacy-scoped',()=>{
 const closed={...page,visitState:'transferred',canSend:false,currentStepInstanceId:null};
 assert.deepEqual(parseChatPage(closed,scope),closed);
 assert.throws(()=>parseChatPage({...page,visitState:'approved'},scope));
 assert.throws(()=>parseChatEntry({...message,mine:false},'applicant'));
 assert.deepEqual(parseChatEntry({...message,mine:false},'staff'),{...message,mine:false});
 assert.throws(()=>parseChatEntry({...message,author:'staff'},'applicant'));
});
