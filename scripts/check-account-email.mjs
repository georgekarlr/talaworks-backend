// node scripts/check-account-email.mjs <path to the original v26 module>
// No network access, actual credentials, outbound messages or live mutations.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createCipheriv,generateKeyPairSync,publicEncrypt,randomBytes,randomUUID} from 'node:crypto';
import {accountEmailRelease} from './account-email-release.mjs';
const source=await accountEmailRelease(readFileSync(process.argv[2],'utf8'));
const code=source.replace('import { httpServerHandler } from "cloudflare:node";','const httpServerHandler=()=>({});')
 .replace('import { env } from "cloudflare:workers";','const env={};')+'\nexport {createApp,dispatchDirectApi,readWorkerApiConfig};';
const {createApp,dispatchDirectApi,readWorkerApiConfig}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'));
const origin='https://talaworks.ceintelly.com', email='test@example.invalid',password=randomBytes(22).toString('hex');
const {privateKey}=generateKeyPairSync('rsa',{modulusLength:3072});
const env={FRONTEND_ORIGIN:origin,SUPABASE_URL:'https://fixture.supabase.co',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
 TALAWORKS_AUTH_PRIVATE_KEY_PEM:privateKey.export({type:'pkcs8',format:'pem'}),TALAWORKS_AUTH_KEY_ID:'fixture',
 TALAWORKS_AUTH_CHALLENGE_SECRET:randomBytes(32).toString('hex'),TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>({success:true})},
 TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_API_REVIEWED:'true',
 TALAWORKS_WORKER_REGISTRATION_REVIEWED:'true',TALAWORKS_WORKER_RECOVERY_REVIEWED:'true'};
const used=new Set(),paths=[],id=randomUUID();
async function provider(url,init){
 const path=new URL(url).pathname.split('/').pop(),b=JSON.parse(init.body||'{}');
 paths.push(path);
 switch(path){
  case 'tw_c2_issue_challenge':return Response.json({challenge:randomUUID(),expiresAt:new Date(Date.now()+90000).toISOString()});
  case 'tw_c2_consume_challenge':if(used.has(b.p_id))return Response.json(false);used.add(b.p_id);return Response.json(true);
  case 'signup':assert.equal(b.password,password);return Response.json({id});
  case 'resend':assert.equal(b.type,'signup');return Response.json({});
  case 'recover':return Response.json({});
  case 'verify':
   if(b.token!==(b.type==='email'?'00112233':'012345'))return Response.json({}, {status:400});
   return Response.json({access_token:'internal-only'});
  case 'user':
   if(init.method==='PUT')assert.equal(b.password,password);
   return Response.json({id,email,email_confirmed_at:new Date().toISOString()});
  case 'tw_c2_session':return Response.json({principal:{principalId:id},session:{principalId:id,authMethod:'native_tala'},identities:[{}]});
  case 'logout':return Response.json({});
  default:throw Error('Unexpected provider request');
 }
}
const app=createApp(readWorkerApiConfig(env),provider);
async function call(path,body,status=200){
 const req=new Request('https://talaworks-api.ceintelly.com/api/v1/auth/'+path,{
  headers:{origin,'cf-connecting-ip':'192.0.2.1','content-type':'application/json'},
  ...(body?{method:'POST',body:JSON.stringify(body)}:{})});
 const result=await dispatchDirectApi(req,env,origin,async r=>{
  const bytes=Buffer.from(await r.arrayBuffer());
  let status,headers,payload;
  const input={method:r.method,url:new URL(r.url).pathname,headers:Object.fromEntries(r.headers),socket:{remoteAddress:'127.0.0.1'},async *[Symbol.asyncIterator](){yield bytes;}};
  await app.listeners('request')[0](input,{setHeader(){},writeHead(s,h){status=s;headers=h;},end(v){payload=v;}});
  return new Response(payload,{status,headers});
 });
 const value=await result.json();
 assert.equal(result.status,status,path+' '+value.error);
 assert.equal(JSON.stringify(value).includes('internal-only'),false);
 return value;
}
const b64=v=>Buffer.from(v).toString('base64url');
async function envelope(purpose,fields={}){
 const {audience,challenge,publicKey}=await call('encryption-key');
 const header=b64(JSON.stringify({kid:publicKey.kid,alg:publicKey.alg,enc:'A256GCM'}));
 const cek=randomBytes(32),iv=randomBytes(12);
 const wrapped=publicEncrypt({key:publicKey,format:'jwk',oaepHash:'sha256'},cek);
 const cipher=createCipheriv('aes-256-gcm',cek,iv);
 cipher.setAAD(Buffer.from(header));
 const payload=JSON.stringify({audience,challenge,email,purpose,...fields});
 const data=Buffer.concat([cipher.update(payload),cipher.final()]);
 return {version:1,encryptedPayload:[header,b64(wrapped),b64(iv),b64(data),b64(cipher.getAuthTag())].join('.')};
}
assert.deepEqual(await call('options'),{registrationAvailable:true,recoveryAvailable:true});
const signup=await envelope('register',{password});
assert.deepEqual(await call('register',signup,202),{status:'verification_required'});
await call('register',signup,400);
assert.equal(paths.filter(p=>p==='signup').length,1);
await call('register',{email,password},400);
await call('request-recovery',await envelope('resend-confirmation'),400);
await call('resend-confirmation',await envelope('resend-confirmation'),202);
for(const code of ['12345','12345678901','123abc'])await call('verify-email',await envelope('verify-email',{code}),400);
assert.equal(paths.includes('verify'),false);
assert.deepEqual(await call('verify-email',await envelope('verify-email',{code:'00112233'})),{status:'verified'});
assert.deepEqual(await call('request-recovery',await envelope('request-recovery'),202),{status:'recovery_requested'});
assert.equal((await call('reset-password',await envelope('reset-password',{code:'111111',password}),400)).error,'RECOVERY_FAILED');
assert.deepEqual(await call('reset-password',await envelope('reset-password',{code:'012345',password})),{status:'password_updated',globalSignOutConfirmed:true});
assert.equal(paths.filter(p=>p==='logout').length,3);
console.log('Encrypted signup, resend, confirmation, recovery, reset, malformed inputs, purpose and replay checks passed.');
