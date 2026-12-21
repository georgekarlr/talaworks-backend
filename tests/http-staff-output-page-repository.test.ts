import test from 'node:test';
import assert from 'node:assert/strict';
import {createHttpStaffOutputPageRepository} from '../src/storage/http-staff-output-page-repository.ts';
import {staffPageRequest,staffCommandInput} from '../src/http/staff-output-page.ts';
import type {StaffOutputHttpOperation} from '../src/storage/attachment-http-identity.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const submissionId=uid(1),draftId=uid(2),slotId=uid(3),reservationId=uid(4),destinationId=uid(5),principalId=uid(6),sessionId=uid(7);
const manifest:RuntimeDestination[]=[{destinationId,mode:'talaworks_managed',fingerprint:'a'.repeat(64)}];
const request=staffPageRequest(submissionId,new URLSearchParams('caseRevision=7&limit=1'));
const page={summary:{submissionId,caseRevision:7,policy:'required_files',draftId,revision:2,released:false,activeCount:102,blockingCount:1,slotCounts:[{slotId,activeCount:102,committedCount:101}],outputRequirementsMet:false,canReviewRelease:false},slots:[{slotId,label:'Document',minFiles:101,maxFiles:null,maxBytes:null,allowedMimeTypes:['application/pdf']}],items:[{reservationId,slotId,bytes:10,mime:'application/pdf',status:'committed',canRemove:true}],allowedCommands:[],nextCursor:reservationId};
const input=staffCommandInput({caseRevision:7,command:{kind:'remove',draftId,reservationId,revision:2,confirm:true}});
const receipt={kind:'remove',submissionId,caseRevision:7,draftId,revision:3,released:false};
function fixture(){
 const calls:{operation:StaffOutputHttpOperation;args:Record<string,unknown>}[]=[];
 let actor={principalId,sessionId},denied=false,checks=0,resultPage:unknown=page,resultReceipt:unknown=receipt;
 const repo=createHttpStaffOutputPageRepository({async staffOutput(operation,args){calls.push({operation,args});if(denied)throw Error('uncertain');return operation==='page'?resultPage:resultReceipt;}},async()=>{checks++;return actor;},manifest);
 return {repo,calls,checks:()=>checks,changeActor:()=>{actor={principalId,sessionId:uid(99)};},deny:()=>{denied=true;},pageResult:(v:unknown)=>{resultPage=v;},receiptResult:(v:unknown)=>{resultReceipt=v;}};
}
test('maps exact staff page and command with server verified actor and manifest',async()=>{
 const f=fixture();
 assert.deepEqual(await f.repo.page(request),page);
 assert.deepEqual(await f.repo.command(submissionId,7,input.command),receipt);
 const scope={p_actor:principalId,p_session:sessionId,p_manifest:manifest};
 assert.deepEqual(f.calls,[{operation:'page',args:{...scope,p_submission:submissionId,p_case_revision:7,p_revision:null,p_discover:true,p_after:null,p_limit:1}},{operation:'command',args:{...scope,p_submission:submissionId,p_case_revision:7,p_command:input.command}}]);
 assert.equal(f.checks(),2);
});
test('rejects malformed requests before identity or RPC and rejects changed session',async()=>{
 const f=fixture();
 for(const bad of [{...request,discover:false},{...request,limit:101},{...request,after:reservationId},{...request,caseRevision:0}])await assert.rejects(f.repo.page(bad));
 await assert.rejects(f.repo.command(submissionId,8,{kind:'create',caseRevision:7}));
 assert.equal(f.calls.length,0);assert.equal(f.checks(),0);
 await f.repo.page(request);f.changeActor();
 await assert.rejects(f.repo.command(submissionId,7,input.command));assert.equal(f.calls.length,1);
});
test('denies foreign or malformed projections, and never automatically retries a command',async()=>{
 const f=fixture();
 f.pageResult({...page,summary:{...page.summary,submissionId:uid(99)}});await assert.rejects(f.repo.page(request));
 f.receiptResult({...receipt,revision:2});await assert.rejects(f.repo.command(submissionId,7,input.command));
 f.deny();await assert.rejects(f.repo.command(submissionId,7,input.command),/uncertain/);
 assert.equal(f.calls.length,3);
});
test('rejects invalid or duplicate destination manifest',()=>{
 for(const m of [[],[manifest[0],manifest[0]],[{...manifest[0],fingerprint:'bad'}]])assert.throws(()=>createHttpStaffOutputPageRepository({staffOutput:async()=>null},async()=>({principalId,sessionId}),m));
});
