import test from 'node:test';
import assert from 'node:assert/strict';
import {createB2Access,createB2InspectionAccess} from '../src/storage/b2-private-store.ts';
import {createGateway} from '../src/http/gateway.ts';
import {nativeSession} from './fixtures/native-session.ts';

const config={destinationId:'20000000-0000-4000-8000-000000000001',bucketId:'fixture',prefix:'fixture/',keyId:'fixture',applicationKey:'synthetic'};
const inventory=['listFiles','listBuckets'];
const reader=[...inventory,'readFiles'];

function inspection(capabilities:string[],read:boolean){
 const http:typeof fetch=async (input,init)=>{
  assert.equal(init?.redirect,'manual');
  const method=new URL(String(input)).pathname.split('/').at(-1);
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:config.bucketId,bucketType:'allPrivate'}]});
  assert.equal(method,'b2_authorize_account');
  const allowed={capabilities,buckets:[{id:config.bucketId}],namePrefix:config.prefix+config.destinationId+'/'};
  return Response.json({accountId:'fixture',authorizationToken:'synthetic',apiInfo:{storageApi:{
   apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed
  }}});
 };
 const access=read?createB2InspectionAccess(config,http):createB2Access(config,http,false,false,false,true);
 return access.authorize(new AbortController().signal);
}

test('inventory and readback credentials have distinct scopes and neither accepts mutations',async()=>{
 await inspection(inventory,false);
 await inspection(reader,true);
 await assert.rejects(inspection(reader,false));
 await assert.rejects(inspection(inventory,true));
 for(const permission of ['writeFiles','deleteFiles']){
  await assert.rejects(inspection([...inventory,permission],false));
  await assert.rejects(inspection([...reader,permission],true));
 }
});

test('storage actor requires one active native identity and returns only the two actor IDs',async()=>{
 const principalId='fixture-owner',sessionId='fixture-session';
 const envelope=nativeSession(principalId,sessionId);
 const gateway=createGateway({url:'https://fixture.invalid',publishableKey:'sb_publishable_fixture'},async input=>{
  const path=new URL(String(input)).pathname;
  if(path==='/auth/v1/user')return Response.json({id:principalId,email:'owner@fixture.invalid',email_confirmed_at:'2026-01-01'});
  assert.equal(path,'/rest/v1/rpc/tw_c2_session');
  return Response.json(envelope);
 });
 const actor=()=>gateway.verifiedTransferActor('synthetic-fixture-access-token');
 assert.deepEqual(await actor(),{principalId,sessionId});
 const [identity]=envelope.identities;
 for(const patch of [{status:'revoked'},{issuer:'other'},{principalId:'other'},{identityId:'other'},{providerKind:'other'}]){
  envelope.identities=[{...identity,...patch}];
  await assert.rejects(actor(),{status:503});
 }
 envelope.identities=[identity,identity];
 await assert.rejects(actor(),{status:503});
 envelope.identities=[identity];
 envelope.principal.accountState='disabled';
 await assert.rejects(actor(),{status:503});
});
