import test from 'node:test';
import assert from 'node:assert/strict';
import {generateKeyPairSync} from 'node:crypto';
import {compactDecrypt,importPKCS8} from 'jose';
import {verifyOrganization} from '../scripts/verify-live-organization.mjs';

const ownerId='10000000-0000-4000-8000-000000000001',memberId='10000000-0000-4000-8000-000000000002',oid='10000000-0000-4000-8000-000000000003',iid='10000000-0000-4000-8000-000000000004',sid='10000000-0000-4000-8000-000000000005';
const ownerToken='synthetic-owner-session-token',memberToken='synthetic-member-session-token',proof='a'.repeat(64),label='TalaWorks acceptance synthetic fixture';
const keys=generateKeyPairSync('rsa',{modulusLength:3072});
const publicKey={...keys.publicKey.export({format:'jwk'}),kid:'fixture'};
const decryptionKey=await importPKCS8(keys.privateKey.export({type:'pkcs8',format:'pem'}).toString(),'RSA-OAEP-256');
function input(){return {retainTestOrganization:true,proof,owner:{email:'owner@example.invalid',password:'owner synthetic secret'},member:{email:'member@example.invalid',password:'member synthetic secret'}};}
function fixture(mode='normal'){
 let created=false,invited=false,joined=false,revoked=false,challenge=0,logouts=0;
 const calls:string[]=[],pauses:number[]=[];
 function reply(body:unknown,status=200){return Response.json(body,{status,headers:{'cache-control':'no-store'}});}
 function projection(actor:string){
  const roster=[{principalId:ownerId,organizationId:oid,status:'active',orgGrants:{isOrgOwner:true}},...(joined?[{principalId:memberId,organizationId:oid,status:revoked?'revoked':'active',orgGrants:{isOrgOwner:false}}]:[])];
  return {organizationId:oid,displayName:label,status:'active',ownerPrincipalId:ownerId,retentionFloor:{},memberships:actor===ownerId?roster:roster.filter(x=>x.principalId===actor)};
 }
 const fetcher=async(url:string,init:RequestInit)=>{
  const u=new URL(url),path=u.pathname.replace('/api/v1',''),method=init.method;
  assert.equal(u.origin,'https://talaworks-api.ceintelly.com');assert.equal(u.search,'');assert.equal(init.redirect,'error');
  const headers=new Headers(init.headers);calls.push(method+' '+path);
  if(!headers.has('x-talaworks-operator-proof'))return reply({},503);
  assert.equal(headers.get('x-talaworks-operator-proof'),proof);
  const token=headers.get('authorization')?.slice(7),actor=token===ownerToken?ownerId:token===memberToken?memberId:undefined;
  const body=init.body?JSON.parse(String(init.body)):undefined;
  if(path==='/auth/encryption-key'){challenge++;return reply({version:1,audience:'talaworks:auth:v1',challenge:sid,expiresAt:'2099-01-01T00:00:00Z',publicKey});}
  if(path==='/auth/sign-in'){
   assert.equal(body.version,1);
   const decrypted=await compactDecrypt(body.encryptedPayload,decryptionKey);
   const b=JSON.parse(new TextDecoder().decode(decrypted.plaintext)),isOwner=b.email==='owner@example.invalid',id=isOwner?ownerId:memberId;
   assert.equal(b.password,isOwner?'owner synthetic secret':'member synthetic secret');assert.equal(b.purpose,'sign-in');assert.equal(b.challenge,sid);
   return reply({accessToken:isOwner?ownerToken:memberToken,user:{id,email:b.email},principal:{principalId:id},session:{principalId:id,sessionId:sid}});
  }
  assert.ok(actor);
  if(path==='/auth/sign-out'){logouts++;return reply({status:'signed_out'});}
  if(path==='/organizations'&&method==='GET'){
   if(!created&&mode==='existing')return reply([{organizationId:oid}]);
   return reply(created&&(actor===ownerId||joined&&!revoked)?[projection(actor)]:[]);
  }
  if(path==='/organizations'&&method==='POST'){assert.equal(actor,ownerId);assert.deepEqual(body,{name:label});created=true;return reply(projection(actor),201);}
  if(path==='/organizations/'+oid&&method==='GET'){
   if(actor===memberId&&(!joined||revoked))return reply({},403);
   if(actor===memberId&&mode==='badMemberPermissions')return reply({organization:projection(actor),permissions:{isActiveOwner:true}});
   const owns=actor===ownerId;
   return reply({organization:projection(actor),permissions:{isActiveOwner:owns,canManageOrgSettings:owns,canManageDirectory:owns,canManageRetentionFloor:owns,canCreateGroups:owns}});
  }
  if(path==='/organizations/'+oid+'/invitations'){assert.equal(actor,ownerId);assert.deepEqual(body,{email:'member@example.invalid',createGroups:false});invited=true;return reply({invitationId:iid,status:'pending'},201);}
  if(path==='/invitations'&&method==='GET'){assert.equal(actor,memberId);assert.ok(invited);return reply([{invitationId:iid,organizationId:oid,organizationName:label,expiresAt:'2099-01-01T00:00:00Z'}]);}
  if(path==='/invitations/'+iid+'/accept'){
   assert.deepEqual(body,{});if(actor===ownerId)return reply({},403);joined=true;return reply(projection(actor));
  }
  if(path==='/organizations/'+oid+'/members/'+memberId&&method==='DELETE'){
   assert.equal(body,undefined);if(actor===memberId)return reply({},403);revoked=true;return reply(projection(actor));
  }
  throw Error('Unexpected fixture call');
 };
 return {fetcher,pause:async(ms:number)=>{pauses.push(ms);},makeLabel:()=>label,calls,pauses,state:()=>({created,invited,joined,revoked,challenge,logouts})};
}
test('live organization verifier runs isolated two-account workflow and preserves cleanup capacity',async()=>{
 const f=fixture(),i=input(),result=await verifyOrganization(i,f);
 assert.equal(result.accepted,true);assert.equal(result.checks.revokedMemberDenied,403);
 assert.equal(result.checks.wrongRecipientDenied,403);assert.equal(result.checks.memberOwnerCommandDenied,403);
 assert.deepEqual(f.state(),{created:true,invited:true,joined:true,revoked:true,challenge:2,logouts:2});
 assert.deepEqual(f.pauses,[65000]);assert.equal(i.owner.password,'');assert.equal(i.member.password,'');assert.equal(i.proof,'');
 assert.deepEqual(result.fixture,{label,organizationRetained:true,membershipRevoked:true});
 assert.ok(!JSON.stringify(result).includes(ownerToken));assert.ok(!JSON.stringify(result).includes(proof));
});
test('live organization verifier refuses existing organizations before any fixture write',async()=>{
 const f=fixture('existing'),result=await verifyOrganization(input(),f);
 assert.equal(result.accepted,false);assert.equal(result.stage,'ownerEmpty');assert.equal(f.state().created,false);assert.equal(f.state().logouts,2);
 assert.ok(!f.calls.includes('POST /organizations'));
});
test('live organization verifier revokes test membership and signs out both accounts after failed assertion',async()=>{
 const f=fixture('badMemberPermissions'),result=await verifyOrganization(input(),f);
 assert.equal(result.accepted,false);assert.equal(result.stage,'memberDetail');assert.equal(result.cleanup.revoke,200);
 assert.equal(f.state().revoked,true);assert.equal(f.state().logouts,2);
});
test('live organization verifier requires retention consent and distinct account emails',async()=>{
 for(const i of [{...input(),retainTestOrganization:false},{...input(),member:input().owner}]){
  const f=fixture(),result=await verifyOrganization(i,f);assert.equal(result.accepted,false);assert.equal(f.calls.length,0);
 }
});
