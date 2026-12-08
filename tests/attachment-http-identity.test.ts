import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {machineClaimsAccepted,createAttachmentIdentityProbe,createAttachmentMachineClient} from '../src/storage/attachment-http-identity.ts';
const subject='11111111-1111-4111-8111-111111111111',session='22222222-2222-4222-8222-222222222222',issuer='https://example.supabase.co/auth/v1';
const claims={sub:subject,session_id:session,iss:issuer,aud:'authenticated',role:'tw_attachment_http_transfer',is_anonymous:false,iat:1000,exp:1300};
test('accepts exact transfer identity only within five minute claim window',()=>{
 assert.equal(machineClaimsAccepted(claims,'transfer',subject,issuer,1001),true);
 assert.equal(machineClaimsAccepted(claims,'cleanup',subject,issuer,1001),false);
 assert.equal(machineClaimsAccepted(claims,'transfer',session,issuer,1001),false);
 assert.equal(machineClaimsAccepted(claims,'transfer',subject,issuer,1300),false);
 assert.equal(machineClaimsAccepted({...claims,exp:1301},'transfer',subject,issuer,1001),false);
});
test('rejects browser identities, anonymous, missing session and wrong issuer or audience',()=>{
 for(const patch of [{role:'authenticated'},{role:'service_role'},{is_anonymous:true},{session_id:undefined},{iss:'https://other.supabase.co/auth/v1'},{aud:['authenticated','other']},{iat:1100}])
 assert.equal(machineClaimsAccepted({...claims,...patch},'transfer',subject,issuer,1001),false);
});
test('requires explicit review and no provider calls for malformed token',async()=>{
 const config={reviewed:true,url:'https://example.supabase.co',publishableKey:'sb_publishable_test',purpose:'transfer' as const,subject};
 let calls=0;const http:typeof fetch=async()=>{calls++;return Response.json(true)};
 assert.throws(()=>createAttachmentIdentityProbe({...config,reviewed:false},async()=>'',http));
 assert.throws(()=>createAttachmentIdentityProbe({...config,publishableKey:'sb_secret_test'},async()=>'',http));
 const probe=createAttachmentIdentityProbe(config,async()=>'bad token',http);
 assert.equal(await probe(),false);assert.equal(calls,0);
});

