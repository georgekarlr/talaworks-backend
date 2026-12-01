// Disposable-only integration: invoked by the private cluster runner, never by app startup.
import assert from 'node:assert/strict';
import {readFileSync,realpathSync,statSync} from 'node:fs';
import {join} from 'node:path';
import {createRequire} from 'node:module';
import {createRestrictedPool,type RestrictedPool,type RestrictedPoolConfig} from '../src/storage/restricted-pool.ts';
import {preflightAttachmentDatabase} from '../src/storage/attachment-runtime.ts';
import {transferTransaction} from '../src/storage/transfer-transaction.ts';
import {createTransferRepository} from '../src/storage/transfer-repository.ts';
import {createCleanupRepository} from '../src/storage/cleanup-repository.ts';
import type {RuntimeDestination} from '../src/storage/destination-manifest.ts';

const dir=realpathSync(process.argv[2]??'');
assert.match(dir,/^\/tmp\/talaworks-db\.[A-Za-z0-9]{8}$/);
assert.equal(statSync(dir).mode&0o077,0);
const phase=process.argv[3];assert.ok(phase==='api'||phase==='cleanup');
assert.equal(createRequire(import.meta.url)('pg/package.json').version,'8.23.1');
const passwordFile=join(dir,'pgpass');
assert.equal(statSync(passwordFile).mode&0o077,0);
const passwords=readFileSync(passwordFile,'utf8').trim().split('\n');
const ca=readFileSync(join(dir,'root.crt'),'utf8');
const config=(user:RestrictedPoolConfig['user']):RestrictedPoolConfig=>{
 const password=passwords.find(s=>s.startsWith('127.0.0.1:55432:postgres:'+user+':'))?.split(':').at(-1);
 assert.ok(password&&/^[a-f0-9]{64}$/.test(password));
 return {host:'localhost',port:55432,database:'postgres',user,password,ca};
};
const destinationId='60000000-0000-4000-8000-000000000001';
const manifest:RuntimeDestination[]=[{destinationId,mode:'talaworks_managed',fingerprint:'a'.repeat(64)}];
const applicant={principalId:'00000000-0000-4000-8000-000000000002',sessionId:'10000000-0000-4000-8000-000000000002'};
const manager={principalId:'00000000-0000-4000-8000-000000000003',sessionId:'10000000-0000-4000-8000-000000000003'};
const verify=async()=>applicant;
const submission='80000000-0000-4000-8000-000000000001';
const key='92000000-0000-4000-8000-000000000002';
const slot='70000000-0000-4000-8000-000000000001';
const pools:RestrictedPool[]=[];
const open=(c:RestrictedPoolConfig)=>{const p=createRestrictedPool(c);pools.push(p);return p;};
const contextSql=`select pg_backend_pid() as pid, session_user as login, current_user as role,
 (select ssl from pg_stat_ssl where pid=pg_backend_pid()) as tls,
 coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb as claims,
 coalesce(nullif(current_setting('tw.runtime_destinations',true),''),'[]')::jsonb as manifest`;
