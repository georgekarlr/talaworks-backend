import test from 'node:test';
import assert from 'node:assert/strict';
import {API_ORIGIN,dispatchDirectApi} from '../src/workers/direct-api-policy.ts';
const frontend='https://talaworks.ceintelly.com';
const proof='a'.repeat(64);
const op='/api/v1/_operator/worker-check';
const sign='/api/v1/auth/sign-in';
const challenge='/api/v1/auth/encryption-key';
const options='/api/v1/auth/options';
const ip='192.0.2.1';
const request=(path:string,init:RequestInit={},origin=API_ORIGIN)=>new Request(origin+path,init);
function fixture(result=true){
 const calls:Request[]=[];const keys:string[]=[];
 const dispatch=async(r:Request)=>{calls.push(r);return Response.json({secret:'never returned by probe'});};
 const binding={limit:async({key}:{key:string})=>{keys.push(key);return {success:result};}};
 return {calls,keys,dispatch,binding};
}
test('direct public routes default off and other hosts never forward',async()=>{
 const f=fixture();
 for(const env of [{},{TALAWORKS_WORKER_PROBE_REVIEWED:'true'}]){
  assert.equal((await dispatchDirectApi(request(options),env,frontend,f.dispatch)).status,503);
 }
 assert.equal((await dispatchDirectApi(request(options,{},'https://worker.invalid'),{TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true'},frontend,f.dispatch)).status,503);
 assert.equal(f.calls.length,0);
});
test('separate activation gates cannot overlap',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_PROBE_REVIEWED:'true'};
 assert.equal((await dispatchDirectApi(request(options),env,frontend,f.dispatch)).status,503);
 assert.equal(f.calls.length,0);
});
test('auth limiter fails closed and uses a shared edge-client bucket',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true'};
 const post={method:'POST',headers:{'cf-connecting-ip':ip,origin:frontend,'content-type':'application/json'},body:'{}'};
 assert.equal((await dispatchDirectApi(request(sign,post),env,frontend,f.dispatch)).status,503);
 const enabled={...env,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 assert.equal((await dispatchDirectApi(request(sign,{method:'POST',headers:{'x-forwarded-for':ip}}),enabled,frontend,f.dispatch)).status,503);
 assert.equal(f.calls.length,0);
 assert.equal((await dispatchDirectApi(request(sign,post),enabled,frontend,f.dispatch)).status,200);
 assert.equal((await dispatchDirectApi(request(challenge,{headers:{'cf-connecting-ip':ip}}),enabled,frontend,f.dispatch)).status,200);
 assert.deepEqual(f.keys,['auth:'+ip,'auth:'+ip]);assert.equal(f.calls.length,2);
});
test('native denial returns noncacheable CORS 429 and exceptions fail closed',async()=>{
 const f=fixture(false),env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const req=()=>request(sign,{method:'POST',headers:{origin:frontend,'cf-connecting-ip':ip}});
 const denied=await dispatchDirectApi(req(),env,frontend,f.dispatch);
 assert.equal(denied.status,429);assert.equal(denied.headers.get('cache-control'),'no-store');assert.equal(denied.headers.get('access-control-allow-origin'),frontend);
 assert.equal((await dispatchDirectApi(req(),{...env,TALAWORKS_AUTH_RATE_LIMITER:{limit:async()=>{throw Error('fixture');}}},frontend,f.dispatch)).status,503);
 assert.equal(f.calls.length,0);
});
test('exact CORS preflight, route and method restrictions',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true'};
 const preflight=(origin:string,headers:string)=>request(sign,{method:'OPTIONS',headers:{origin,'access-control-request-method':'POST','access-control-request-headers':headers}});
 assert.equal((await dispatchDirectApi(preflight(frontend,'content-type,x-talaworks-contract'),env,frontend,f.dispatch)).status,204);
 assert.equal((await dispatchDirectApi(preflight('https://other.invalid','content-type'),env,frontend,f.dispatch)).status,403);
 assert.equal((await dispatchDirectApi(preflight(frontend,'x-talaworks-operator-proof'),env,frontend,f.dispatch)).status,403);
 assert.equal((await dispatchDirectApi(request(sign),env,frontend,f.dispatch)).status,405);
 assert.equal((await dispatchDirectApi(request(options+'?a=1'),env,frontend,f.dispatch)).status,400);
 assert.equal((await dispatchDirectApi(request('/api/v1/organizations'),env,frontend,f.dispatch)).status,503);
 assert.equal(f.calls.length,0);
});
test('probe requires independent proof and native rate limit; returns only statuses',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:proof,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const probe=(p:string)=>request(op,{method:'POST',headers:{'x-talaworks-operator-proof':p,'cf-connecting-ip':ip}});
 assert.equal((await dispatchDirectApi(probe('b'.repeat(64)),env,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(probe(proof),{...env,TALAWORKS_AUTH_RATE_LIMITER:undefined},frontend,f.dispatch)).status,503);
 assert.equal(f.calls.length,0);
 const r=await dispatchDirectApi(probe(proof),env,frontend,f.dispatch,path=>f.dispatch(request(path)));
 assert.equal(r.status,200);assert.deepEqual(await r.json(),{ready:true,checks:{health:200,readiness:200,options:200,challenge:200}});
 assert.deepEqual(f.keys,['operator:'+ip]);
 assert.deepEqual(f.calls.map(x=>new URL(x.url).pathname),['/health','/ready',options,challenge]);
 for(const x of f.calls)assert.equal(x.headers.has('x-talaworks-operator-proof'),false);
});
test('failed readiness stops before challenge',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:proof,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const paths:string[]=[];
 const r=await dispatchDirectApi(request(op,{method:'POST',headers:{'x-talaworks-operator-proof':proof,'cf-connecting-ip':ip}}),env,frontend,f.dispatch,async path=>{paths.push(path);return Response.json({}, {status:paths.length===1?200:503});});
 assert.equal(r.status,503);assert.deepEqual(await r.json(),{ready:false,checks:{health:200,readiness:503}});assert.deepEqual(paths,['/health','/ready']);
});

