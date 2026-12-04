import test from 'node:test';
import assert from 'node:assert/strict';
import {machineClaimsAccepted,createAttachmentIdentityProbe} from '../src/storage/attachment-http-identity.ts';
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
