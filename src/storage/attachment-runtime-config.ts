import {readFileSync,openSync,fstatSync,closeSync,constants} from 'node:fs';
import {isAbsolute} from 'node:path';
import {parseByosTransferConfig,buildDestinationManifest,type ByosTransferConfig} from './destination-manifest.ts';
import type {B2Config} from './b2-private-store.ts';
const fail=():never=>{throw Error('ATTACHMENT_RUNTIME_CONFIGURATION_INVALID');};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const opaque=/^[A-Za-z0-9._-]{1,512}$/;
export type RuntimeConfig={host:string;port:number;database:string;user:'tw_attachment_api_login';password:string;ca:string;scanner:{port:number;token:string};stores:B2Config[];byosStores:ByosTransferConfig[]};
type Env=Record<string,string|undefined>;
export function protectedFile(path:string,max:number){
 if(!isAbsolute(path))return fail();
 const fd=openSync(path,constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK);
 try{
  const stat=fstatSync(fd);
  if(!stat.isFile()||stat.size<1||stat.size>max||(stat.mode&0o077)!==0)return fail();
  const value=readFileSync(fd,'utf8');
  if(Buffer.byteLength(value)>max)return fail();
  return value;
 }finally{closeSync(fd);}
}
export function attachmentRuntimeConfig(env:Env,read=protectedFile):RuntimeConfig|null{
 if(env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED===undefined||env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED==='false')return null;
 if(env.TALAWORKS_ATTACHMENT_TRANSFER_ENABLED!=='true'||env.TALAWORKS_ATTACHMENT_RUNTIME_REVIEWED!=='true')return fail();
 for(const key of ['TALAWORKS_GROUP_DIRECTORY_ENABLED','TALAWORKS_GROUP_INTAKE_SETTINGS_ENABLED','TALAWORKS_DATA_INTAKE_ENABLED','TALAWORKS_DATA_PROCESSING_ENABLED','TALAWORKS_ATTACHMENT_PLANNING_ENABLED'])if(env[key]!=='true')return fail();
 // Deliberately direct Supabase Postgres only, verified against the configured Auth project.
 // No generic connection string, transaction pooler, SSL overrides or admin login.
 const project=new URL(env.SUPABASE_URL??'');
 if(project.protocol!=='https:'||!/^([a-z0-9]{20})\.supabase\.co$/.test(project.hostname)||project.port||project.username||project.password||project.pathname!=='/'||project.search||project.hash||!env.SUPABASE_PUBLISHABLE_KEY)return fail();
 const host='db.'+project.hostname;
 const password=read(env.TALAWORKS_ATTACHMENT_DB_PASSWORD_FILE??'',4096).trim();
 const ca=read(env.TALAWORKS_ATTACHMENT_DB_CA_FILE??'',65536);
 const token=read(env.TALAWORKS_SCANNER_TOKEN_FILE??'',256).trim();
 const scannerPort=Number(env.TALAWORKS_SCANNER_PORT??3322);
 if(password.length<20||/[\u0000-\u001f\u007f]/.test(password)||!ca.includes('-----BEGIN CERTIFICATE-----')||!/^[A-Za-z0-9_-]{43,128}$/.test(token)||!Number.isInteger(scannerPort)||scannerPort<1024||scannerPort>65535)return fail();
 const raw:unknown=JSON.parse(read(env.TALAWORKS_ATTACHMENT_DESTINATIONS_FILE??'',65536));
 if(!Array.isArray(raw)||raw.length>32)return fail();
 const seen=new Set<string>();
 const stores=raw.map(v=>{
  if(!v||typeof v!=='object'||Array.isArray(v)||Object.keys(v).sort().join(',')!=='applicationKey,bucketId,destinationId,keyId,prefix'||
   typeof v.destinationId!=='string'||!uuid.test(v.destinationId)||seen.has(v.destinationId)||typeof v.bucketId!=='string'||!opaque.test(v.bucketId)||typeof v.keyId!=='string'||!opaque.test(v.keyId)||typeof v.prefix!=='string'||!/^[a-z0-9-]{1,40}\/$/.test(v.prefix)||typeof v.applicationKey!=='string'||!/^[!-~]{20,4096}$/.test(v.applicationKey))return fail();
  seen.add(v.destinationId);
  return {destinationId:v.destinationId,bucketId:v.bucketId,keyId:v.keyId,prefix:v.prefix,applicationKey:v.applicationKey};
 });
 const byosFlag=env.TALAWORKS_BYOS_RUNTIME_ENABLED??'false';
 if(byosFlag!=='false'&&byosFlag!=='true')return fail();
 let byosStores:ByosTransferConfig[]=[];
 if(byosFlag==='true'){
  const byosRaw:unknown=JSON.parse(read(env.TALAWORKS_BYOS_TRANSFER_FILE??'',65536));
  if(!Array.isArray(byosRaw)||byosRaw.length<1||byosRaw.length>32)return fail();
  byosStores=byosRaw.map(parseByosTransferConfig);
 }
 buildDestinationManifest(stores,byosStores);
 return {host,port:5432,database:'postgres',user:'tw_attachment_api_login',password,ca,scanner:{port:scannerPort,token},stores,byosStores};
}