test('authenticated probe accepts an explicitly empty POST stream, rejects nonempty payloads, and distinguishes unavailable limiter',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:proof,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const make=(body?:string)=>request(op,{method:'POST',headers:{'x-talaworks-operator-proof':proof,'cf-connecting-ip':ip},...(body===undefined?{}:{body})});
 const empty=await dispatchDirectApi(make(''),env,frontend,f.dispatch,path=>f.dispatch(request(path)));
 assert.equal(empty.status,200);
 f.calls.length=0;
 const nonempty=await dispatchDirectApi(make('x'),env,frontend,f.dispatch);
 assert.equal(nonempty.status,503);assert.deepEqual(await nonempty.json(),{ready:false,checks:{requestBody:400}});
 const blocked=await dispatchDirectApi(make(),{...env,TALAWORKS_AUTH_RATE_LIMITER:undefined},frontend,f.dispatch);
 assert.equal(blocked.status,503);assert.deepEqual(await blocked.json(),{ready:false,checks:{rateLimiter:503}});
 assert.equal(f.calls.length,0);
});
test('authenticated probe reports dispatch failure without leaking provider details',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PROBE_REVIEWED:'true',TALAWORKS_API_PROBE_SECRET:proof,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const r=await dispatchDirectApi(request(op,{method:'POST',headers:{'x-talaworks-operator-proof':proof,'cf-connecting-ip':ip}}),env,frontend,f.dispatch,async()=>{throw Error('private fixture');});
 assert.equal(r.status,503);assert.deepEqual(await r.json(),{ready:false,checks:{health:503}});
});

