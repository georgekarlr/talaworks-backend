import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createServer} from 'node:http';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
import {composeHttpStorageApi} from '../src/http/http-storage-api.ts';
import {ApiError,type OnlineConfig} from '../src/http/gateway.ts';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {createHttpStorageRuntime,type HttpStorageRuntimeConfig} from '../src/storage/http-storage-runtime.ts';
import {buildDestinationManifest} from '../src/storage/destination-manifest.ts';
const uid=(n:number)=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const subject=uid(1),session=uid(2),actor={principalId:uid(3),sessionId:uid(4)},submissionId=uid(5),destinationId=uid(6),reservationId=uid(7),slotId=uid(8),attachmentId=uid(9),objectId=uid(10),generation='fixture-generation';
const data=Buffer.from('verified attachment'),sha256=createHash('sha256').update(data).digest('hex'),mime='text/plain' as const;
const origin='https://example.supabase.co';
const store={destinationId,accountId:'fixture-account',bucketId:'fixture-bucket',prefix:'review/',keyId:'fixture-key',applicationKey:'synthetic-key-not-real-123'};
const config:HttpStorageRuntimeConfig={review:{enabled:true,reviewed:true,fileLifecycle:true},machine:{reviewed:true,issuanceReviewed:true,url:origin,publishableKey:'sb_publishable_fixture',purpose:'transfer',subject,email:'machine@example.invalid',password:'x'.repeat(40)},managed:[store]};
const input={expectedRevision:1,slotId,idempotencyKey:uid(11),bytes:data.length,mime,sha256};
const signal=()=>new AbortController().signal;
async function fixture(){
 const {privateKey,publicKey}=await generateKeyPair('ES256'),key={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const calls:string[]=[],args:Record<string,unknown>[]=[];let issuance=0,reads=0,badHash=false,publicBucket=false,changed=false;
 const http:typeof fetch=async(url,init)=>{
  const u=new URL(String(url));calls.push(u.pathname);
  if(u.origin===origin){
   if(u.pathname==='/auth/v1/token'){
    issuance++;const now=Math.floor(Date.now()/1000);
    const token=await new SignJWT({sub:subject,session_id:session,iss:origin+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_transfer',is_anonymous:false,iat:now,exp:now+240}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
    return Response.json({access_token:token,refresh_token:'fixture-refresh-'+issuance,token_type:'bearer',user:{id:subject}});
   }
   if(u.pathname.endsWith('/jwks.json'))return Response.json({keys:[key]});
   const a=JSON.parse(String(init?.body));args.push(a);
   if(u.pathname.endsWith('_reserve'))return Response.json({reservationId,submissionId,slotId,expiresAt:Date.now()+60000,bytes:data.length,mime});
   if(u.pathname.endsWith('_read_target')||u.pathname.endsWith('_released_output_target'))return Response.json({submissionId,attachmentId,destinationId,objectId,generation:changed&&reads?'other-generation':generation,bytes:data.length,sha256,mime});
   throw Error('unexpected RPC');
  }
  if(u.pathname.endsWith('b2_authorize_account'))return Response.json({accountId:store.accountId,authorizationToken:'synthetic-provider-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:store.bucketId}],namePrefix:store.prefix+destinationId+'/',capabilities:['listBuckets','readFiles','writeFiles']}}}});
  if(u.pathname.endsWith('b2_list_buckets'))return Response.json({buckets:[{bucketId:store.bucketId,bucketType:publicBucket?'allPublic':'allPrivate'}]});
  if(u.pathname.endsWith('b2_download_file_by_id')){
   reads++;assert.equal(u.searchParams.get('fileId'),generation);
   return new Response(badHash?Buffer.alloc(data.length):data,{headers:{'X-Bz-File-Id':generation,'X-Bz-File-Name':store.prefix+destinationId+'/'+objectId,'Content-Length':String(data.length)}});
  }
  throw Error('unexpected provider');
 };
 return {http,calls,args,issuance:()=>issuance,reads:()=>reads,corrupt:()=>{badHash=true;},publicBucket:()=>{publicBucket=true;},change:()=>{changed=true;}};
}
test('default disabled and invalid feature dependencies fail before network or credential use',()=>{
 const http:typeof fetch=async()=>{throw Error('unexpected network');};
 assert.equal(createHttpStorageRuntime({review:{}},http),null);
 for(const review of [{enabled:false,multipart:true},{enabled:true,reviewed:false,fileLifecycle:true},{enabled:true,reviewed:true},{...config.review,staffTransfers:true},{...config.review,releasedDownloads:true},{...config.review,staffMultipart:true}]){
  assert.throws(()=>createHttpStorageRuntime({...config,review},http));
 }
 assert.throws(()=>createHttpStorageRuntime({...config,machine:{...config.machine!,purpose:'cleanup'}},http));
 assert.throws(()=>createHttpStorageRuntime({...config,byos:[store]},http));
});
test('composition gates methods, pins configuration, separates request token and actor state',async()=>{
 const f=await fixture(),c=structuredClone(config),r=createHttpStorageRuntime(c,f.http)!;
 const a=r.forRequest(async()=>actor),b=r.forRequest(async()=>({...actor,sessionId:uid(99)}));
 assert.equal(a.staffOutputPage,undefined);assert.equal(a.multipart,undefined);assert.equal(a.outputDownload,undefined);
 assert.equal(r.capabilities.attachmentTransfer,true);assert.equal(r.capabilities.staffOutputTransfers,false);
 c.managed![0].prefix='foreign/';
 assert.equal((await a.reserve(submissionId,input)).reservationId,reservationId);
 assert.equal((await b.reserve(submissionId,input)).reservationId,reservationId);
 assert.equal(f.issuance(),2);assert.equal(f.reads(),0);
 assert.deepEqual(f.args[0].p_manifest,buildDestinationManifest([store],[]));assert.equal(f.args[1].p_session,uid(99));
});
test('verified download performs exact read and second authorization with no private metadata',async()=>{
 for(const released of [false,true]){
  const f=await fixture(),r=createHttpStorageRuntime({...config,review:{...config.review,releasedPages:released,releasedDownloads:released}},f.http)!;
  const a=r.forRequest(async()=>actor),result=await (released?a.outputDownload!:a.download)(submissionId,attachmentId,signal());
  assert.deepEqual(result,{bytes:data,mime});assert.equal(f.reads(),1);assert.equal(f.issuance(),1);assert.equal(f.args.length,2);
  assert.equal(f.args[0].p_actor,actor.principalId);assert.equal(f.args[1].p_session,actor.sessionId);
  assert.equal(f.calls.filter(x=>x.endsWith(released?'_released_output_target':'_read_target')).length,2);
 }
});
test('corrupt bytes, public bucket, changed target or changed actor never deliver',async()=>{
 for(const fault of ['corrupt','publicBucket','change','actor'] as const){
  const f=await fixture();if(fault!=='actor')f[fault]();
  let n=0;const r=createHttpStorageRuntime(config,f.http)!,a=r.forRequest(async()=>{n++;return fault==='actor'&&n>1?{...actor,sessionId:uid(99)}:actor;});
  await assert.rejects(a.download(submissionId,attachmentId,signal()));
  if(fault==='publicBucket')assert.equal(f.reads(),0);
  if(fault==='actor')assert.equal(f.args.length,1);
 }
});
test('all reviewed optional methods compose without executing a provider call',()=>{
 const r=createHttpStorageRuntime({...config,review:{...config.review,staffPages:true,staffTransfers:true,releasedPages:true,releasedDownloads:true,multipart:true,staffMultipart:true}},async()=>{throw Error('unexpected network');})!;
 const a=r.forRequest(async()=>actor);
 for(const method of [a.staffOutputPage,a.staffOutputCommand,a.reserveOutput,a.transferOutput,a.outputPage,a.outputDownload,a.multipart?.begin,a.multipart?.commit,a.staffMultipart?.finish,a.staffMultipart?.commit])assert.equal(typeof method,'function');
 assert.equal(Object.hasOwn(a,'cleanup'),false);
});

test('client disconnect retains local download admission until held provider call returns', {timeout:15000},async()=>{
 const f=await fixture();
 let enter!:()=>void,release!:()=>void,aborted!:()=>void,terminal!:()=>void;
 const entered=new Promise<void>(r=>{enter=r;}),hold=new Promise<void>(r=>{release=r;}),cancelObserved=new Promise<void>(r=>{aborted=r;}),returned=new Promise<void>(r=>{terminal=r;});
 let held=false,providerReturns=0,firstFinished=false,firstHeaders=false;
 // Deliberately ignore cancellation until the test releases the provider.
 // The real candidate runtime must await that operation rather than infer
 // cessation from the client disconnect or release its slot prematurely.
 const http:typeof fetch=async(url,init)=>{
  if(new URL(String(url)).pathname.endsWith('b2_download_file_by_id')&&!held){
   held=true;const signal=init?.signal;assert.ok(signal);
   const onAbort=()=>aborted();
   signal.addEventListener('abort',onAbort,{once:true});
   if(signal.aborted)onAbort();
   enter();try{await hold;}finally{signal.removeEventListener('abort',onAbort);}
   providerReturns++;
  }
  return f.http(url,init);
 };
 const runtime=createHttpStorageRuntime(config,http)!;
 const cfg:OnlineConfig={url:origin,publishableKey:config.machine!.publishableKey,groupDirectoryEnabled:true,groupIntakeSettingsEnabled:true,dataIntakeEnabled:true,dataProcessingEnabled:true,attachmentPlanningEnabled:true};
 const service=composeHttpStorageApi(cfg,runtime).service;
 let firstOutcome='';
 const server=createServer(async(req,res)=>{
  const first=req.url==='/first',other=req.url==='/other';
  const verified=async()=>other?{principalId:uid(90),sessionId:uid(91)}:actor;
  try{await service.download!(verified,submissionId,attachmentId,res);if(first)firstOutcome='resolved';}
  catch(e){
   const status=e instanceof ApiError?e.status:500;
   if(first)firstOutcome=String(status);
   if(!res.destroyed&&!res.headersSent){res.writeHead(status,{'content-type':'application/json'});res.end(JSON.stringify({error:e instanceof ApiError?e.code:'UNEXPECTED'}));}
  }finally{if(first){firstFinished=true;firstHeaders=res.headersSent;terminal();}}
 });
 const c=new AbortController();let initial:Promise<unknown>|undefined;
 server.listen(0,'127.0.0.1');await once(server,'listening');
 const url='http://127.0.0.1:'+(server.address() as AddressInfo).port;
 const bounded=(p:Promise<void>)=>Promise.race([p,new Promise<never>((_,reject)=>{const timer=setTimeout(()=>reject(Error('fixture deadline')),5000);timer.unref();})]);
 try{
  initial=fetch(url+'/first',{signal:c.signal}).then(r=>({status:r.status}),()=>({aborted:true}));
  await bounded(entered);c.abort();assert.deepEqual(await initial,{aborted:true});await bounded(cancelObserved);
  assert.equal(firstFinished,false);assert.equal(providerReturns,0);
  const before=f.calls.length,duplicate=await fetch(url+'/duplicate',{signal:AbortSignal.timeout(5000)});
  assert.equal(duplicate.status,429);assert.deepEqual(await duplicate.json(),{error:'TRY_AGAIN_LATER'});assert.equal(f.calls.length,before);
  const other=await fetch(url+'/other',{signal:AbortSignal.timeout(5000)});
  assert.equal(other.status,200);assert.deepEqual(Buffer.from(await other.arrayBuffer()),data);
  assert.equal(firstFinished,false);assert.equal(providerReturns,0);
  release();await bounded(returned);assert.equal(firstOutcome,'403');assert.equal(firstHeaders,false);assert.equal(providerReturns,1);
  const retry=await fetch(url+'/retry',{signal:AbortSignal.timeout(5000)});
  assert.equal(retry.status,200);assert.equal(retry.headers.get('cache-control'),'private, no-store');assert.equal(retry.headers.get('content-length'),String(data.length));assert.deepEqual(Buffer.from(await retry.arrayBuffer()),data);
  assert.equal(f.args.length,5); // cancelled first target, two verified target pairs
 }finally{c.abort();release();await initial?.catch(()=>{});server.closeAllConnections();await new Promise<void>(resolve=>server.close(()=>resolve()));}
});
