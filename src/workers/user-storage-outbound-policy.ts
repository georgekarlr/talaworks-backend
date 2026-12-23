// Source-only outbound policy for the request-local user storage broker.
// No machine authentication, arbitrary proxy, recovery or payment lane.
import {userStorageRpcAllowed} from '../storage/user-storage-rpc.ts';
import {canonicalIdentityRpcAllowed,storageMetadataRpcForRoute} from './canonical-identity-rpcs.ts';
import {MAX_STORAGE_JSON_RESPONSE} from './storage-response.ts';
import {MAX_STAGED_BYTES} from '../storage/staged-object-verifier.ts';
import {storageRoute,hostedStorageAdmission} from './storage-routes.ts';
export type StorageOutboundLane='identity'|'user-storage'|'provider';
export type StorageRequestRoute=Readonly<{path:string;method:string}>;
const fail=():never=>{throw Error('STORAGE_OUTBOUND_UNAVAILABLE');};
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
export function storageOutboundResponseLimit(project:string,route:StorageRequestRoute,lane:StorageOutboundLane,input:unknown,init:RequestInit|undefined){
 const kind=hostedStorageAdmission(route.path,route.method),definition=storageRoute(route.path);
 if(!kind||!definition||typeof input!=='string'||!init||
   !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(project))return fail();
 const metadata=storageMetadataRpcForRoute(route.path,route.method);
 if(metadata&&lane!=='identity')return fail();
 const readOnly=kind==='read',u=new URL(input),method=init.method??'GET';
 if(u.protocol!=='https:'||u.port||u.username||u.password||u.hash||!['GET','POST'].includes(method)||
   (method==='GET'&&init.body!=null))return fail();
 // Existing stage-1 gateway sets redirect:error and has no cache field.
 // The broker always forces manual/no-store and rejects redirects.
 if(lane==='identity'){
  if(!['error','manual'].includes(init.redirect??'')||
   (init.cache!==undefined&&init.cache!=='no-store'))return fail();
 }else if(init.redirect!=='manual'||init.cache!=='no-store')return fail();
 if(lane==='identity'||lane==='user-storage'){
  if(u.origin!==project||u.search)return fail();
  if(lane==='identity'&&method==='GET'&&u.pathname==='/auth/v1/user')return MAX_STORAGE_JSON_RESPONSE;
  if(method!=='POST'||!u.pathname.startsWith('/rest/v1/rpc/')||typeof init.body!=='string'||
   new TextEncoder().encode(init.body).byteLength>65536)return fail();
  const name=u.pathname.slice('/rest/v1/rpc/'.length);
  // This mutation is exclusive to the applicant's receipt route. Keep it
  // outside the older, non-route-specific identity RPC inventory.
  if(lane==='identity'&&!readOnly&&name==='tw_d2_acknowledge_output'&&name===metadata)return MAX_STORAGE_JSON_RESPONSE;
  if(lane==='identity'&&canonicalIdentityRpcAllowed(name,readOnly)&&
    (name==='tw_c2_session'||name===metadata))return MAX_STORAGE_JSON_RESPONSE;
  if(lane==='user-storage'&&userStorageRpcAllowed(name,readOnly))return MAX_STORAGE_JSON_RESPONSE;
  return fail();
 }
 // Domain-only requests cannot open provider transports. Provider-side
 // operation and exact destination checks remain the inner adapter's job.
 if(lane!=='provider'||definition.admission==='local')return fail();
 if(u.hostname==='api.backblazeb2.com'&&method==='GET'&&u.pathname==='/b2api/v4/b2_authorize_account'&&!u.search)return 65536;
 if(method==='GET'&&/^f[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&u.pathname==='/b2api/v4/b2_download_file_by_id'&&
   [...u.searchParams.keys()].join(',')==='fileId'&&opaque.test(u.searchParams.get('fileId')??''))return MAX_STAGED_BYTES;
 const p=u.pathname.split('/');
 if(method==='POST'&&/^api[0-9]+\.backblazeb2\.com$/.test(u.hostname)&&!u.search&&p.length===4&&p[1]==='b2api'&&p[2]==='v4'&&
  typeof init.body==='string'&&new TextEncoder().encode(init.body).byteLength<=65536&&
  (p[3]==='b2_list_buckets'||!readOnly&&['b2_list_file_versions','b2_list_unfinished_large_files','b2_list_parts','b2_get_upload_url','b2_get_upload_part_url','b2_start_large_file','b2_finish_large_file'].includes(p[3])))return 65536;
 if(!readOnly&&method==='POST'&&/^pod-[a-z0-9-]+\.backblaze\.com$/.test(u.hostname)&&p[1]==='b2api'&&p[2]==='v4'&&
  init.body instanceof Uint8Array&&init.body.byteLength>=1&&init.body.byteLength<=MAX_STAGED_BYTES){
  if(['b2_upload_file','b2_upload_part'].includes(p[3])&&p.length===6&&!u.search&&opaque.test(p[4])&&opaque.test(p[5]))return 65536;
  if(p[3]==='b2_upload_file'&&p.length===4&&[...u.searchParams.keys()].sort().join(',')==='bucket,cvt'&&
    opaque.test(u.searchParams.get('bucket')??'')&&opaque.test(u.searchParams.get('cvt')??''))return 65536;
 }
 return fail();
}