test('acceptance is CLI-only, time-bounded, proof-gated and strips proof before dispatch',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'true',TALAWORKS_WORKER_ACCEPTANCE_UNTIL:new Date(Date.now()+600000).toISOString().replace(/\.\d{3}Z$/,'Z'),TALAWORKS_API_PROBE_SECRET:proof,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const hdr={'x-talaworks-operator-proof':proof,'cf-connecting-ip':ip};
 const get=(path:string,headers:Record<string,string>=hdr)=>request(path,{headers});
 for(const e of [{...env,TALAWORKS_WORKER_ACCEPTANCE_UNTIL:undefined},{...env,TALAWORKS_WORKER_ACCEPTANCE_UNTIL:'2000-01-01T00:00:00Z'},{...env,TALAWORKS_WORKER_ACCEPTANCE_UNTIL:new Date(Date.now()+3600000).toISOString().replace(/\.\d{3}Z$/,'Z')},{...env,TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true'},{...env,TALAWORKS_WORKER_PROBE_REVIEWED:'true'}]){
  assert.equal((await dispatchDirectApi(get(challenge),e,frontend,f.dispatch)).status,503);
 }
 for(const req of [get(challenge,{'cf-connecting-ip':ip}),get(challenge,{...hdr,'x-talaworks-operator-proof':'b'.repeat(64)}),get(challenge,{...hdr,origin:frontend}),get(options),get('/api/v1/organizations'),get('/ready'),request(sign,{method:'OPTIONS',headers:hdr})]){
  assert.equal((await dispatchDirectApi(req,env,frontend,f.dispatch)).status,503);
 }
 assert.equal(f.calls.length,0);
 const res=await dispatchDirectApi(get(challenge),env,frontend,f.dispatch);
 assert.equal(res.status,200);
 assert.equal((await dispatchDirectApi(request(sign,{method:'POST',headers:{...hdr,'content-type':'application/json'},body:'{}'}),env,frontend,f.dispatch)).status,200);
 assert.equal(f.calls.length,2);
 for(const req of f.calls)assert.equal(req.headers.has('x-talaworks-operator-proof'),false);
 assert.deepEqual(f.keys,['acceptance:'+ip,'acceptance:'+ip]);
 assert.equal((await dispatchDirectApi(get('/api/v1/auth/session'),{...env,TALAWORKS_AUTH_RATE_LIMITER:undefined},frontend,f.dispatch)).status,503);
});

test('member revocation verifies empty DELETE streams before forwarding a bodyless request',async()=>{
 const f=fixture(),env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const path='/api/v1/organizations/10000000-0000-4000-8000-000000000001/members/10000000-0000-4000-8000-000000000002';
 const headers={'cf-connecting-ip':ip,origin:frontend,authorization:'Bearer fixture.token.value','x-talaworks-contract':'fixture','x-talaworks-operator-proof':proof};
 const remove=(body:BodyInit|null,extra:Record<string,string>={})=>request(path,{method:'DELETE',headers:{...headers,...extra},body});
 for(const req of [remove(new Uint8Array(0)),remove('',{'content-length':'0'})]){
  assert.ok(req.body);
  assert.equal((await dispatchDirectApi(req,env,frontend,f.dispatch)).status,200);
 }
 assert.deepEqual(f.keys,Array(2).fill('organization:'+ip));
 assert.equal(f.calls.length,2);
 for(const call of f.calls){
  assert.equal(call.method,'DELETE');
  assert.equal(call.url,API_ORIGIN+path);
  assert.equal(call.body,null);
  assert.deepEqual(Object.fromEntries(call.headers),{authorization:headers.authorization,origin:frontend,'x-talaworks-contract':'fixture'});
 }
 for(const req of [remove('x'),remove('x',{'content-length':'0'}),remove('',{'content-length':'1'}),remove(null,{'content-length':'1'}),remove('',{'transfer-encoding':'chunked'})]){
  assert.equal((await dispatchDirectApi(req,env,frontend,f.dispatch)).status,400);
 }
 assert.equal((await dispatchDirectApi(remove(''),{...env,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'false'},frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(remove('',{origin:'https://other.invalid'}),env,frontend,f.dispatch)).status,403);
 assert.equal((await dispatchDirectApi(remove(''),{...env,TALAWORKS_AUTH_RATE_LIMITER:fixture(false).binding},frontend,f.dispatch)).status,429);
 assert.equal(f.calls.length,2);
});

test('organization gate admits only existing C2 method and UUID combinations',async()=>{
 const f=fixture(),pub={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding},env={...pub,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true'};
 const oid='10000000-0000-4000-8000-000000000001',mid='10000000-0000-4000-8000-000000000002',org='/api/v1/organizations',inv='/api/v1/invitations';
 const hdr={'cf-connecting-ip':ip,origin:frontend,authorization:'Bearer fixture.token.value','x-talaworks-operator-proof':proof};
 const admitted=[[org,'GET'],[org,'POST'],[org+'/'+oid,'GET'],[inv,'GET'],[org+'/'+oid+'/invitations','POST'],[inv+'/'+mid+'/accept','POST'],[org+'/'+oid+'/members/'+mid,'DELETE']];
 const make=(path:string,method:string)=>request(path,{method,headers:{...hdr,...(method==='POST'?{'content-type':'application/json'}:{})},...(method==='POST'?{body:'{}'}:{})});
 for(const [path,method] of admitted)assert.equal((await dispatchDirectApi(make(path,method),pub,frontend,f.dispatch)).status,503);
 for(const [path,method] of [[org+'/'+oid,'PATCH'],[org+'/'+oid+'/invitations','GET'],[inv+'/'+mid+'/accept','GET']])assert.equal((await dispatchDirectApi(make(path,method),env,frontend,f.dispatch)).status,405);
 for(const path of [org+'/not-a-uuid',org+'/'+oid+'/transfer-ownership',org+'/'+oid+'/assign-multi-group',org+'/'+oid+'/group-directory',org+'/'+oid+'/members',inv+'/%2f/accept'])assert.equal((await dispatchDirectApi(make(path,'POST'),env,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(make(org+'?q=1','GET'),env,frontend,f.dispatch)).status,400);
 assert.equal((await dispatchDirectApi(request(org,{method:'OPTIONS',headers:{origin:frontend,'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type'}}),env,frontend,f.dispatch)).status,204);
 assert.equal((await dispatchDirectApi(request(org,{method:'OPTIONS',headers:{origin:frontend,'access-control-request-method':'PATCH'}}),env,frontend,f.dispatch)).status,403);
 assert.equal(f.calls.length,0);
 for(const [path,method] of admitted)assert.equal((await dispatchDirectApi(make(path,method),env,frontend,f.dispatch)).status,200);
 assert.equal(f.calls.length,7);
 assert.deepEqual(f.calls.map(r=>r.method),admitted.map(a=>a[1]));
 for(const r of f.calls){assert.equal(r.headers.has('x-talaworks-operator-proof'),false);assert.equal(r.headers.get('authorization'),hdr.authorization);assert.equal(r.headers.get('origin'),frontend);}
 assert.deepEqual(f.keys,Array(7).fill('organization:'+ip));
 const badDelete=request(org+'/'+oid+'/members/'+mid,{method:'DELETE',headers:hdr,body:'{}'});
 assert.equal((await dispatchDirectApi(badDelete,env,frontend,f.dispatch)).status,400);
});
test('protected organization acceptance is independently gated and never bypasses operator proof',async()=>{
 const f=fixture(),base={TALAWORKS_WORKER_ACCEPTANCE_REVIEWED:'true',TALAWORKS_WORKER_ACCEPTANCE_UNTIL:new Date(Date.now()+600000).toISOString().replace(/\.\d{3}Z$/,'Z'),TALAWORKS_API_PROBE_SECRET:proof,TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const env={...base,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true'},path='/api/v1/organizations';
 const hdr={'x-talaworks-operator-proof':proof,'cf-connecting-ip':ip};
 assert.equal((await dispatchDirectApi(request(path,{headers:hdr}),base,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(request(path,{headers:{'cf-connecting-ip':ip}}),env,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(request(path,{headers:{...hdr,origin:frontend}}),env,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(request(path,{headers:hdr}),env,frontend,f.dispatch)).status,200);
 assert.equal(f.calls.length,1);assert.equal(f.calls[0].headers.has('x-talaworks-operator-proof'),false);
});

test('C3 directory and intake paths depend on hierarchical review, exact methods and rate limiting',async()=>{
 const f=fixture(),pub={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const org={...pub,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true'},dir={...org,TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true'},full={...dir,TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true'};
 const id='10000000-0000-4000-8000-000000000001',root='/api/v1/organizations/'+id+'/group-directory',detail=root+'/'+id,intake=detail+'/intake-settings';
 const headers={origin:frontend,'cf-connecting-ip':ip,authorization:'Bearer fixture.token.value'};
 const make=(path:string,method='GET')=>request(path,{method,headers:{...headers,...(method==='POST'?{'content-type':'application/json'}:{})},...(method==='POST'?{body:'{}'}:{})});
 for(const env of [pub,org,{...pub,TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true'}])assert.equal((await dispatchDirectApi(make(root),env,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(make(intake),dir,frontend,f.dispatch)).status,503);
 for(const p of [root+'/bad',detail+'/publish-rules',detail+'/commands/extra','/api/v1/groups',detail+'/intake-control'])assert.equal((await dispatchDirectApi(make(p),full,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(make(detail,'POST'),full,frontend,f.dispatch)).status,405);
 assert.equal((await dispatchDirectApi(make(root+'?x=1'),full,frontend,f.dispatch)).status,400);
 assert.equal((await dispatchDirectApi(request(intake,{method:'OPTIONS',headers:{origin:frontend,'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type,x-talaworks-contract'}}),full,frontend,f.dispatch)).status,204);
 assert.equal(f.calls.length,0);
 for(const [path,method] of [[root,'GET'],[root,'POST'],[detail,'GET'],[detail+'/commands','POST'],[intake,'GET'],[intake,'POST']])assert.equal((await dispatchDirectApi(make(path,method),full,frontend,f.dispatch)).status,200);
 assert.equal(f.calls.length,6);assert.deepEqual(f.keys,Array(6).fill('group:'+ip));
 for(const req of f.calls){assert.equal(req.headers.get('authorization'),headers.authorization);assert.equal(req.headers.get('origin'),frontend);}
});

test('D1 data-only endpoints require dependent review gates and exact methods',async()=>{
 const f=fixture(),pub={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const c3={...pub,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true'};
 const data={...c3,TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true'},full={...data,TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true'};
 const id='10000000-0000-4000-8000-000000000001',org='/api/v1/organizations/'+id,group=org+'/group-directory/'+id,intake='/api/v1/data-intake/'+id+'/'+id,mine='/api/v1/data-submissions',sub=mine+'/'+id,staff=org+'/data-received/'+id+'/'+id;
 const headers={origin:frontend,'cf-connecting-ip':ip,authorization:'Bearer fixture.token.value'};
 const make=(path:string,method='GET')=>request(path,{method,headers:{...headers,...(method==='POST'?{'content-type':'application/json'}:{})},...(method==='POST'?{body:'{}'}:{})});
 const intakeOps=[[group+'/publish-rules','POST'],[intake+'/form','GET'],[intake+'/drafts','POST'],[mine,'GET'],[sub,'GET'],[sub+'/commands','POST']];
 const processingOps=[[group+'/intake-control','GET'],[group+'/intake-control','POST'],[org+'/data-received','GET'],[staff,'GET'],[staff+'/commands','POST'],[sub+'/history','GET']];
 for(const [path,method] of intakeOps)assert.equal((await dispatchDirectApi(make(path,method),c3,frontend,f.dispatch)).status,503);
 for(const [path,method] of processingOps)assert.equal((await dispatchDirectApi(make(path,method),data,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(make(mine),{...full,TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'false'},frontend,f.dispatch)).status,503);
 for(const p of [sub+'/attachments',group+'/publish-attachment-rules',staff+'/commands/extra',mine+'/bad','/api/v1/cases'])assert.equal((await dispatchDirectApi(make(p),full,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(make(staff,'POST'),full,frontend,f.dispatch)).status,405);
 assert.equal((await dispatchDirectApi(make(sub+'?q=1'),full,frontend,f.dispatch)).status,400);
 assert.equal((await dispatchDirectApi(request(staff+'/commands',{method:'OPTIONS',headers:{origin:frontend,'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type,x-talaworks-contract'}}),full,frontend,f.dispatch)).status,204);
 assert.equal(f.calls.length,0);
 for(const [path,method] of intakeOps)assert.equal((await dispatchDirectApi(make(path,method),data,frontend,f.dispatch)).status,200);
 for(const [path,method] of processingOps)assert.equal((await dispatchDirectApi(make(path,method),full,frontend,f.dispatch)).status,200);
 assert.equal(f.calls.length,12);assert.deepEqual(f.keys,Array(12).fill('data:'+ip));
 for(const req of f.calls){assert.equal(req.headers.get('authorization'),headers.authorization);assert.equal(req.headers.get('origin'),frontend);}
});

test('D2 planning is independently gated and excludes file transfer',async()=>{
 const f=fixture(),pub={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding},data={...pub,TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_WORKER_GROUP_DIRECTORY_REVIEWED:'true',TALAWORKS_WORKER_GROUP_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_INTAKE_REVIEWED:'true',TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'true'},full={...data,TALAWORKS_WORKER_ATTACHMENT_PLANNING_REVIEWED:'true'};
 const id='10000000-0000-4000-8000-000000000001',root='/api/v1/organizations/'+id+'/group-directory/'+id,plan=root+'/attachment-plan',publish=root+'/publish-attachment-rules',sub='/api/v1/data-submissions/'+id;
 const headers={origin:frontend,'cf-connecting-ip':ip,authorization:'Bearer fixture.token.value'};
 const make=(path:string,method='GET')=>request(path,{method,headers:{...headers,...(method==='POST'?{'content-type':'application/json'}:{})},...(method==='POST'?{body:'{}'}:{})});
 for(const env of [data,pub,{...full,TALAWORKS_WORKER_DATA_PROCESSING_REVIEWED:'false'}])assert.equal((await dispatchDirectApi(make(plan),env,frontend,f.dispatch)).status,503);
 for(const path of [sub+'/attachments',sub+'/attachment-reservations',sub+'/attachment-reservations/'+id+'/transfer',sub+'/approval-outputs',root+'/file-intake-control'])assert.equal((await dispatchDirectApi(make(path,'POST'),full,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(make(publish),full,frontend,f.dispatch)).status,405);
 assert.equal((await dispatchDirectApi(make(plan+'?q=1'),full,frontend,f.dispatch)).status,400);
 assert.equal((await dispatchDirectApi(request(plan,{method:'OPTIONS',headers:{origin:frontend,'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type'}}),full,frontend,f.dispatch)).status,204);
 assert.equal(f.calls.length,0);
 for(const [path,method] of [[plan,'GET'],[plan,'POST'],[publish,'POST']])assert.equal((await dispatchDirectApi(make(path,method),full,frontend,f.dispatch)).status,200);
 assert.deepEqual(f.keys,Array(3).fill('attachment-plan:'+ip));
 assert.equal(f.calls.length,3);
});

test('account email routes are exact, independent, POST-only and share the sign-in limiter',async()=>{
 for(const name of ['register','verify-email','resend-confirmation','request-recovery','reset-password']){
  const path='/api/v1/auth/'+name,f=fixture();
  const registration=['register','verify-email','resend-confirmation'].includes(name);
  const env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding};
  const enable=(reg:boolean)=>({...env,TALAWORKS_WORKER_REGISTRATION_REVIEWED:String(reg),TALAWORKS_WORKER_RECOVERY_REVIEWED:String(!reg)});
  const active=enable(registration);
  const post={method:'POST',headers:{'cf-connecting-ip':ip,origin:frontend,'content-type':'application/json'},body:'{}'};
  for(const closed of [env,enable(!registration),{...active,TALAWORKS_AUTH_RATE_LIMITER:undefined}]){
   assert.equal((await dispatchDirectApi(request(path,post),closed,frontend,f.dispatch)).status,503);
  }
  assert.equal((await dispatchDirectApi(request(path+'/',post),active,frontend,f.dispatch)).status,503);
  assert.equal((await dispatchDirectApi(request(path),active,frontend,f.dispatch)).status,405);
  const preflight={method:'OPTIONS',headers:{origin:frontend,'access-control-request-method':'POST','access-control-request-headers':'content-type,x-talaworks-contract'}};
  assert.equal((await dispatchDirectApi(request(path,preflight),active,frontend,f.dispatch)).status,204);
  assert.equal((await dispatchDirectApi(request(path,post),{...active,TALAWORKS_AUTH_RATE_LIMITER:fixture(false).binding},frontend,f.dispatch)).status,429);
  assert.equal(f.calls.length,0);
  assert.equal((await dispatchDirectApi(request(path,post),active,frontend,f.dispatch)).status,200);
  assert.deepEqual(f.keys,['auth:'+ip]);assert.equal(f.calls.length,1);
 }
});

test('legacy approval cannot restore checkout or dispatch an organization command',async()=>{
 const f=fixture(),path='/api/v1/organizations/00000000-0000-4000-8000-000000000001/annual-checkout';
 const env={TALAWORKS_WORKER_PUBLIC_API_REVIEWED:'true',TALAWORKS_WORKER_ORGANIZATION_REVIEWED:'true',TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const enabled={...env,TALAWORKS_ANNUAL_CHECKOUT_REVIEWED:'true'};
 const post={method:'POST',headers:{origin:frontend,'content-type':'application/json','cf-connecting-ip':ip},body:'{}'};
 assert.equal((await dispatchDirectApi(request(path,post),env,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(request(path),enabled,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(request(path,{headers:{origin:frontend}}),enabled,frontend,f.dispatch)).status,503);
 assert.equal((await dispatchDirectApi(request(path,post),enabled,frontend,f.dispatch)).status,503);
 assert.deepEqual(f.keys,[]);
 assert.equal(f.calls.length,0);
});

test('receipt requests keep the number in the JSON body and share the data rate limit',async()=>{
 const f=fixture();
 const flags=['API','PUBLIC_API','ORGANIZATION','GROUP_DIRECTORY','GROUP_INTAKE','DATA_INTAKE','DATA_PROCESSING','RECEIPT_LOOKUP'];
 const env={...Object.fromEntries(flags.map(k=>['TALAWORKS_WORKER_'+k+'_REVIEWED','true'])),TALAWORKS_AUTH_RATE_LIMITER:f.binding};
 const receiptId='70000000-0000-4000-8000-000000000201';
 const headers={origin:frontend,'cf-connecting-ip':ip,authorization:'Bearer test-only-session-token','content-type':'application/json'};
 const post=(path:string)=>request(path,{method:'POST',headers,body:JSON.stringify({receiptId})});
 for(const prefix of ['','/organizations/20000000-0000-4000-8000-000000000001']){
  const path='/api/v1'+prefix+'/data-receipt-lookup';
  assert.equal((await dispatchDirectApi(post(path+'?receiptId='+receiptId),env,frontend,f.dispatch)).status,400);
  assert.equal((await dispatchDirectApi(post(path),env,frontend,f.dispatch)).status,200);
  const forwarded=f.calls.at(-1)!;
  assert.equal(forwarded.url,API_ORIGIN+path);
  assert.equal(forwarded.headers.get('authorization'),headers.authorization);
  assert.deepEqual(await forwarded.json(),{receiptId});
 }
 assert.deepEqual(f.keys,['data:'+ip,'data:'+ip]);
});
