import {createHash} from 'node:crypto';
import {constants as fs} from 'node:fs';
import {open,realpath,link,unlink,lstat} from 'node:fs/promises';
import {isAbsolute,join} from 'node:path';
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
import {isAttachmentMime} from './attachment-formats.ts';
import {StorageUnavailable} from './private-object-store.ts';
import type {OwnerStore} from './owner-store.ts';

const uuid=/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const digest=(data:Uint8Array)=>createHash('sha256').update(data).digest('hex');
function fail():never{throw new StorageUnavailable();}
const absent=(e:unknown)=>e instanceof Error&&'code' in e&&e.code==='ENOENT';
const flags=fs.O_RDONLY|fs.O_NOFOLLOW|fs.O_NONBLOCK;

// An operator-provisioned private POSIX directory. Never initialize or replace a missing mount.
export async function privateVolume(root:string,volume:string){
 if(!uuid.test(volume)||!isAbsolute(root)||root==='/'||typeof process.getuid!=='function')return fail();
 const uid=process.getuid();
 async function check(sync=false){
  if(await realpath(root)!==root)return fail();
  const dir=await open(root,flags|fs.O_DIRECTORY);
  try{
   const stat=await dir.stat();
   if(stat.uid!==uid||(stat.mode&0o077)!==0)return fail();
   const marker=await open(join(root,'.talaworks-volume'),flags);
   try{
    const pin=await marker.stat();
    if(!pin.isFile()||pin.nlink!==1||pin.uid!==uid||(pin.mode&0o077)!==0||pin.size>40||
       (await marker.readFile('utf8')).trim()!==volume)return fail();
   }finally{await marker.close();}
   if(sync)await dir.sync();
  }finally{await dir.close();}
 }
 await check(true);
 function scoped(destinationId:string,space:'owner'|'case'|'session'|'part1'|'part2'|'part3'|`multipart-${string}`){
  if(!['owner','case','session','part1','part2','part3'].includes(space)&&!(space.startsWith('multipart-')&&uuid.test(space.slice(10))))return fail();
  if(!uuid.test(destinationId))return fail();
  function object(id:string){
   if(!uuid.test(id))return fail();
   return join(root,(space==='owner'?'':space+'.')+destinationId+'.'+id);
  }
  async function missing(path:string){
   try{await lstat(path);return false;}catch(e){if(!absent(e))throw e;return true;}
  }
  async function inspect(id:string,signal:AbortSignal,limit=MAX_STAGED_BYTES){
   signal.throwIfAborted();
   const path=object(id);
   await check();
   // An interrupted staging write needs reconciliation before releasing any quota.
   if(!await missing(path+'.part'))return fail();
   if(await missing(path)){await check();return null;}
   const file=await open(path,flags);
   try{
    const stat=await file.stat();
    if(!stat.isFile()||stat.uid!==uid||stat.nlink!==1||(stat.mode&0o077)!==0||
       stat.size<1||stat.size>Math.min(limit,MAX_STAGED_BYTES))return fail();
    const bytes=Buffer.alloc(stat.size);
    let offset=0;
    while(offset<bytes.length){
     signal.throwIfAborted();
     const {bytesRead}=await file.read(bytes,offset,bytes.length-offset,offset);
     if(!bytesRead)return fail();
     offset+=bytesRead;
    }
    if((await file.stat()).size!==offset)return fail();
    return {bytes,generation:digest(bytes),ino:stat.ino,dev:stat.dev};
   }finally{await file.close();}
  }
  async function write(r:{objectId:string;expectedBytes:number;expectedSha256:string;expiresAt:number},input:Uint8Array,signal:AbortSignal){
    const path=object(r.objectId),temp=path+'.part';
    if(!input.length||input.length>MAX_STAGED_BYTES||input.length!==r.expectedBytes)return fail();
    const bytes=Buffer.from(input),generation=digest(bytes);
    if(generation!==r.expectedSha256||!(r.expiresAt>Date.now()))return fail();
    await check();signal.throwIfAborted();
    const file=await open(temp,fs.O_WRONLY|fs.O_CREAT|fs.O_EXCL|fs.O_NOFOLLOW,0o600);
    try{
     try{await file.writeFile(bytes,{signal});await file.sync();}finally{await file.close();}
     signal.throwIfAborted();
     if(Date.now()>=r.expiresAt)return fail();
     await link(temp,path); // Atomic publication without replacing an existing version.
    }finally{await unlink(temp);}
    await check(true);
    return {objectId:r.objectId,generation};
  }
  const store:OwnerStore={
   destinationId,
   async put(r,input,signal){
    if(!isAttachmentMime(r.expectedMime)||!r.allowedMimeTypes.includes(r.expectedMime))return fail();
    return write(r,input,signal);
   },
   reader(ref){return {async *read(id,limit,signal){
    if(id!==ref.objectId||!Number.isSafeInteger(limit)||limit<1)return fail();
    const current=await inspect(id,signal,limit);
    if(!current||current.generation!==ref.generation)return fail();
    signal.throwIfAborted();yield current.bytes;
   }};},
   async recoverVersion(id,signal){return (await inspect(id,signal))?.generation??null;},
   async removeAndVerifyAbsent(target,signal){
    try{
     const {objectId,generation}=target;
     if(target.destinationId!==destinationId||target.reservationId!==objectId||
        target.cleanupKey!==objectId||!/^[a-f0-9]{64}$/.test(generation))return 'unknown';
     const current=await inspect(objectId,signal);
     if(current){
      const path=object(objectId),stat=await lstat(path);
      if(current.generation!==generation||stat.ino!==current.ino||stat.dev!==current.dev||stat.nlink!==1)return 'unknown';
      signal.throwIfAborted();await unlink(path);
     }
     await check(true);
     if(await inspect(objectId,signal)===null&&!signal.aborted)return 'verified_absent';
    }catch{ /* A missing mount, unexpected contents or I/O errors leave quota reserved. */ }
    return 'unknown';
   }
  };
  return {...store,write};
 }
 return scoped;
}
