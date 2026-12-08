import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {once} from 'node:events';
import {request as httpRequest} from 'node:http';
import type {AddressInfo} from 'node:net';
import {createApp} from '../src/http/app.ts';
import type {AttachmentService} from '../src/http/attachment-service.ts';
import type {OnlineConfig} from '../src/http/gateway.ts';
import {prepareMultipartService} from '../src/storage/multipart-runtime.ts';
import {buildDestinationManifest,type DestinationMode} from '../src/storage/destination-manifest.ts';
import {planMultipart,partGeometry,type PartIntent} from '../src/storage/multipart-contract.ts';
import type {TransferPool} from '../src/storage/transfer-repository.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const managed={destinationId:uid(1),accountId:'fixture-managed',bucketId:'managed-bucket',prefix:'managed/',keyId:'managed-key',applicationKey:'synthetic-managed-test-key'};
const byos={destinationId:uid(2),accountId:'fixture-byos',bucketId:'byos-bucket',prefix:'byos/',keyId:'byos-key',applicationKey:'synthetic-byos-test-key'};
const principal=uid(3),actorSession=uid(4),submission=uid(5),reservation=uid(6),sessionId=uid(7),objectId=uid(8),attempt=uid(9),draft=uid(10),slot=uid(11),attachmentId=uid(12),providerId='fixture-generation';
const bytes=Buffer.alloc(5000001,19),g=planMultipart(bytes.length),sha256=createHash('sha256').update(bytes).digest('hex');
const token='fixture-access-token-0000000';
const config:OnlineConfig={url:'https://example.invalid',publishableKey:'sb_publishable_fixture',groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true,multipartHttpEnabled:true};
const attachment:AttachmentService={async reserve(){throw Error('unexpected reserve');},async transfer(){throw Error('unexpected single transfer');},async fileLifecycle(){throw Error();},async staffOutputPage(){throw Error();},async staffOutputCommand(){throw Error();},async reserveOutput(){throw Error();},async transferOutput(){throw Error();}};
const auth:typeof fetch=async(input)=>{
 const path=new URL(String(input)).pathname;
 if(path==='/auth/v1/user')return Response.json({id:principal,email:'fixture@example.invalid',email_confirmed_at:'2026-01-01'});
 if(path==='/rest/v1/rpc/tw_c2_session')return Response.json({principal:{principalId:principal},session:{principalId:principal,sessionId:actorSession,authMethod:'native_tala'},identities:[{principalId:principal}]});
 throw Error('unexpected auth call');
};
function fixture(mode:DestinationMode,loseCommit=false){
 const staff=mode==='byos',selected=staff?byos:managed,manifest=buildDestinationManifest([managed],[byos]),binding=manifest.find(x=>x.mode===mode)!;
 const scope=[submission,staff?draft:null,reservation,staff?7:3,3];
 const name=selected.prefix+selected.destinationId+'/'+objectId;
 const expiresAt=Date.now()+300000;
 const target={...g,sessionId,objectId,destinationId:selected.destinationId,sha256,expiresAt};
 const receipt={attachmentId,submissionId:submission,slotId:slot,revision:4,bytes:bytes.length,mime:'application/pdf',...(staff?{draftId:draft}:{})};
 let state:'start_pending'|'uploading'|'finalize_pending'='start_pending',providerState:'absent'|'start'|'upload'='absent',confirmed=0,pending:number|null=null,finished=false,committed=false,started=false,openTx=0,seq=0;
 const intents:PartIntent[]=[],parts=new Map<number,Record<string,unknown>>(),events:string[]=[],mutations:string[]=[];
 const progress=()=>({...g,sessionId,state,confirmedParts:confirmed,confirmedBytes:Math.min(g.bytes,confirmed*g.partBytes),pendingPart:pending});
 const work=(action:string,partAttemptId:string|null=null)=>({action,progress:progress(),target,transferAttemptId:attempt,fingerprint:binding.fingerprint,mode,providerId:state==='start_pending'?null:providerId,partAttemptId,intents:action==='finish'?intents:[],finished});
 const result=(value:unknown)=>({rows:[{value}]});
 const pool:TransferPool={async connect(){
  let inTx=false,role=false,claims:Record<string,unknown>|null=null,bound=false,write=false,change:(()=>void)|undefined;
  return {async query(sql,args){
   if(sql==='BEGIN'){assert.equal(inTx,false);inTx=true;openTx++;return {rows:[]};}
   if(sql==='ROLLBACK'){if(inTx){inTx=false;openTx--;}change=undefined;return {rows:[]};}
   if(sql==='COMMIT'){assert.ok(inTx);change?.();inTx=false;openTx--;events.push('tx-commit');if(write&&loseCommit)throw Error('lost acknowledgement');return {rows:[]};}
   assert.ok(inTx);
   if(sql==='SET LOCAL ROLE tw_attachment_service'){role=true;return {rows:[]};}
   assert.ok(role);
   if(sql.startsWith('SET LOCAL '))return {rows:[]};
   if(sql.includes("set_config('request.jwt.claims'")){claims=JSON.parse(String(args?.[0]));return {rows:[]};}
   if(sql.includes('attachment_bind_runtime(')){assert.deepEqual(JSON.parse(String(args?.[0])),manifest);assert.equal(claims?.sub,principal);assert.equal(claims?.session_id,actorSession);bound=true;return {rows:[{ready:true}]};}
   if(sql.includes('service_multipart_record_evidence(')){
    assert.deepEqual(claims,{});assert.equal(bound,false);
    assert.deepEqual(args?.slice(0,6),[sessionId,attempt,objectId,selected.destinationId,binding.fingerprint,mode]);
    assert.equal(args?.[7],providerId);
    const kind=args?.[6];events.push('record-'+kind);
    if(kind==='start'){assert.equal(providerState,'start');change=()=>{state='uploading';};return result({...progress(),state:'uploading'});}
    if(kind==='part'){
     const i=intents[confirmed];assert.equal(args?.[8],uid(100+i.partNumber));assert.deepEqual(args?.slice(9),[i.partNumber,i.bytes,i.sha1,i.sha256]);assert.ok(parts.has(i.partNumber));
     change=()=>{confirmed++;pending=null;};return result({...progress(),confirmedParts:i.partNumber,confirmedBytes:Math.min(g.bytes,i.partNumber*g.partBytes),pendingPart:null});
    }
    assert.equal(kind,'finish');assert.equal(providerState,'upload');assert.equal(args?.[10],g.bytes);assert.equal(args?.[12],sha256);change=()=>{finished=true;};return result(progress());
   }
   assert.ok(bound);assert.deepEqual(args?.slice(0,5),scope);
   if(sql.includes('service_multipart_begin_work(')){assert.equal(started,false);change=()=>{started=true;};events.push('intent-start');return result(work('start'));}
   assert.equal(args?.[5],sessionId);
   if(sql.includes('service_multipart_scoped_work(')){
    if(args?.[6]==='status')return result(work('status'));
    if(args?.[6]==='part'){
     const i={partNumber:Number(args[7]),offset:Number(args[8]),bytes:Number(args[9]),sha1:String(args[10]),sha256:String(args[11])};
     assert.deepEqual({...i,sha1:undefined,sha256:undefined},{...partGeometry(g,confirmed+1),sha1:undefined,sha256:undefined});
     assert.equal(pending,null);events.push('intent-part');change=()=>{pending=i.partNumber;intents.push(i);};
     return result({...work('write',uid(100+i.partNumber)),progress:{...progress(),pendingPart:i.partNumber}});
    }
    assert.equal(args?.[6],'finish');assert.equal(confirmed,g.partCount);events.push('intent-finish');change=()=>{state='finalize_pending';};
    return result({...work('finish'),progress:{...progress(),state:'finalize_pending'}});
   }
   if(sql.includes('service_multipart_lookup_commit(')){events.push('lookup');return result(committed?receipt:null);}
   if(sql.includes('service_multipart_commit_verified(')){
    assert.ok(finished);assert.equal(providerState,'upload');assert.deepEqual(args,[...scope,sessionId,attempt,objectId,selected.destinationId,binding.fingerprint,mode,providerId,g.bytes,sha256,expiresAt]);
    events.push('canonical-commit');write=true;change=()=>{committed=true;};return result(receipt);
   }
   throw Error('unexpected SQL');
  },release(){assert.equal(inTx,false);}};
 }};
 const file=(action:'start'|'upload')=>({accountId:selected.accountId,bucketId:selected.bucketId,fileName:name,fileId:providerId,action,contentType:'application/octet-stream',contentLength:action==='start'?0:g.bytes,contentSha1:'none',fileInfo:{tw_session_id:sessionId,tw_sha256:sha256}});
 let current=selected;
 const provider:typeof fetch=async(input,init)=>{
  assert.equal(openTx,0,'provider operation must be outside SQL transaction');assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  const u=new URL(String(input)),method=u.pathname.split('/')[3],headers=new Headers(init?.headers);
  if(method==='b2_authorize_account'){
   current=[managed,byos].find(c=>headers.get('Authorization')==='Basic '+Buffer.from(c.keyId+':'+c.applicationKey).toString('base64'))!;
   assert.ok(current);return Response.json({accountId:current.accountId,authorizationToken:'fixture-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:current.bucketId}],namePrefix:current.prefix+current.destinationId+'/',capabilities:['readFiles','writeFiles','listBuckets','listFiles']}}}});
  }
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:current.bucketId,bucketType:'allPrivate'}]});
  assert.equal(current.destinationId,selected.destinationId);
  if(method==='b2_download_file_by_id'){
   assert.equal(providerState,'upload');assert.equal(u.searchParams.get('fileId'),providerId);events.push('readback');
   return new Response(bytes,{headers:{'X-Bz-File-Id':providerId,'X-Bz-File-Name':encodeURIComponent(name),'Content-Length':String(bytes.length)}});
  }
  if(method==='b2_upload_part'){
   assert.equal(pending,confirmed+1);const i=intents[confirmed];assert.equal(Number(headers.get('X-Bz-Part-Number')),i.partNumber);assert.equal(headers.get('X-Bz-Content-Sha1'),i.sha1);
   assert.deepEqual(Buffer.from(init?.body as Uint8Array),bytes.subarray(i.offset,i.offset+i.bytes));const p={fileId:providerId,partNumber:i.partNumber,contentLength:i.bytes,contentSha1:i.sha1};
   parts.set(i.partNumber,p);mutations.push('part');return Response.json(p);
  }
  const b=JSON.parse(String(init?.body));
  if(method==='b2_list_unfinished_large_files'){assert.equal(b.namePrefix,name);return Response.json({files:providerState==='start'?[file('start')]:[],nextFileId:null});}
  if(method==='b2_list_file_versions'){assert.equal(b.prefix,name);return Response.json({files:providerState==='absent'?[]:[file(providerState)],nextFileName:null,nextFileId:null});}
  if(method==='b2_start_large_file'){assert.ok(started);assert.equal(providerState,'absent');assert.equal(b.fileName,name);providerState='start';mutations.push('start');return Response.json(file('start'));}
  if(method==='b2_get_upload_part_url')return Response.json({fileId:providerId,authorizationToken:'part-token',uploadUrl:'https://pod-001.backblaze.com/b2api/v4/b2_upload_part/'+providerId+'/0037'});
  if(method==='b2_list_parts'){const all=[...parts.entries()].filter(([n])=>n>=b.startPartNumber).map(([,p])=>p);return Response.json({parts:all.slice(0,b.maxPartCount),nextPartNumber:all.length>b.maxPartCount?b.startPartNumber+b.maxPartCount:null});}
  if(method==='b2_finish_large_file'){assert.equal(state,'finalize_pending');assert.deepEqual(b.partSha1Array,intents.map(i=>i.sha1));providerState='upload';mutations.push('finish');return Response.json(file('upload'));}
  throw Error('unexpected provider operation');
 };
 return {pool,provider,receipt,events,mutations,scope,staff};
}
async function runFixture(mode:DestinationMode,lost=false){
 const f=fixture(mode,lost);const factory=await prepareMultipartService(f.pool,{stores:[managed],byosStores:[byos]},f.provider);
 const app=createApp(config,auth,attachment,factory);app.listen(0,'127.0.0.1');await once(app,'listening');
 const root='http://127.0.0.1:'+(app.address() as AddressInfo).port+'/api/v1/data-submissions/'+submission+(f.staff?'/output-drafts/'+draft+'/output-reservations/':'/attachment-reservations/')+reservation+'/multipart';
 const call=async(suffix='',body?:Buffer,n?:number,offset?:number)=>{
  const r=await fetch(root+suffix,{method:'POST',headers:{authorization:'Bearer '+token,'x-talaworks-case-revision':f.staff?'7':'3','x-talaworks-draft-revision':'3',...(body?{'content-type':'application/octet-stream','x-talaworks-part-number':String(n),'x-talaworks-part-offset':String(offset)}:{})},body,signal:AbortSignal.timeout(10000)});
  return {status:r.status,body:await r.json()};
 };
 try{
  const b=await call();assert.equal(b.status,200);assert.equal(b.body.state,'uploading');
  for(let n=1;n<=g.partCount;n++){const i=partGeometry(g,n),p=await call('/'+sessionId+'/part',bytes.subarray(i.offset,i.offset+i.bytes),n,i.offset);assert.equal(p.status,200);assert.equal(p.body.confirmedParts,n);}
  const finish=await call('/'+sessionId+'/finish');assert.equal(finish.status,200);assert.equal(finish.body.uploadFinished,true);assert.equal(f.events.includes('canonical-commit'),false);
  const c=await call('/'+sessionId+'/commit');if(lost){assert.equal(c.status,503);assert.deepEqual(c.body,{error:'MULTIPART_OUTCOME_UNCONFIRMED'});}else{assert.equal(c.status,200);assert.deepEqual(c.body,f.receipt);}
  const replay=await call('/'+sessionId+'/commit');assert.equal(replay.status,200);assert.deepEqual(replay.body,f.receipt);
  assert.deepEqual(f.mutations,['start','part','part','finish']);assert.equal(f.events.filter(e=>e==='readback').length,1);assert.equal(f.events.filter(e=>e==='canonical-commit').length,1);
 }finally{app.closeAllConnections();await new Promise<void>(resolve=>app.close(()=>resolve()));}
}
test('real multipart HTTP factory composes managed applicant and BYOS staff upload with exact readback and receipt replay',async()=>{await runFixture('talaworks_managed');await runFixture('byos');});
test('real composed runtime recovers lost canonical commit acknowledgement without another provider write or readback',async()=>{await runFixture('talaworks_managed',true);});
test('multipart Expect requests rejected before interim continue, auth or runtime work',async()=>{
 let authCalls=0;const app=createApp(config,async()=>{authCalls++;throw Error('unexpected auth');},attachment);
 app.listen(0,'127.0.0.1');await once(app,'listening');const port=(app.address() as AddressInfo).port;
 try{
  for(const expect of ['100-continue','unrecognized']){
   const result=await new Promise<{status:number|undefined;connection:string|undefined;continued:boolean;body:string}>((resolve,reject)=>{
    let continued=false;
    const req=httpRequest({host:'127.0.0.1',port,path:'/api/v1/data-submissions/'+submission+'/attachment-reservations/'+reservation+'/multipart/'+sessionId+'/part',method:'POST',headers:{Expect:expect,'Content-Length':'5000000'}},res=>{let body='';res.on('data',b=>body+=b);res.on('end',()=>{req.destroy();resolve({status:res.statusCode,connection:res.headers.connection,continued,body});});});
    req.on('continue',()=>{continued=true;req.destroy();reject(Error('unexpected interim continue'));});req.on('error',reject);req.setTimeout(3000,()=>req.destroy(Error('timeout')));req.flushHeaders();
   });
   assert.deepEqual(result,{status:400,connection:'close',continued:false,body:JSON.stringify({error:'INVALID_REQUEST'})});
  }
  assert.equal(authCalls,0);
 }finally{app.closeAllConnections();await new Promise<void>(resolve=>app.close(()=>resolve()));}
});