test('signed machine claims allow only exact purpose RPCs and never send credentials to JWKS',async()=>{
 const {privateKey,publicKey}=await generateKeyPair('ES256');
 const jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const now=Math.floor(Date.now()/1000);
 const config={reviewed:true,url:'https://example.supabase.co',publishableKey:'sb_publishable_test',purpose:'transfer' as const,subject};
 const mint=(patch:Record<string,unknown>={})=>new SignJWT({...claims,iat:now,exp:now+240,...patch}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
 let token=await mint(),mode='normal';const calls:string[]=[];
 const http:typeof fetch=async(input,init)=>{
  const url=new URL(String(input));calls.push(url.pathname);assert.equal(url.origin,config.url);assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  const headers=new Headers(init?.headers);
  if(url.pathname==='/auth/v1/.well-known/jwks.json'){
   assert.equal(headers.has('authorization'),false);assert.equal(headers.has('apikey'),false);
   if(mode==='redirect')return new Response(null,{status:302,headers:{location:'https://foreign.invalid/keys'}});
   return Response.json({keys:[jwk]});
  }
  assert.equal(headers.get('authorization'),'Bearer '+token);assert.equal(headers.get('apikey'),config.publishableKey);
  assert.equal(init?.method,'POST');
  if(mode==='rpc-redirect')return new Response(null,{status:307,headers:{location:'https://foreign.invalid/rpc'}});
  if(mode==='oversize')return Response.json('x'.repeat(65536));
  assert.ok(['/rest/v1/rpc/tw_attachment_http_transfer_probe','/rest/v1/rpc/tw_attachment_http_reserve','/rest/v1/rpc/tw_attachment_http_file_control','/rest/v1/rpc/tw_attachment_http_staff_output_page','/rest/v1/rpc/tw_attachment_http_staff_output_command','/rest/v1/rpc/tw_attachment_http_output_reserve','/rest/v1/rpc/tw_attachment_http_output_claim','/rest/v1/rpc/tw_attachment_http_output_record_stored','/rest/v1/rpc/tw_attachment_http_output_commit_verified' ,'/rest/v1/rpc/tw_attachment_http_staff_multipart_begin','/rest/v1/rpc/tw_attachment_http_staff_multipart_work','/rest/v1/rpc/tw_attachment_http_staff_multipart_record','/rest/v1/rpc/tw_attachment_http_staff_multipart_lookup','/rest/v1/rpc/tw_attachment_http_staff_multipart_commit','/rest/v1/rpc/tw_attachment_http_released_output_page','/rest/v1/rpc/tw_attachment_http_released_output_target'].includes(url.pathname));
  return Response.json(true);
 };
 const client=createAttachmentMachineClient(config,async()=>token,http);
 assert.equal(await client.probe(),true);
 assert.equal(await client.transfer('reserve',{p_submission:subject}),true);
 for(const operation of ['__proto__','../other','tw_c2_session'])await assert.rejects(client.transfer(operation as never,{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 assert.equal(await client.lifecycle('control',{p_org:subject}),true);
 await assert.rejects(client.lifecycle('arbitrary' as never,{}));
 assert.equal(await client.staffOutput('page',{}),true);
 assert.equal(await client.staffOutput('command',{}),true);
 await assert.rejects(client.staffOutput('arbitrary' as never,{}));
 for(const op of ['reserve','claim','recordStored','commitVerified'] as const)assert.equal(await client.outputTransfer(op,{}),true);
 await assert.rejects(client.outputTransfer('arbitrary' as never,{}));
 for(const op of ['begin','work','record','lookup','commit'] as const)assert.equal(await client.staffMultipart(op,{}),true);
 await assert.rejects(client.staffMultipart('arbitrary' as never,{}));
 assert.equal(await client.releasedOutput('page',{}),true);
 assert.equal(await client.releasedOutput('target',{}),true);
 await assert.rejects(client.releasedOutput('arbitrary' as never,{}));
 for(const op of ['applicantTarget','applicantFinish','outputTarget','outputFinish'] as const)await assert.rejects(client.cleanup(op,{}));
 for(const op of ['begin','absent','recoveryTarget','recordRecovered','release'] as const)await assert.rejects(client.multipartCleanup(op,{}));
 assert.equal(calls.length,32);
 for(const patch of [{role:'authenticated'},{role:'tw_attachment_http_cleanup'},{sub:session},{exp:now+301}]){
  token=await mint(patch);calls.length=0;assert.equal(await client.probe(),false);assert.deepEqual(calls,['/auth/v1/.well-known/jwks.json']);
 }
 token=await mint();for(const fault of ['redirect','rpc-redirect','oversize']){
  mode=fault;calls.length=0;assert.equal(await client.probe(),false);assert.equal(calls.length,fault==='redirect'?1:2);
 }
 const cleanup=createAttachmentMachineClient({...config,purpose:'cleanup'},async()=>token,http);calls.length=0;
 await assert.rejects(cleanup.transfer('recordStored',{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 await assert.rejects(cleanup.lifecycle('control',{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 await assert.rejects(cleanup.staffOutput('page',{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 await assert.rejects(cleanup.staffOutput('command',{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 for(const op of ['reserve','claim','recordStored','commitVerified'] as const)await assert.rejects(cleanup.outputTransfer(op,{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 for(const op of ['begin','work','record','lookup','commit'] as const)await assert.rejects(cleanup.staffMultipart(op,{}),/ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE/);
 await assert.rejects(cleanup.releasedOutput('page',{}));
 await assert.rejects(cleanup.releasedOutput('target',{}));
 assert.equal(calls.length,0);
});

test('signed cleanup machine token only permits exact cleanup RPCs',async()=>{
 const {privateKey,publicKey}=await generateKeyPair('ES256');
 const jwk={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'},now=Math.floor(Date.now()/1000);
 const token=await new SignJWT({...claims,role:'tw_attachment_http_cleanup',iat:now,exp:now+240}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
 const calls:string[]=[];
 const client=createAttachmentMachineClient({reviewed:true,url:'https://example.supabase.co',publishableKey:'sb_publishable_test',purpose:'cleanup',subject},async()=>token,async(input)=>{
  const path=new URL(String(input)).pathname;
  if(path==='/auth/v1/.well-known/jwks.json')return Response.json({keys:[jwk]});
  calls.push(path);return Response.json(true);
 });
 for(const op of ['applicantTarget','applicantFinish','outputTarget','outputFinish'] as const)assert.equal(await client.cleanup(op,{}),true);
 await assert.rejects(client.cleanup('arbitrary' as never,{}));await assert.rejects(client.transfer('reserve',{}));
 for(const op of ['begin','absent','recoveryTarget','recordRecovered','release'] as const)assert.equal(await client.multipartCleanup(op,{}),true);
 await assert.rejects(client.multipartCleanup('arbitrary' as never,{}));
 assert.deepEqual(calls,['/rest/v1/rpc/tw_attachment_http_cleanup_applicant_target','/rest/v1/rpc/tw_attachment_http_cleanup_applicant_finish','/rest/v1/rpc/tw_attachment_http_cleanup_output_target','/rest/v1/rpc/tw_attachment_http_cleanup_output_finish','/rest/v1/rpc/tw_attachment_http_multipart_cleanup_begin','/rest/v1/rpc/tw_attachment_http_multipart_cleanup_absent','/rest/v1/rpc/tw_attachment_http_multipart_recovery_target','/rest/v1/rpc/tw_attachment_http_multipart_record_recovered','/rest/v1/rpc/tw_attachment_http_multipart_release_capacity']);
});