async function context(p:RestrictedPool){
 const c=await p.connect();try{return (await c.query(contextSql)).rows[0];}finally{c.release();}
}
async function api(){
 const cfg=config('tw_attachment_api_login'),p=open(cfg);
 await preflightAttachmentDatabase(p,manifest);
 const idle=await context(p);
 assert.equal(idle.login,cfg.user);assert.equal(idle.role,cfg.user);assert.equal(idle.tls,true);
 assert.deepEqual(idle.claims,{});assert.deepEqual(idle.manifest,[]);
 const scoped=await transferTransaction(p,verify,true,async c=>(await c.query(contextSql)).rows[0],manifest);
 assert.equal(scoped.pid,idle.pid);assert.equal(scoped.role,'tw_attachment_service');// TLS is checked by preflight and by the login before SET LOCAL ROLE; the restricted role cannot read all pg_stat_ssl fields.
 assert.equal(scoped.login,cfg.user);
 assert.equal((scoped.claims as {sub:string}).sub,applicant.principalId);assert.deepEqual(scoped.manifest,manifest);
 const reused=await context(p);assert.equal(reused.pid,idle.pid);assert.equal(reused.role,cfg.user);assert.deepEqual(reused.claims,{});assert.deepEqual(reused.manifest,[]);
 const changed=await transferTransaction(p,async()=>manager,true,async c=>(await c.query(contextSql)).rows[0],manifest);
 assert.equal(changed.pid,idle.pid);assert.equal((changed.claims as {sub:string}).sub,manager.principalId);
 const wrongManifest=[{...manifest[0],fingerprint:'b'.repeat(64)}];let worked=false;
 await assert.rejects(transferTransaction(p,verify,true,async()=>{worked=true;},wrongManifest),/ATTACHMENT_REPOSITORY_UNAVAILABLE/);
 assert.equal(worked,false);
 const replaced=await context(p);assert.notEqual(replaced.pid,idle.pid);assert.deepEqual(replaced.claims,{});assert.deepEqual(replaced.manifest,[]);
 await assert.rejects(transferTransaction(p,verify,true,async c=>c.query('select 1 from tw_identity.attachment_destinations'),manifest),{code:'42501'});
 const afterDenied=await context(p);assert.notEqual(afterDenied.pid,replaced.pid);
 const reserve={expectedRevision:2,slotId:slot,idempotencyKey:key,bytes:424,mime:'application/pdf' as const,sha256:'c'.repeat(64)};
 const unauthorized=createTransferRepository(p,async()=>manager,submission,manifest);
 await assert.rejects(unauthorized.reserve(reserve),{code:'42501'});
 const repo=createTransferRepository(p,verify,submission,manifest);
 // Replay the same committed reservation from the independent-session race.
 const res=await repo.reserve(reserve);assert.equal(res.bytes,424);assert.equal(res.submissionId,submission);
 assert.deepEqual(await repo.reserve(reserve),res);
 const claim=await repo.claim(res.reservationId,2);
 assert.equal(claim.destinationId,destinationId);assert.equal(claim.expectedBytes,424);
 await assert.rejects(repo.claim(res.reservationId,2),{code:'40001'});
 const ref={objectId:claim.objectId,generation:'fixture-node-generation'};
 // Synthetic evidence; no provider or scanner has been contacted.
 await repo.recordStored(claim,ref);
 await assert.rejects(repo.commitVerified(claim,ref,{objectId:claim.objectId,bytes:423,sha256:reserve.sha256,mime:reserve.mime}),{code:'42501'});
 const receipt=await repo.commitVerified(claim,ref,{objectId:claim.objectId,bytes:424,sha256:reserve.sha256,mime:reserve.mime});
 assert.equal(receipt.revision,3);assert.equal(receipt.bytes,424);
 const wrongCa=open({...cfg,ca:readFileSync(join(dir,'untrusted.crt'),'utf8')});
 await assert.rejects(wrongCa.connect(),(e:unknown)=>['DEPTH_ZERO_SELF_SIGNED_CERT','SELF_SIGNED_CERT_IN_CHAIN','UNABLE_TO_VERIFY_LEAF_SIGNATURE','UNABLE_TO_GET_ISSUER_CERT_LOCALLY'].includes((e as {code?:string}).code??''));
 console.log('Node pg API: TLS, CA rejection, role/actor reset, discard on error, replay, claim and verified commit passed.');
}
async function cleanup(){
 const p=open(config('tw_attachment_cleanup_login'));
 const repo=createCleanupRepository(p,manifest[0]);
 const reservation=process.argv[4]??'';assert.match(reservation,/^[a-f0-9-]{36}$/);
 const target=await repo.target(reservation);
 assert.equal(target.generation,'fixture-node-generation');
 await assert.rejects(createCleanupRepository(p,{...manifest[0],fingerprint:'b'.repeat(64)}).target(reservation),/CLEANUP_REPOSITORY_UNAVAILABLE/);
 await assert.rejects(repo.finish({...target,generation:'wrong-generation'}),/CLEANUP_REPOSITORY_UNAVAILABLE/);
 await repo.finish(target);await repo.finish(target);
 const idle=await context(p);assert.equal(idle.role,'tw_attachment_cleanup_login');assert.equal(idle.tls,true);
 await assert.rejects(repo.target(reservation),/CLEANUP_REPOSITORY_UNAVAILABLE/);
 console.log('Node pg cleanup: exact scoped target, mismatch rejection and idempotent synthetic completion passed.');
}
try{await (phase==='api'?api():cleanup());}finally{await Promise.all(pools.map(p=>p.end()));}
