import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPair,exportJWK,SignJWT} from 'jose';
import {createHostedMachineTokenProvider,createHostedAttachmentMachineClient,type HostedMachineConfig} from '../src/storage/hosted-machine-token-provider.ts';
const subject='11111111-1111-4111-8111-111111111111',session='22222222-2222-4222-8222-222222222222';
const config:HostedMachineConfig={reviewed:true,issuanceReviewed:true,url:'https://example.supabase.co',publishableKey:'sb_publishable_fixture',purpose:'transfer',subject,email:'machine@example.invalid',password:'x'.repeat(40)};
async function fixture(){
 const {privateKey,publicKey}=await generateKeyPair('ES256'),key={...await exportJWK(publicKey),kid:'fixture',alg:'ES256'};
 const calls:{path:string;body:unknown}[]=[];let fault='',patch:Record<string,unknown>={},refreshCount=0;
 const http:typeof fetch=async(input,init)=>{
  const u=new URL(String(input)),headers=new Headers(init?.headers);assert.equal(u.origin,config.url);assert.equal(init?.redirect,'manual');assert.equal(init?.cache,'no-store');
  calls.push({path:u.pathname+u.search,body:init?.body?JSON.parse(String(init.body)):null});
  if(u.pathname.endsWith('/jwks.json')){assert.equal(headers.has('apikey'),false);assert.equal(headers.has('authorization'),false);return Response.json({keys:[key]});}
  if(u.pathname==='/auth/v1/token'){
   assert.equal(headers.get('apikey'),config.publishableKey);assert.equal(headers.has('authorization'),false);
   if(fault==='redirect')return new Response(null,{status:307,headers:{location:'https://other.invalid'}});
   if(fault==='rate')return Response.json({error:'sensitive fake message'},{status:429});
   if(fault==='oversize')return Response.json('x'.repeat(33000));
   const now=Math.floor(Date.now()/1000),token=await new SignJWT({sub:subject,session_id:session,iss:config.url+'/auth/v1',aud:'authenticated',role:'tw_attachment_http_transfer',is_anonymous:false,iat:now,exp:now+240,...patch}).setProtectedHeader({alg:'ES256',kid:'fixture'}).sign(privateKey);
   return Response.json({access_token:token,refresh_token:'fixture-refresh-'+(++refreshCount),token_type:'bearer',user:{id:fault==='subject'?session:subject}});
  }
  assert.equal(u.pathname,'/rest/v1/rpc/tw_attachment_http_transfer_probe');assert.ok(headers.get('authorization')?.startsWith('Bearer '));return Response.json(true);
 };
 return {http,calls,fault:(x:string)=>{fault=x;},patch:(x:Record<string,unknown>)=>{patch=x;}};
}
test('hosted provider is gated, single-flight and caches only a verified token within the scope',async()=>{
 const f=await fixture();
 for(const c of [{...config,reviewed:false},{...config,issuanceReviewed:false},{...config,publishableKey:'sb_secret_no'},{...config,url:'https://foreign.invalid'},{...config,password:'short'}])assert.throws(()=>createHostedMachineTokenProvider(c,f.http));
 assert.equal(f.calls.length,0);
 const provider=createHostedMachineTokenProvider(config,f.http);
 const tokens=await Promise.all([provider(),provider(),provider()]);assert.equal(tokens[0],tokens[1]);assert.equal(await provider(),tokens[0]);
 assert.deepEqual(f.calls.map(x=>x.path),['/auth/v1/token?grant_type=password','/auth/v1/.well-known/jwks.json']);
 assert.deepEqual(f.calls[0].body,{email:config.email,password:config.password});
});
test('machine client verifies again before every exact RPC',async()=>{
 const f=await fixture(),client=createHostedAttachmentMachineClient(config,f.http);
 assert.equal(await client.probe(),true);assert.equal(await client.probe(),true);
 assert.deepEqual(f.calls.map(x=>x.path),['/auth/v1/token?grant_type=password','/auth/v1/.well-known/jwks.json','/auth/v1/.well-known/jwks.json','/rest/v1/rpc/tw_attachment_http_transfer_probe','/auth/v1/.well-known/jwks.json','/rest/v1/rpc/tw_attachment_http_transfer_probe']);
});
test('invalid issuance and transport failures block the scope without retry or leaked errors',async()=>{
 for(const fault of ['redirect','rate','oversize','subject']){
  const f=await fixture();f.fault(fault);const provider=createHostedMachineTokenProvider(config,f.http);
  await assert.rejects(provider(),{message:'ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE'});
  const n=f.calls.length;await assert.rejects(provider(),{message:'ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE'});assert.equal(f.calls.length,n);
 }
 const issued=Math.floor(Date.now()/1000);
 for(const patch of [{role:'authenticated'},{role:'tw_attachment_http_cleanup'},{sub:session},{iat:issued,exp:issued+301},{is_anonymous:true}]){
  const f=await fixture();f.patch(patch);const provider=createHostedMachineTokenProvider(config,f.http);await assert.rejects(provider(),{message:'ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE'});
 }
});
test('refresh rotation failure never retries old token or falls back to password',async(t)=>{
 const f=await fixture(),start=Date.now();let now=start;t.mock.method(Date,'now',()=>now);
 const provider=createHostedMachineTokenProvider(config,f.http);await provider();
 now=start+220000;f.fault('rate');
 await assert.rejects(provider(),{message:'ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE'});
 assert.deepEqual(f.calls.filter(x=>x.path.includes('/token?')).map(x=>x.body),[{email:config.email,password:config.password},{refresh_token:'fixture-refresh-1'}]);
 const n=f.calls.length;await assert.rejects(provider());assert.equal(f.calls.length,n);
});
test('successful rotation keeps exact session and replaces refresh credential',async(t)=>{
 const f=await fixture(),start=Date.now();let now=start;t.mock.method(Date,'now',()=>now);
 // First token has 40 seconds remaining; move the local renewal clock 15s.
 const epoch=Math.floor(start/1000);f.patch({iat:epoch,exp:epoch+40});
 const provider=createHostedMachineTokenProvider(config,f.http),first=await provider();
 now=start+15000;f.patch({iat:epoch,exp:epoch+240});
 const second=await provider();assert.notEqual(second,first);
 now=start+220000;f.patch({iat:epoch,exp:epoch+290,session_id:subject});
 await assert.rejects(provider(),{message:'ATTACHMENT_HTTP_IDENTITY_UNAVAILABLE'});
 assert.deepEqual(f.calls.filter(x=>x.path.includes('/token?')).map(x=>x.body),[{email:config.email,password:config.password},{refresh_token:'fixture-refresh-1'},{refresh_token:'fixture-refresh-2'}]);
});
