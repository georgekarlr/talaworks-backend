// Internal binary ownership boundary. Each instance has its own WeakMap;
// handles from another domain, forged handles and consumed handles fail.
// Never adopt caller backing storage or expose a mutable buffer to collectors.
import {MAX_STAGED_BYTES} from './staged-object-verifier.ts';
declare const ownedBodyBrand:unique symbol;
export type OwnedBody=Readonly<{[ownedBodyBrand]:true}>;
export function createOwnedBodyBoundary(fail:()=>never){
 const bodies=new WeakMap<OwnedBody,Buffer>();
 return Object.freeze({
  collector(length:number){
   if(!Number.isSafeInteger(length)||length<1||length>MAX_STAGED_BYTES)return fail();
   let bytes:Buffer|undefined=Buffer.alloc(length),offset=0;
   return Object.freeze({
    append(chunk:Uint8Array){
     const target=bytes;
     if(!target||!(chunk instanceof Uint8Array)||chunk.byteLength>length-offset){bytes=undefined;return fail();}
     target.set(chunk,offset);offset+=chunk.byteLength;
    },
    seal():OwnedBody{
     const target=bytes;bytes=undefined;
     if(!target||offset!==length)return fail();
     const handle=Object.freeze({}) as OwnedBody;bodies.set(handle,target);return handle;
    }
   });
  },
  consume(handle:OwnedBody):Buffer{
   const bytes=bodies.get(handle);bodies.delete(handle);
   if(!bytes)return fail();return bytes;
  }
 });
}
