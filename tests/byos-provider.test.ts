import test from 'node:test';
import assert from 'node:assert/strict';
import {inspectByosConnection,prepareByosAdapters} from '../src/storage/byos-private-store.ts';
import {byosFingerprint} from '../src/storage/byos-binding.ts';
const input={destinationId:'10000000-0000-4000-8000-000000000001',accountId:'account',bucketId:'bucket',prefix:'fixture/',transfer:{keyId:'transfer',applicationKey:'a'.repeat(32)},cleanup:{keyId:'cleanup',applicationKey:'b'.repeat(32)}};
function fixture(kind:string){
 const calls:string[]=[];
 const http:typeof fetch=async(url,init)=>{
  const u=new URL(String(url)),method=u.pathname.split('/').at(-1)!;calls.push(method);assert.equal(init?.redirect,'manual');
  if(method==='b2_authorize_account'){
   const key=Buffer.from(new Headers(init?.headers).get('Authorization')!.slice(6),'base64').toString().split(':')[0];
   const transfer=key==='transfer';
   return Response.json({accountId:kind==='wrong_account'&&!transfer?'other':'account',authorizationToken:key+'-token',apiInfo:{storageApi:{apiUrl:'https://api001.backblazeb2.com',downloadUrl:'https://f001.backblazeb2.com',allowed:{buckets:[{id:'bucket'}],namePrefix:kind==='wrong_prefix'&&!transfer?'wrong/':'fixture/'+input.destinationId+'/',capabilities:transfer?['listBuckets','readFiles','writeFiles']:['listBuckets','listFiles','deleteFiles',...(kind==='broad_cleanup'?['writeFiles']:[])]}}}});
  }
  if(method==='b2_list_buckets')return Response.json({buckets:[{bucketId:'bucket',bucketType:kind==='public'?'allPublic':'allPrivate'}]});
  throw Error('Object operation forbidden in preflight');
 };
 return {http,calls};
}
test('BYOS scope verification uses both credentials and no object operations',async()=>{
 const f=fixture('good'),s=new AbortController().signal;
 const result=await inspectByosConnection(input,s,f.http);
 assert.deepEqual(result,{destinationId:input.destinationId,provider:'b2_native_v4',fingerprint:byosFingerprint(input),status:'scope_verified'});
 assert.deepEqual(f.calls,['b2_authorize_account','b2_list_buckets','b2_authorize_account','b2_list_buckets']);
 for(const kind of ['wrong_account','wrong_prefix','broad_cleanup','public']){
  const bad=fixture(kind);await assert.rejects(inspectByosConnection(input,s,bad.http),/BYOS_SCOPE_UNAVAILABLE/);
 }
});
test('changed namespace fails before any provider requests',async()=>{
 const f=fixture('good');
 await assert.rejects(prepareByosAdapters({...input,bucketId:'other'},byosFingerprint(input),new AbortController().signal,f.http),/BYOS_BINDING_MISMATCH/);
 assert.equal(f.calls.length,0);
});
