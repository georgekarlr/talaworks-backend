import {test} from 'node:test';
import assert from 'node:assert/strict';
import {redeemBridgeHandoff, type VerifiedHandoff} from '../src/domain/bridge-handoff.ts';

const scope={issuer:'https://issuer.invalid',tenant:'t1',audience:'tala',integrationId:'i',organizationId:'o',groupId:'g'};
const proof={...scope,subject:'s',nonce:'unique',issuedAtMs:1,expiresAtMs:10};
const grant={principalId:'p',organizationId:'o',groupId:'g'};
test('failed verification, scope changes, premature and expired tickets never reach redemption',async()=>{
  let calls=0;
  for(const item of [null,...Object.keys(scope).map(k=>({...proof,[k]:'other'})),
      {...proof,issuedAtMs:6},{...proof,expiresAtMs:5},{...proof,nonce:''},{...proof,subject:''}]){
    assert.equal(await redeemBridgeHandoff('ticket',scope,{now:()=>5,verify:async()=>item,
      consumeOnce:async()=>{calls++;return grant;}}),null);
  }
  assert.equal(calls,0);
});
test('only one racing handoff succeeds and no extra claims reach the grant decision',async()=>{
  const consumed=new Set<string>();
  const deps={now:()=>5,verify:async()=>({...proof,email:'untrusted@example.invalid'}),
    consumeOnce:async(p:VerifiedHandoff)=>{
      assert.deepEqual(p,proof);
      if(consumed.has(p.nonce))return null;
      consumed.add(p.nonce);
      return grant;
    }};
  const redeem=()=>redeemBridgeHandoff('ticket',scope,deps);
  assert.deepEqual(await Promise.all([redeem(),redeem()]),[grant,null]);
});
test('revoked or foreign grants cannot establish access',async()=>{
  for(const result of [null,{...grant,groupId:'other'},{...grant,organizationId:'elsewhere'}]){
    assert.equal(await redeemBridgeHandoff('ticket',scope,{now:()=>5,verify:async()=>proof,consumeOnce:async()=>result}),null);
  }
});
