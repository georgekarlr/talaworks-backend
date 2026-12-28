import type {TestContext} from 'node:test';
import {randomUUID} from 'node:crypto';
import {once} from 'node:events';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {ownerDatabase} from './owner-files.ts';
import {nativeSession} from './native-session.ts';
import {prepareOwnerFiles} from '../../src/http/owner-runtime.ts';
import {createApp} from '../../src/http/app.ts';

export async function ownerNode(t:TestContext){
 const {env,db,org,owner,session,otherOrg}=await ownerDatabase(t);
 const token='test.'+Buffer.from(JSON.stringify({sub:owner,session_id:session})).toString('base64url')+'.test';
 const origin=env.FRONTEND_ORIGIN,volume=randomUUID(),dir=await mkdtemp(join(tmpdir(),'tw-owner-'));
 const marker=join(dir,'.talaworks-volume');
 await writeFile(marker,volume,{mode:0o600});
 t.after(()=>rm(dir,{recursive:true,force:true}));
 await db.exec("SET test.actor='"+owner+"'; SET test.paid='true'");
 const state={reject:'',revoked:false,calls:0};
 const http:typeof fetch=async(input,init)=>{
  if(!String(input).startsWith(env.SUPABASE_URL+'/')||init?.redirect!=='manual')throw Error('Unexpected request');
  if(state.revoked||new Headers(init?.headers).get('authorization')!=='Bearer '+token)return Response.json({}, {status:401});
  const path=new URL(String(input)).pathname;
  if(path==='/auth/v1/user')return Response.json({id:owner,email:'owner@example.invalid',email_confirmed_at:'2026-01-01'});
  if(path==='/rest/v1/rpc/tw_c2_session')return Response.json(nativeSession(owner,session));
  if(path!=='/rest/v1/rpc/tw_personal_storage')throw Error('Unexpected route');
  const {p_body,p_mac}=JSON.parse(String(init!.body));
  state.calls++;
  if(state.reject===JSON.parse(p_body).op)throw Error('Interrupted');
  try{
   const rows=await db.query('select public.tw_personal_storage($1,$2) as r',[p_body,p_mac]);
   return Response.json((rows.rows[0] as {r:unknown}).r);
  }catch(e:any){return Response.json({code:e.code},{status:400});}
 };
 async function serve(mode='volume'){
  const ownerFiles=await prepareOwnerFiles({...env,TALAWORKS_OWNER_STORAGE:mode,
   TALAWORKS_OWNER_VOLUME_ROOT:dir,TALAWORKS_OWNER_VOLUME_ID:volume},http);
  const server=createApp({url:env.SUPABASE_URL,publishableKey:env.SUPABASE_PUBLISHABLE_KEY,allowedOrigin:origin,ownerFiles},http);
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  t.after(()=>{server.closeAllConnections();server.close()});
  const address=server.address();
  if(!address||typeof address==='string')throw Error();
  return 'http://127.0.0.1:'+address.port;
 }
 return {root:await serve(),serve,token,origin,org,otherOrg,dir,volume,marker,state,db};
}
