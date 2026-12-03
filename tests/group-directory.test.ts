import test from 'node:test';
import assert from 'node:assert/strict';
import {createApp} from '../src/http/app.ts';
import {once} from 'node:events';
import type {AddressInfo} from 'node:net';
const org='11111111-1111-4111-8111-111111111111',group='22222222-2222-4222-8222-222222222222',target='33333333-3333-4333-8333-333333333333',key='44444444-4444-4444-8444-444444444444',token='test-access-token-for-directory';
const route='/api/v1/organizations/'+org+'/group-directory';
test('group directory disabled by default and older full group endpoints remain unavailable',async()=>{
 const fake:typeof fetch=async input=>String(input).endsWith('/auth/v1/user')?Response.json({id:target,email:'test@example.invalid',email_confirmed_at:'2026-01-01'}):Response.json({}, {status:404});
 const app=createApp({url:'https://example.invalid',publishableKey:'sb_publishable_test'},fake);app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port,headers={authorization:'Bearer '+token};
 try{
  assert.equal((await fetch(base+route,{headers})).status,503);
  assert.equal((await fetch(base+'/api/v1/groups',{headers})).status,503);
  assert.equal((await (await fetch(base+'/api/v1/capabilities',{headers})).json()).capabilities.groupDirectory,false);
 }finally{await new Promise<void>(r=>app.close(()=>r()));}
});
test('scoped group routes validate typed inputs, preserve user bearer, and forward provider denials',async()=>{
 const calls:Array<{name:string;body:any}>=[];
 const fake:typeof fetch=async(input,init)=>{
  assert.equal(new Headers(init?.headers).get('authorization'),'Bearer '+token);
  const url=String(input);
  if(url.endsWith('/auth/v1/user'))return Response.json({id:target,email:'test@example.invalid',email_confirmed_at:'2026-01-01'});
  const name=url.split('/').at(-1)!,body=JSON.parse(String(init?.body));calls.push({name,body});
  if(name.endsWith('_command')&&body.p_revision===2)return Response.json({code:'40001'},{status:400});
  if(name.endsWith('_detail')&&body.p_group===target)return Response.json({code:'42501'},{status:403});
  return Response.json({test:true});
 };
 const app=createApp({url:'https://example.invalid',publishableKey:'sb_publishable_test',groupDirectoryEnabled:true},fake);app.listen(0,'127.0.0.1');await once(app,'listening');
 const base='http://127.0.0.1:'+(app.address() as AddressInfo).port,headers={authorization:'Bearer '+token,'content-type':'application/json'};
 const post=(p:string,b:unknown)=>fetch(base+p,{method:'POST',headers,body:JSON.stringify(b)});
 try{
  assert.equal((await fetch(base+route)).status,401);
  assert.equal((await fetch(base+route,{headers})).status,200);
  assert.equal((await post(route,{displayName:'  New group ',idempotencyKey:key})).status,201);
  assert.equal((await post(route,{displayName:'New group',idempotencyKey:key,ownerId:target})).status,400);
  assert.equal((await fetch(base+route+'/'+group,{headers})).status,200);
  assert.equal((await fetch(base+route+'/'+target,{headers})).status,403);
  const command={command:'assign_role',expectedRevision:1,targetPrincipalId:target,preset:'Viewer'};
  assert.equal((await post(route+'/'+group+'/commands',command)).status,200);
  assert.equal((await post(route+'/'+group+'/commands',{...command,expectedRevision:2})).status,409);
  assert.equal((await post(route+'/'+group+'/commands',{...command,preset:'Owner'})).status,400);
  assert.equal((await post(route+'/'+group+'/commands',{...command,grants:{manageMembers:true}})).status,400);
  assert.equal((await post(route+'/'+group+'/commands',{command:'revoke_role',expectedRevision:1,targetPrincipalId:target})).status,200);
  assert.equal((await post(route+'/'+group+'/commands',{command:'transfer_owner',expectedRevision:1,targetPrincipalId:target})).status,200);
  assert.deepEqual(calls[0],{name:'tw_c3_group_directory_list',body:{p_org:org}});
  assert.deepEqual(calls[1],{name:'tw_c3_group_directory_create',body:{p_org:org,p_name:'New group',p_key:key}});
  assert.deepEqual(calls[4],{name:'tw_c3_group_directory_command',body:{p_org:org,p_group:group,p_revision:1,p_command:'assign_role',p_target:target,p_preset:'Viewer'}});
  assert.equal(calls.length,8);
 }finally{await new Promise<void>(r=>app.close(()=>r()));}
});
