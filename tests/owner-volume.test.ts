import test from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {mkdtemp,writeFile,readFile,readdir,rm,chmod,symlink,unlink} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {ownerNode} from './fixtures/owner-node.ts';
import {ownerVolume} from '../src/storage/owner-volume.ts';
import {prepareOwnerFiles} from '../src/http/owner-runtime.ts';

test('volume must be private, provisioned, correctly pinned and free of redirected objects',async t=>{
 const dir=await mkdtemp(join(tmpdir(),'tw-disk-')),volume=randomUUID(),org=randomUUID(),id=randomUUID();
 t.after(()=>rm(dir,{recursive:true,force:true}));
 assert.equal(await prepareOwnerFiles({}),undefined);
 await assert.rejects(prepareOwnerFiles({TALAWORKS_OWNER_STORAGE:'auto'}));
 await assert.rejects(ownerVolume(dir,volume));
 const marker=join(dir,'.talaworks-volume');
 await writeFile(marker,volume,{mode:0o600});
 await assert.rejects(ownerVolume(dir,randomUUID()));
 await chmod(dir,0o755);await assert.rejects(ownerVolume(dir,volume));await chmod(dir,0o700);
 const provider=await ownerVolume(dir,volume);
 assert.throws(()=>provider.resolve(org,{volume:randomUUID()}));
 const store=provider.resolve(org,{volume});
 const signal=AbortSignal.timeout(5000);
 await assert.rejects(store.recoverVersion('../outside',signal));
 const path=join(dir,org+'.'+id);
 await symlink(marker,path);
 await assert.rejects(store.recoverVersion(id,signal));
 await unlink(path);
 await writeFile(path+'.part','incomplete',{mode:0o600});
 await assert.rejects(store.recoverVersion(id,signal));
 await unlink(path+'.part');
 assert.equal(await store.recoverVersion(id,signal),null);
 await unlink(marker);await assert.rejects(store.recoverVersion(id,signal));
});

test('HTTP, verified session, signed SQL and disk preserve owner scope and quota across interruptions',async t=>{
 const {root,serve,token,origin,org,otherOrg,dir,volume,marker,state,db}=await ownerNode(t);
 const b2=await serve('b2'),off=await serve('off');
 const run=async(action:string,extra:Record<string,unknown>={},status=200,host=root)=>{
  const upload=action==='upload';
  const res=await fetch(host+'/api/v1/private-owner-files',{method:'POST',redirect:'error',
   headers:{origin,authorization:'Bearer '+token,'x-talaworks-contract':'2026-11-30.v1',
    'content-type':upload?'application/octet-stream':'application/json','x-tala-organization':org,'x-tala-format':'txt'},
   body:upload?'abc':JSON.stringify({organizationId:org,action,...extra})});
  assert.equal(res.headers.get('cache-control'),'no-store');
  const body=await res.text();assert.equal(res.status,status,body);
  return status===200&&action==='download'?body:JSON.parse(body);
 };
 await run('list',{},503,off);
 await run('list',{organizationId:otherOrg},403);
 state.reject='store';await run('upload',{},503);state.reject='';
 const item=(await run('list')).files[0],id=item.id;
 assert.equal(item.state,'pending');
 assert.equal((await run('upload',{},409)).error,'CONFLICT_REFRESH_AND_RETRY');
 assert.equal((await run('list')).usedBytes,'3');
 await run('recover',{id},409);
 await db.exec("UPDATE tw_attachment_http_private.owner_files_v1 SET created_at=now()-interval '20 minutes'");
 await run('recover',{id},403,b2);
 await run('upload',{},409,b2);
 assert.equal((await run('recover',{id})).status,'stored');
 assert.equal(await run('download',{id}),'abc');
 await run('download',{id},403,b2);
 await run('delete',{id,confirm:true},403,b2);
 await run('delete',{id},400);
 const path=join(dir,org+'.'+id);
 assert.equal((await readdir(dir)).length,2);
 await writeFile(marker,randomUUID());
 await run('download',{id},503);
 await writeFile(marker,volume);
 await writeFile(path,'bad');
 await run('download',{id},503);
 await run('delete',{id,confirm:true},503);
 assert.equal(await readFile(path,'utf8'),'bad');
 await writeFile(path,'abc');
 state.reject='finish';
 await run('delete',{id,confirm:true},503);
 assert.equal((await run('list')).usedBytes,'3');
 assert.deepEqual(await readdir(dir),['.talaworks-volume']);
 state.reject='';
 assert.equal((await run('delete',{id,confirm:true})).status,'removed');
 assert.equal((await run('list')).usedBytes,'0');
 const before=state.calls;
 state.revoked=true;await run('upload',{},401);assert.equal(state.calls,before);
});
