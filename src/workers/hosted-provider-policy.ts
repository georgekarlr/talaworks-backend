// Exact private outbound operation policy. Does not grant authorization;
// existing provider adapters still validate scoped credentials and targets.
import {machineOperationalRpcAllowed,type MachinePurpose} from '../storage/attachment-http-identity.ts';
import type {HostedOutboundRequest} from './hosted-execution-broker.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
const fail=():never=>{throw Error('HOSTED_PROVIDER_REQUEST_DENIED');};
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
const common=new Set(['b2_list_buckets','b2_list_file_versions','b2_list_unfinished_large_files','b2_list_parts']);
const transfer=new Set(['b2_get_upload_url','b2_start_large_file','b2_get_upload_part_url','b2_finish_large_file','b2_get_file_info']);
const cleanup=new Set(['b2_cancel_large_file','b2_delete_file_version']);
const ordinary=new Set(['tw_c2_session','tw_d2_my_attachment_page','tw_d2_my_attachment_status','tw_d2_submitted_attachment_page','tw_d2_request_attachment_removal']);
export function createHostedProviderPolicy(project:string,purpose:MachinePurpose){
 const origin=new URL(project);
 if(origin.origin!==project||origin.protocol!=='https:'||! /^[a-z0-9]+\.supabase\.co$/.test(origin.hostname)||!['transfer','cleanup'].includes(purpose))return fail();
 return (request:HostedOutboundRequest):number=>{
  const u=new URL(request.url),method=request.method;
  if(u.href!==request.url||u.protocol!=='https:'||u.username||u.password||u.port||u.hash||!['GET','POST'].includes(method))return fail();
  if(u.origin===project){
   if(method==='GET'&&!u.search&&(u.pathname==='/auth/v1/.well-known/jwks.json'||purpose==='transfer'&&u.pathname==='/auth/v1/user'))return 32768;
   if(method==='POST'&&u.pathname==='/auth/v1/token'&&['?grant_type=password','?grant_type=refresh_token'].includes(u.search))return 65536;
   if(method==='POST'&&!u.search&&u.pathname.startsWith('/rest/v1/rpc/')){
    const name=u.pathname.slice('/rest/v1/rpc/'.length);
    if(machineOperationalRpcAllowed(purpose,name)||purpose==='transfer'&&ordinary.has(name))return 262144;
   }
   return fail();
  }
  if(u.origin==='https://api.backblazeb2.com'&&method==='GET'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search)return 65536;
  const p=u.pathname.split('/');
  if(/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&method==='POST'&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&
    (common.has(p[3])||(purpose==='transfer'?transfer:cleanup).has(p[3])))return 65536;
  if(purpose==='transfer'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&method==='GET'&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
   [...u.searchParams.keys()].join(',')==='fileId'&&opaque.test(u.searchParams.get('fileId')??''))return MAX_STAGED_BYTES;
  if(purpose==='transfer'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&method==='POST'&&p[1]==='b2api'&&p[2]==='v4'){
   if(['b2_upload_file','b2_upload_part'].includes(p[3])&&p.length===6&&!u.search&&opaque.test(p[4])&&opaque.test(p[5]))return 65536;
   if(p[3]==='b2_upload_file'&&p.length===4&&[...u.searchParams.keys()].sort().join(',')==='bucket,cvt'&&opaque.test(u.searchParams.get('bucket')??'')&&opaque.test(u.searchParams.get('cvt')??''))return 65536;
  }
  return fail();
 };
}
