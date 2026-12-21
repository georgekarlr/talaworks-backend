import test from 'node:test';
import assert from 'node:assert/strict';
import {normalizeIdentityPost,MAX_IDENTITY_BODY} from '../src/workers/json-request.ts';
const url='https://talaworks-api.ceintelly.com/api/v1/auth/sign-in';
const make=(body:string,headers:Record<string,string>={})=>new Request(url,{method:'POST',headers:{'content-type':'application/json',...headers},body});
test('edge-decoded chunked JSON is bounded and forwarded without framing or unrelated headers',async()=>{
 const original=make('{}',{'transfer-encoding':'chunked','x-talaworks-operator-proof':'fixture','cookie':'fixture','origin':'https://talaworks.ceintelly.com','x-talaworks-contract':'v1'});
 const result=await normalizeIdentityPost(original);
 assert.ok('request' in result);
 assert.equal(await result.request.text(),'{}');
 assert.equal(result.request.headers.get('content-length'),'2');
 for(const name of ['transfer-encoding','cookie','x-talaworks-operator-proof'])assert.equal(result.request.headers.has(name),false);
 assert.equal(result.request.headers.get('x-talaworks-contract'),'v1');
});
test('declared and streamed size, conflicting framing and MIME checks fail closed',async()=>{
 for(const [body,headers,status] of [
  ['{}',{'content-length':'3'},400],
  ['{}',{'transfer-encoding':'chunked','content-length':'2'},400],
  ['{}',{'transfer-encoding':'gzip'},400],
  ['{}',{'content-encoding':'gzip'},400],
  ['{}',{'expect':'100-continue'},400],
  ['{}',{'content-type':'application/jsonx'},415],
  ['{}',{'content-length':String(MAX_IDENTITY_BODY+1)},413],
  ['x'.repeat(MAX_IDENTITY_BODY+1),{},413],
 ] as [string,Record<string,string>,number][]){
  const result=await normalizeIdentityPost(make(body,headers));
  assert.ok('status' in result);assert.equal(result.status,status);
 }
 const max=await normalizeIdentityPost(make('x'.repeat(MAX_IDENTITY_BODY)));
 assert.ok('request' in max);assert.equal((await max.request.arrayBuffer()).byteLength,MAX_IDENTITY_BODY);
});
