import type {IncomingMessage,ServerResponse} from 'node:http';
import {Readable} from 'node:stream';
import {ownerVolume} from '../storage/owner-volume.ts';
import {b2OwnerProvider,ownerFileCommand} from './private-owner-files.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {ApiError} from './gateway.ts';

export type OwnerHandler=(req:IncomingMessage,res:ServerResponse)=>Promise<void>;
export async function prepareOwnerFiles(env:Record<string,string|undefined>,http:typeof fetch=fetch):Promise<OwnerHandler|undefined>{
 const mode=env.TALAWORKS_OWNER_STORAGE??'off';
 if(mode==='off')return;
 const {SUPABASE_URL,SUPABASE_PUBLISHABLE_KEY,TALAWORKS_OWNER_FILE_PROOF,FRONTEND_ORIGIN}=env;
 if(!SUPABASE_URL||!/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(SUPABASE_URL)||
    !SUPABASE_PUBLISHABLE_KEY?.startsWith('sb_publishable_')||!TALAWORKS_OWNER_FILE_PROOF||
    !/^[0-9a-f]{64}$/.test(TALAWORKS_OWNER_FILE_PROOF)||!FRONTEND_ORIGIN||
    new URL(FRONTEND_ORIGIN).origin!==FRONTEND_ORIGIN||!FRONTEND_ORIGIN.startsWith('https://')||
    !['b2','volume'].includes(mode))throw Error('OWNER_STORAGE_CONFIGURATION');
 const config={SUPABASE_URL,SUPABASE_PUBLISHABLE_KEY,TALAWORKS_OWNER_FILE_PROOF};
 const provider=mode==='volume'
   ?await ownerVolume(env.TALAWORKS_OWNER_VOLUME_ROOT??'',env.TALAWORKS_OWNER_VOLUME_ID??'')
   :b2OwnerProvider(env,http);
 let active=0;
 return async(req,res)=>{
  if(active>=8)throw new ApiError(429,'TRY_AGAIN_LATER');
  active++;
  try{
   const headers=new Headers();
   for(const name of ['authorization','content-length','content-type','x-tala-organization','x-tala-format','x-talaworks-contract']){
    const value=req.headers[name];
    if(typeof value==='string')headers.set(name,value);
   }
   if(req.headers['content-encoding']!==undefined||req.headers.expect!==undefined||
      Number(headers.get('content-length'))>MAX_STAGED_BYTES)throw new ApiError(400,'INVALID_REQUEST');
   const request=new Request(FRONTEND_ORIGIN+'/api/v1/private-owner-files',{
    method:'POST',headers,body:Readable.toWeb(req) as ReadableStream<Uint8Array>,duplex:'half'
   } as RequestInit);
   const response=await ownerFileCommand(request,config,http,provider,new Headers({
    'cache-control':'no-store','x-content-type-options':'nosniff','vary':'Origin'
   }));
   const bytes=Buffer.from(await response.arrayBuffer());
   res.writeHead(response.status,Object.fromEntries(response.headers));
   res.end(bytes);
  }finally{active--;}
 };
}
