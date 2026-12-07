import test from 'node:test';
import assert from 'node:assert/strict';
import {createSupabaseHttp} from '../src/http/supabase-http.ts';
const config={url:'https://example.supabase.co',publishableKey:'sb_publishable_test'};
test('forwards only server-selected Auth/RPC with caller identity, no shared caching or redirects',async()=>{
 const calls:{url:string,init?:RequestInit}[]=[];
 const transport=createSupabaseHttp(config,async(input,init)=>{calls.push({url:String(input),init});return Response.json({ok:true});});
 await transport('/auth/v1/user','caller-token',undefined,'GET');
 await transport('/rest/v1/rpc/tw_c2_session','caller-token',{},'POST');
 await transport('/auth/v1/token?grant_type=password',undefined,{email:'test@example.invalid'},'POST');
 assert.equal(calls.length,3);
 for(const call of calls){assert.equal(new URL(call.url).origin,config.url);assert.equal(call.init?.cache,'no-store');assert.equal(call.init?.redirect,'manual');assert.equal(new Headers(call.init?.headers).get('apikey'),config.publishableKey);}
 assert.equal(new Headers(calls[0].init?.headers).get('authorization'),'Bearer caller-token');
 assert.equal(new Headers(calls[2].init?.headers).has('authorization'),false);
 assert.equal(calls[1].init?.body,'{}');
});
test('rejects unrelated routes, origin escape and unauthorized methods before network',async()=>{
 let count=0;const transport=createSupabaseHttp(config,async()=>{count++;return Response.json({});});
 for(const path of ['//other.invalid','/rest/v1/private_table','/rest/v1/rpc/other_project','/rest/v1/rpc/tw_x?extra=1','/auth/v1/admin/users'])await assert.rejects(transport(path,'token',{},'POST'));
 await assert.rejects(transport('/auth/v1/user','token',{},'POST'));
 assert.equal(count,0);
});
test('rejects privileged keys and non-origin URLs; permits legacy anon key',()=>{
 const jwt=(role:string)=>'header.'+Buffer.from(JSON.stringify({role})).toString('base64url')+'.signature';
 for(const key of ['sb_secret_test',jwt('service_role'),'arbitrary'])assert.throws(()=>createSupabaseHttp({...config,publishableKey:key}));
 assert.doesNotThrow(()=>createSupabaseHttp({...config,publishableKey:jwt('anon')}));
 for(const url of ['https://example.supabase.co/path','https://user:secret@example.supabase.co','http://example.supabase.co','https://example.supabase.co?q=x'])assert.throws(()=>createSupabaseHttp({...config,url}));
});
test('transport failures are not automatically retried',async()=>{
 let count=0;const transport=createSupabaseHttp(config,async()=>{count++;throw Error('network failure');});
 await assert.rejects(transport('/rest/v1/rpc/tw_c2_create_org','token',{},'POST'));assert.equal(count,1);
});

test('manual transport refuses redirect responses without following or returning them',async()=>{
 for(const status of [300,301,302,303,304,307,308]){
  let calls=0;
  const transport=createSupabaseHttp(config,async(_input,init)=>{
   calls++;assert.equal(init?.redirect,'manual');
   return new Response(null,{status,headers:{location:'https://untrusted.invalid/'}});
  });
  await assert.rejects(transport('/rest/v1/rpc/tw_c2_version',undefined,{},'POST'),/Unexpected Supabase redirect/);
  assert.equal(calls,1);
 }
});
