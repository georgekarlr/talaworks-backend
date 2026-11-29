import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import type { AddressInfo } from 'node:net';
import { createApp } from '../src/http/app.ts';
const token='test-token-which-is-long-enough';
const group='11111111-1111-4111-8111-111111111111';
const org='22222222-2222-4222-8222-222222222222';
test('online API fails closed and forwards verified user token, not caller identity',async()=>{
 const calls:{url:string,init?:RequestInit}[]=[];
 const fake:typeof fetch=async(input,init)=>{
  const url=String(input); calls.push({url,init});
  if(url.endsWith('/auth/v1/user')) return new Response(JSON.stringify({id:org,email:'test@example.org',email_confirmed_at:'2026-11-01',is_anonymous:false}),{status:200});
  if(url.endsWith('/rpc/tw_online_version')) return new Response(JSON.stringify('1'));
  if(url.endsWith('/rpc/tw_create_group')) return new Response(JSON.stringify({id:group,name:'Test'}));
  return new Response(JSON.stringify([]));
 };
 const app=createApp({url:'https://example.org',publishableKey:'sb_publishable_test',allowedOrigin:'https://app.example.org'},fake);
 app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port;
 try {
  assert.equal((await fetch(base+'/ready')).status,200);
  assert.equal((await fetch(base+'/api/v1/groups?orgId='+org)).status,401);
  const r=await fetch(base+'/api/v1/groups',{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify({organizationId:org,name:'Test',ownerId:group,shared:true})});
  assert.equal(r.status,201);
  const rpc=calls.at(-1)!;
  assert.equal((rpc.init!.headers as Record<string,string>).authorization,'Bearer '+token);
  assert.deepEqual(JSON.parse(String(rpc.init!.body)),{p_org:org,p_name:'Test',p_description:'',p_shared:true});
  assert.equal((await fetch(base+'/api/v1/groups?orgId=invalid',{headers:{authorization:'Bearer '+token}})).status,400);
  assert.equal((await fetch(base+'/api/v1/submission/actions',{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify({submissionId:group,action:'delete_everything',revision:0})})).status,400);
  assert.equal((await fetch(base+'/api/v1/groups',{headers:{authorization:'Bearer '+token,origin:'https://other.example.org'}})).status,403);
 } finally {await new Promise<void>((resolve,reject)=>app.close(e=>e?reject(e):resolve()));}
});
test('rejects privileged provider keys',()=>{assert.throws(()=>createApp({url:'https://example.org',publishableKey:'sb_secret_test'}));});
